/// Anonymous install / active-device count (v1.0.22, standing rule:
/// every app's next build must carry it).
///
/// What is sent, at most once per 12 hours: a random install UUID
/// generated on this phone, the app version, and "android". No user
/// id, no account, no device model, no location — the UUID is not
/// linked to the signed-in account anywhere, so the backend can
/// only count installs and see when each was last active.
///
/// Backend: Supabase RPC `audiobox_ping_install` (see
/// supabase/audiobox-installs-sql.sql). Until that SQL is run in
/// the dashboard the ping fails soft and nothing else is affected,
/// same pattern as Share & Earn.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

class InstallCountService {
  InstallCountService._();

  static const String _kInstallId = 'ab_install_id';
  static const String _kLastPingMs = 'ab_install_last_ping_ms';

  /// Minimum gap between pings from one install.
  static const Duration pingInterval = Duration(hours: 12);

  /// True when a ping is due: never pinged, or last ping at least
  /// [pingInterval] ago. Pure, for tests.
  static bool pingDue(int? lastPingMs, int nowMs) =>
      lastPingMs == null ||
      nowMs - lastPingMs >= pingInterval.inMilliseconds;

  /// Random UUID v4 (anonymous install identity). Pure given the
  /// byte source, for tests.
  static String newInstallId([List<int> Function(int n)? randomBytes]) {
    final bytes = randomBytes != null
        ? List<int>.of(randomBytes(16))
        : List<int>.generate(16, (_) => math.Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
    String hex(int i) => bytes[i].toRadixString(16).padLeft(2, '0');
    final h = [for (var i = 0; i < 16; i++) hex(i)].join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  /// Fire-and-forget ping. Never throws; a failed ping simply
  /// retries on a later launch (the throttle timestamp is only
  /// written after a successful ping).
  static Future<void> ping() async {
    try {
      if (!AppConfig.isConfigured) return;
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (!pingDue(prefs.getInt(_kLastPingMs), nowMs)) return;
      var installId = prefs.getString(_kInstallId);
      if (installId == null || installId.isEmpty) {
        installId = newInstallId();
        await prefs.setString(_kInstallId, installId);
      }
      var version = '';
      try {
        version = (await PackageInfo.fromPlatform()).version;
      } catch (_) {}
      final response = await http
          .post(
            Uri.parse(
              '${AppConfig.supabaseUrl}/rest/v1/rpc/audiobox_ping_install',
            ),
            headers: {
              'apikey': AppConfig.supabaseAnonKey,
              'Authorization': 'Bearer ${AppConfig.supabaseAnonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'p_install_id': installId,
              'p_app_version': version,
              'p_platform': Platform.operatingSystem,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        await prefs.setInt(_kLastPingMs, nowMs);
      }
    } catch (_) {
      // Offline / backend not set up yet: silent, retry next launch.
    }
  }
}
