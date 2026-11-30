-- =====================================================================
-- Magic Box — Share & Earn (referral) backend (prepared 2026-11-30)
-- Project: znyaxxkhhopdqrvxhxmb
-- HOW TO RUN: Supabase Dashboard -> SQL Editor -> paste this whole
-- file -> Run. Idempotent (safe to run more than once).
--
-- Until this runs, the app's Share & Earn feature stays quietly
-- inactive (every call fails soft) — nothing else is affected.
--
-- Design (mirrors the existing audiobox-* coin architecture):
-- - audiobox_referral_codes: one persistent code per user. Codes are
--   PUBLIC by design (they travel inside share links), so SELECT is
--   open; a user can only INSERT their own row.
-- - audiobox_referral_events: ONE row per referred (new) user, ever
--   (unique on referred_user_id). The referred user inserts their
--   own row ('pending') and may flip it to 'qualified' — and only
--   that — once they have logged in AND watched their first ad.
-- - Payout NEVER trusts the client: the referrer claims through
--   audiobox_claim_referral_rewards() (security definer), which flips
--   qualified+unclaimed events to claimed and writes the +100 rows
--   into the SAME `ledger` table the audiobox-* Edge Functions use
--   (type 'audiobox_referral'), so audiobox-get-balance counts them and
--   the app's server sync keeps them. Claim-once is enforced by
--   the claimed flag inside the function's single UPDATE.
-- - Reward: 100 coins per qualified new user (user's number,
--   22 Nov 2026). To change it, edit the two `100` literals in the
--   function below and re-run this file.
-- =====================================================================


-- ---------------------------------------------------------------------
-- TABLES
-- ---------------------------------------------------------------------

create table if not exists public.audiobox_referral_codes (
  code       text primary key,
  user_id    uuid not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.audiobox_referral_events (
  id               bigint generated always as identity primary key,
  referrer_user_id uuid not null,
  referrer_code    text not null
                     references public.audiobox_referral_codes (code),
  referred_user_id uuid not null unique,
  status           text not null default 'pending',
  claimed          boolean not null default false,
  created_at       timestamptz not null default now(),
  qualified_at     timestamptz,
  claimed_at       timestamptz,
  constraint audiobox_referral_events_status_chk
    check (status in ('pending', 'qualified')),
  constraint audiobox_referral_events_no_self_chk
    check (referrer_user_id <> referred_user_id)
);

create index if not exists audiobox_referral_events_referrer_idx
  on public.audiobox_referral_events (referrer_user_id);

create index if not exists audiobox_referral_events_code_idx
  on public.audiobox_referral_events (referrer_code);


-- ---------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------

alter table public.audiobox_referral_codes enable row level security;
alter table public.audiobox_referral_events enable row level security;

-- Codes: readable by anyone (they are printed in share links and a
-- fresh install must resolve a code to its owner before login);
-- a signed-in (or guest) user can only create their OWN code row.
drop policy if exists audiobox_referral_codes_public_read
  on public.audiobox_referral_codes;
create policy audiobox_referral_codes_public_read
  on public.audiobox_referral_codes
  for select
  using (true);

drop policy if exists audiobox_referral_codes_insert_own
  on public.audiobox_referral_codes;
create policy audiobox_referral_codes_insert_own
  on public.audiobox_referral_codes
  for insert
  with check (auth.uid() = user_id);

-- Events: the referred user creates their own row; both sides can
-- read their own events (the referrer's app shows joined/earned
-- stats and runs the fallback claim).
drop policy if exists audiobox_referral_events_insert_own
  on public.audiobox_referral_events;
create policy audiobox_referral_events_insert_own
  on public.audiobox_referral_events
  for insert
  with check (auth.uid() = referred_user_id);

drop policy if exists audiobox_referral_events_read_own
  on public.audiobox_referral_events;
create policy audiobox_referral_events_read_own
  on public.audiobox_referral_events
  for select
  using (
    auth.uid() = referred_user_id
    or auth.uid() = referrer_user_id
  );

-- Events UPDATE (qualify): the referred user may flip ONLY their
-- own pending event to qualified, and may not touch `claimed`.
drop policy if exists audiobox_referral_events_qualify_own
  on public.audiobox_referral_events;
create policy audiobox_referral_events_qualify_own
  on public.audiobox_referral_events
  for update
  using (auth.uid() = referred_user_id and status = 'pending')
  with check (
    auth.uid() = referred_user_id
    and status = 'qualified'
    and claimed = false
  );

-- Events UPDATE (fallback claim): the referrer may flip ONLY the
-- claimed flag on their own qualified, still-unclaimed events.
-- (The normal claim path is the RPC below; this policy exists so
-- the app's fallback claim works if the RPC is ever dropped.)
drop policy if exists audiobox_referral_events_claim_own
  on public.audiobox_referral_events;
create policy audiobox_referral_events_claim_own
  on public.audiobox_referral_events
  for update
  using (
    auth.uid() = referrer_user_id
    and status = 'qualified'
    and claimed = false
  )
  with check (
    auth.uid() = referrer_user_id
    and claimed = true
  );

-- Table privileges for the API roles (RLS above still gates rows).
grant select, insert on public.audiobox_referral_codes to authenticated;
grant select, insert, update on public.audiobox_referral_events
  to authenticated;


-- ---------------------------------------------------------------------
-- CLAIM RPC — atomic claim + ledger credit (security definer)
-- ---------------------------------------------------------------------

create or replace function public.audiobox_claim_referral_rewards()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user  uuid := auth.uid();
  v_count integer := 0;
begin
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'not_signed_in');
  end if;

  -- One atomic statement: flip every qualified + unclaimed event
  -- for the caller, then write one +100 ledger row per flipped
  -- event (idempotency_key makes a replay a no-op). Both CTEs run
  -- exactly once; `ins` sees exactly the rows `ev` flipped.
  with ev as (
    update public.audiobox_referral_events e
       set claimed = true,
           claimed_at = now()
     where e.referrer_user_id = v_user
       and e.status = 'qualified'
       and e.claimed = false
    returning e.id
  ),
  ins as (
    insert into public.ledger
      (user_id, amount_coins, type, provider, ref_id, idempotency_key)
    select v_user,
           100,
           'audiobox_referral',
           'referral',
           'referral:' || ev.id,
           'audiobox_referral:' || ev.id
      from ev
    on conflict do nothing
    returning id
  )
  select count(*) into v_count from ev;

  return jsonb_build_object(
    'ok', true,
    'coins', v_count * 100,
    'count', v_count
  );
end;
$$;

revoke all on function public.audiobox_claim_referral_rewards()
  from public, anon;
grant execute on function public.audiobox_claim_referral_rewards()
  to authenticated;


-- ---------------------------------------------------------------------
-- VERIFY (expect: 2 tables, 6 policies, and the smoke test returns
-- {"ok": false, "error": "not_signed_in"} — the SQL editor runs
-- without a user JWT, which proves the function exists and runs;
-- inside the app it runs as the signed-in/guest user instead):
-- ---------------------------------------------------------------------

select tablename
  from pg_tables
 where schemaname = 'public'
   and tablename in ('audiobox_referral_codes', 'audiobox_referral_events');

select policyname, cmd
  from pg_policies
 where tablename in ('audiobox_referral_codes', 'audiobox_referral_events')
 order by tablename, policyname;

select public.audiobox_claim_referral_rewards();
