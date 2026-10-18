import 'package:flutter_dotenv/flutter_dotenv.dart';

/// v8.3.12.5 — Centralized environment configuration.
/// Single source of truth for endpoint, secrets, and auth mode.
class Env {
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    await dotenv.load();
    _loaded = true;
  }

  /// Full GraphQL endpoint (e.g. https://.../v1/graphql)
  static String get hasuraEndpoint {
    final v = (dotenv.env['HASURA_ENDPOINT'] ?? '').trim();
    if (v.isEmpty) {
      throw StateError('HASURA_ENDPOINT not found in .env');
    }
    return v;
  }

  /// Host only (used by Socket.connect health probe)
  static String get hasuraHost {
    final uri = Uri.parse(hasuraEndpoint);
    if (uri.host.isEmpty) {
      throw StateError('HASURA_ENDPOINT has no host: $hasuraEndpoint');
    }
    return uri.host;
  }

  /// Admin secret — used ONLY in legacy mode (v8.3.12.5).
  /// Will be removed in v8.3.13 (JWT).
  static String get hasuraAdminSecret =>
      (dotenv.env['HASURA_ADMIN_SECRET'] ?? '').trim();

  /// 'legacy' (admin secret) | 'jwt' (Nhost Auth, v8.3.13+)
  static String get authMode =>
      (dotenv.env['AUTH_MODE'] ?? 'legacy').trim().toLowerCase();

  static bool get isJwtMode => authMode == 'jwt';
  static bool get isLegacyMode => authMode == 'legacy';
}