import 'package:flutter_dotenv/flutter_dotenv.dart';

class Env {
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    await dotenv.load();
    _loaded = true;
  }

  static String get hasuraEndpoint {
    final v = (dotenv.env['HASURA_ENDPOINT'] ?? '').trim();
    if (v.isEmpty) throw StateError('HASURA_ENDPOINT not found in .env');
    return v;
  }

  static String get hasuraHost {
    final uri = Uri.parse(hasuraEndpoint);
    if (uri.host.isEmpty) throw StateError('HASURA_ENDPOINT has no host');
    return uri.host;
  }

  static String get hasuraAdminSecret =>
      (dotenv.env['HASURA_ADMIN_SECRET'] ?? '').trim();

  static String get authMode =>
      (dotenv.env['AUTH_MODE'] ?? 'legacy').trim().toLowerCase();

  static bool get isJwtMode => authMode == 'jwt';
  static bool get isLegacyMode => authMode == 'legacy';

  static String get nhostAuthUrl {
    final v = (dotenv.env['NHOST_AUTH_URL'] ?? '').trim();
    if (v.isEmpty) throw StateError('NHOST_AUTH_URL not found in .env');
    return v;
  }
}