-- =====================================================================
-- Magic Box — anonymous install / active-device count (v1.0.22)
-- Project: znyaxxkhhopdqrvxhxmb
-- HOW TO RUN: Supabase Dashboard -> SQL Editor -> paste this whole
-- file -> Run. Idempotent (safe to run more than once).
--
-- Until this runs, the app's install ping fails soft (silent) and
-- nothing else is affected.
--
-- Privacy: one row per install, keyed by a random UUID generated on
-- the phone. No user id, no account link, no device model, no IP
-- stored by us. The table has NO client read/write policies at all:
-- the only way in is the security-definer RPC below, and counts are
-- read from the dashboard (service role) only.
--
-- Count queries (SQL Editor):
--   total installs:  select count(*) from public.audiobox_installs;
--   active 30 days:  select count(*) from public.audiobox_installs
--                    where last_seen > now() - interval '30 days';
--   by version:      select app_version, count(*)
--                    from public.audiobox_installs group by 1;
-- =====================================================================

create table if not exists public.audiobox_installs (
  install_id  uuid primary key,
  app_version text not null default '',
  platform    text not null default '',
  first_seen  timestamptz not null default now(),
  last_seen   timestamptz not null default now()
);

create index if not exists audiobox_installs_last_seen_idx
  on public.audiobox_installs (last_seen);

alter table public.audiobox_installs enable row level security;
-- Deliberately no policies: anon/authenticated clients cannot read
-- or write the table directly.

create or replace function public.audiobox_ping_install(
  p_install_id  uuid,
  p_app_version text default '',
  p_platform    text default ''
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.audiobox_installs
    (install_id, app_version, platform, first_seen, last_seen)
  values
    (p_install_id, left(coalesce(p_app_version, ''), 32),
     left(coalesce(p_platform, ''), 32), now(), now())
  on conflict (install_id) do update
    set app_version = excluded.app_version,
        platform    = excluded.platform,
        last_seen   = now();
end;
$$;

revoke all on function public.audiobox_ping_install(uuid, text, text)
  from public;
grant execute on function public.audiobox_ping_install(uuid, text, text)
  to anon, authenticated;
