import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:graphql/client.dart';
import 'package:http/http.dart' as http;
import '../db/local_db.dart';
import '../core/env.dart';

/// جلسة مستخدم Nhost
class AuthSession {
  final String accessToken;
  final String refreshToken;
  final String userId;
  final String role;
  AuthSession({required this.accessToken, required this.refreshToken, required this.userId, required this.role});
}

/// v9.2 — نظام الصلاحيات (محفوظ كما هو)
/// v8.3.13 — تمت إضافة Nhost Auth (JWT)
class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  AuthSession? _currentSession;
  AuthSession? get currentSession => _currentSession;

  final Set<String> _permissions = {};
  String? _username;
  String? _roleName;

  Set<String> get permissions => Set.unmodifiable(_permissions);
  String? get username => _username;
  String? get roleName => _roleName;
  bool get isLoaded => _username != null;

  bool has(String slug) => _permissions.contains(slug);
  bool hasAny(List<String> slugs) => slugs.any(_permissions.contains);
  bool hasAll(List<String> slugs) => slugs.every(_permissions.contains);

  /// تسجيل الدخول عبر Nhost Auth
  /// تسجيل الدخول عبر Nhost Auth
  Future<void> loginWithPin(String username, String pin) async {
    final email = '$username@albaraka.local';
    final password = '$pin-albaraka-secure';
    final url = Uri.parse('${Env.nhostAuthUrl}/signin/email-password');
    
    debugPrint('[Auth] POST $url');
debugPrint('[Auth] Email: $email | Password: $password');
    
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
  }

  Future<void> logout() async {
    _currentSession = null;
    clear();
  }

  Map<String, dynamic> _decodeJwt(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return {};
      return jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    } catch (_) { return {}; }
  }

  // ==========================================
  // الكود الأصلي لإدارة الصلاحيات (بدون تغيير)
  // ==========================================

  Future<void> loadForCurrentUser(GraphQLClient client) async {
    final userId = _currentSession?.userId ?? await LocalDatabase.instance.getCurrentUserId();
    if (userId == null || userId.isEmpty) {
      debugPrint('[Auth] No current user id');
      clear();
      return;
    }
    _username = userId;

    try {
      final ok = await _loadFromHasura(client, userId);
      if (ok) {
        await _saveCache(userId);
        _applyRoleFilters();
        debugPrint('[Auth] ${_permissions.length} perms loaded for $userId ($_roleName)');
        return;
      }
    } catch (e) {
      debugPrint('[Auth] Hasura load failed: $e');
    }

    final ok = await _loadCache(userId);
    _applyRoleFilters();
    if (!ok) debugPrint('[Auth] No cache for $userId');
  }

  Future<bool> _loadFromHasura(GraphQLClient client, String userId) async {
    final q = gql(r'''
      query GetUserPerms($userId: uuid!) {
        users(where: {id: {_eq: $userId}}, limit: 1) {
          id
          user_roles {
            role {
              name
              role_permissions {
                permission { slug }
              }
            }
          }
        }
      }
    ''');

    final res = await client.query(QueryOptions(
      document: q,
      variables: {'userId': userId},
    ));

    if (res.hasException) return false;
    final users = res.data?['users'] as List<dynamic>?;
    if (users == null || users.isEmpty) return false;

    _permissions.clear();
    _roleName = null;

    final userRoles = users.first['user_roles'] as List<dynamic>? ?? [];
    for (final ur in userRoles) {
      final role = ur['role'];
      if (role == null) continue;
      _roleName ??= role['name'] as String?;
      final rps = role['role_permissions'] as List<dynamic>? ?? [];
      for (final rp in rps) {
        final perm = rp['permission'];
        if (perm == null) continue;
        final slug = perm['slug'] as String?;
        if (slug != null) _permissions.add(slug);
      }
    }
    return true;
  }

  Future<void> _saveCache(String userId) async {
    final db = await LocalDatabase.instance.database;
    final value = '${_roleName ?? ''}|${_permissions.join(',')}';
    final key = 'perms:$username';
    await db.rawInsert(
      "INSERT OR REPLACE INTO drafts_local (key, value, updated_at) VALUES (?, ?, ?)",
      [key, value, DateTime.now().toIso8601String()],
    );
  }

  Future<bool> _loadCache(String userId) async {
    try {
      final db = await LocalDatabase.instance.database;
      final rows = await db.query('drafts_local',
          where: 'key = ?', whereArgs: ['perms:$username'], limit: 1);
      if (rows.isEmpty) return false;
      final raw = rows.first['value'] as String? ?? '';
      final parts = raw.split('|');
      if (parts.length < 2) return false;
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