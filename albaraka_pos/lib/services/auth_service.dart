import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:graphql/client.dart';
import 'package:http/http.dart' as http;
import '../db/local_db.dart';
import '../core/env.dart';

class AuthSession {
  final String accessToken;
  final String refreshToken;
  final String userId;
  final String role;
  AuthSession({required this.accessToken, required this.refreshToken, required this.userId, required this.role});
}

class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  AuthSession? _currentSession;
  AuthSession? get currentSession => _currentSession;

  final Set<String> _permissions = {};
  String? _username;
  String? _roleName;

  final ValueNotifier<int> sessionVersion = ValueNotifier<int>(0);

  bool get hasActiveSession {
    final s = _currentSession;
    if (s == null) return false;
    try {
      final parts = s.accessToken.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = payload['exp'];
      if (exp is! int) return false;
      final expiry = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
      return DateTime.now().isBefore(
        expiry.subtract(const Duration(seconds: 30)),
      );
    } catch (_) {
      return false;
    }
  }

  Set<String> get permissions => Set.unmodifiable(_permissions);
  String? get username => _username;
  String? get roleName => _roleName;
  bool get isLoaded => _username != null;

  bool has(String slug) => _permissions.contains(slug);
  bool hasAny(List<String> slugs) => slugs.any(_permissions.contains);
  bool hasAll(List<String> slugs) => slugs.every(_permissions.contains);

  Future<void> loginWithPin(String username, String pin) async {
    final email = '$username@albaraka.local';
    final password = '$pin-albaraka-secure';
    final url = Uri.parse('${Env.nhostAuthUrl}/signin/email-password');

    final res = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );

    if (res.statusCode != 200) {
      throw Exception('Login failed: ${res.body}');
    }

    final data = jsonDecode(res.body);
    final session = data['session'];
    final user = data['user'] ?? session['user'];

    final claims = _decodeJwt(session['accessToken']);
    final role = claims['https://hasura.io/jwt/claims']?['x-hasura-default-role'] ?? 'user';

    _currentSession = AuthSession(
      accessToken: session['accessToken'],
      refreshToken: session['refreshToken'],
      userId: user['id'],
      role: role,
    );

    _username = user['id'];
    _roleName = role;
    sessionVersion.value++;
  }

  Future<void> logout() async {
    _currentSession = null;
    clear();
    sessionVersion.value++;
  }

  Map<String, dynamic> _decodeJwt(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return {};
      return jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    } catch (_) { return {}; }
  }

  Future<void> loadForCurrentUser(GraphQLClient client) async {
    final v0 = sessionVersion.value;
    final userId = _currentSession?.userId ?? await LocalDatabase.instance.getCurrentUserId();
    if (userId == null || userId.isEmpty) {
      debugPrint('[Auth] No current user id');
      clear();
      return;
    }
    _username = userId;

    try {
      final ok = await _loadFromHasura(client, userId, v0: v0);
      if (ok) {
        await _saveCache(userId);
        _applyRoleFilters();
        debugPrint('[Auth] ${_permissions.length} perms loaded for $userId ($_roleName)');
        return;
      }
    } catch (e) {
      debugPrint('[Auth] Hasura load failed: $e');
    }

    if (sessionVersion.value != v0) return;
    final ok = await _loadCache(userId, v0: v0);
    _applyRoleFilters();
    if (!ok) debugPrint('[Auth] No cache for $userId');
  }

  Future<bool> _loadFromHasura(GraphQLClient client, String userId, {int? v0}) async {
    final roleId = _currentSession?.role ?? _roleName;
    if (roleId == null || roleId.isEmpty) return false;

    final q = gql(r'''
      query GetRolePerms($roleId: String!, $userId: uuid!) {
        roles(where: {id: {_eq: $roleId}}, limit: 1) {
          role_permissions {
            permission { id is_active }
          }
        }
        user_permissions_override(where: {user_id: {_eq: $userId}}) {
          is_granted
          permission { id is_active }
        }
      }
    ''');

    if (!hasActiveSession) {
  debugPrint('[Auth-Hasura] aborted: hasActiveSession=false');
  return false;
}
    if (v0 != null && sessionVersion.value != v0) return false;
    final res = await client.query(QueryOptions(
      document: q,
      variables: {'roleId': roleId, 'userId': userId},
      fetchPolicy: FetchPolicy.networkOnly,
    ));

    if (res.hasException) {
  final ex = res.exception;
  final gqlErrors = ex?.graphqlErrors ?? const [];

  final rawMessage = gqlErrors
      .take(2)
      .map((error) => error.message)
      .join(' | ');

  final safeMessage = rawMessage.replaceAll(
    RegExp(
      r'(authorization|access[_ -]?token|refresh[_ -]?token|secret)\s*[:=]\s*\S+',
      caseSensitive: false,
    ),
    r'$1=[REDACTED]',
  );

  final summary = safeMessage.length > 160
      ? '${safeMessage.substring(0, 160)}…'
      : safeMessage;

  debugPrint(
    '[Auth-Hasura] GraphQL failure '
    'type=${ex?.runtimeType}, '
    'graphqlErrors=${gqlErrors.length}, '
    'linkException=${ex?.linkException?.runtimeType}, '
    'message=$summary',
  );

  return false;
}

    final roles = res.data?['roles'] as List<dynamic>?;
    if (roles == null || roles.isEmpty) {
  debugPrint(
    '[Auth-Hasura] roles empty or missing for roleId=$roleId',
  );
  return false;
}

    if (v0 != null && sessionVersion.value != v0) return false;
    _permissions.clear();
    _roleName = roleId;

    final rps = roles.first['role_permissions'] as List<dynamic>? ?? [];
    for (final rp in rps) {
      final perm = rp['permission'];
      if (perm != null && (perm['is_active'] as bool? ?? true)) {
        final id = perm['id'] as String?;
        if (id != null) _permissions.add(id);
      }
    }

    final overrides = res.data?['user_permissions_override'] as List<dynamic>? ?? [];
    for (final ov in overrides) {
      final perm = ov['permission'];
      if (perm != null && (perm['is_active'] as bool? ?? true)) {
        final id = perm['id'] as String?;
        if (id != null) {
          if (ov['is_granted'] as bool? ?? true) {
            _permissions.add(id);
          } else {
            _permissions.remove(id);
          }
        }
      }
    }

    return true;
  }

  Future<void> _saveCache(String userId) async {
    final db = await LocalDatabase.instance.database;
    final value = '${_roleName ?? ''}|${_permissions.join(',')}';
    await db.rawInsert(
      "INSERT OR REPLACE INTO drafts_local (key, value, updated_at) VALUES (?, ?, ?)",
      ['perms:$username', value, DateTime.now().toIso8601String()],
    );
  }

  Future<bool> _loadCache(String userId, {int? v0}) async {
    try {
      final db = await LocalDatabase.instance.database;
      final rows = await db.query('drafts_local',
          where: 'key = ?', whereArgs: ['perms:$username'], limit: 1);
      if (rows.isEmpty) return false;
      final raw = rows.first['value'] as String? ?? '';
      final parts = raw.split('|');
      if (parts.length < 2) return false;
      if (v0 != null && sessionVersion.value != v0) return false;
      _roleName = parts[0].isEmpty ? null : parts[0];
      _permissions
        ..clear()
        ..addAll(parts[1].split(',').where((s) => s.isNotEmpty));
      debugPrint('[Auth] ${_permissions.length} perms from cache for $username');
      return true;
    } catch (_) {
      return false;
    }
  }

  void _applyRoleFilters() {
    final role = (_roleName ?? '').toLowerCase().trim();
    if (role.isEmpty) return;
    final isCashier = role.contains('cashier') || role.contains('\u0643\u0627\u0634\u064A\u0631') || role.contains('kasir');
    if (!isCashier) return;
    const adminOnly = <String>{
      'settings.users', 'settings.users.create', 'settings.users.edit',
      'settings.users.delete', 'sec.user_permissions',
    };
    _permissions.removeAll(adminOnly);
  }

  void clear() {
    _permissions.clear();
    _username = null;
    _roleName = null;
  }
}