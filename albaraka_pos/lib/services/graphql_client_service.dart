import 'package:graphql_flutter/graphql_flutter.dart';
import '../core/env.dart';
import 'auth_service.dart';

class GraphQLClientService {
  GraphQLClientService._();
  static final GraphQLClientService instance = GraphQLClientService._();

  GraphQLClient? _client;

  GraphQLClient get client {
    final c = _client;
    if (c == null) {
      throw StateError('GraphQLClientService not initialized.');
    }
    return c;
  }

  Future<void> initialize() async {
    if (_client != null) return;
    final endpoint = Env.hasuraEndpoint;

    if (Env.isJwtMode) {
      _client = GraphQLClient(
        link: AuthLink(getToken: () async {
          final s = AuthService.instance.currentSession;
          if (s == null) return null; // إذا لم يسجل الدخول، لا ترسل الترويسة إطلاقاً
          return 'Bearer ${s.accessToken}';
        }).concat(HttpLink(endpoint)),
        cache: GraphQLCache(store: InMemoryStore()),
      );
    } else {
      final secret = Env.hasuraAdminSecret;
      if (secret.isEmpty) throw StateError('HASURA_ADMIN_SECRET missing');
      _client = GraphQLClient(
        link: HttpLink(endpoint, defaultHeaders: {'x-hasura-admin-secret': secret}),
        cache: GraphQLCache(store: InMemoryStore()),
      );
    }
  }

  void overrideClientForTest(GraphQLClient c) => _client = c;
  void resetForTest() => _client = null;
}