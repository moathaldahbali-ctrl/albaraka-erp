import 'package:graphql_flutter/graphql_flutter.dart';

import '../core/env.dart';

/// v8.3.12.5 — Single GraphQL client. ADR-016.
///
/// In v8.3.12.5 this uses legacy admin secret.
/// In v8.3.13 it will swap the header for AuthLink (JWT) — only this file changes.
class GraphQLClientService {
  GraphQLClientService._();
  static final GraphQLClientService instance = GraphQLClientService._();

  GraphQLClient? _client;

  bool get isInitialized => _client != null;

  GraphQLClient get client {
    final c = _client;
    if (c == null) {
      throw StateError(
        'GraphQLClientService not initialized. Call initialize() first.',
      );
    }
    return c;
  }

  Future<void> initialize() async {
    if (_client != null) return;

    if (Env.isJwtMode) {
      throw UnimplementedError(
        'AUTH_MODE=jwt requires v8.3.13. Use AUTH_MODE=legacy for now.',
      );
    }

    final endpoint = Env.hasuraEndpoint;
    final secret = Env.hasuraAdminSecret;
    if (secret.isEmpty) {
      throw StateError('HASURA_ADMIN_SECRET missing in .env (legacy mode)');
    }

    _client = GraphQLClient(
      link: HttpLink(
        endpoint,
        defaultHeaders: {
          'x-hasura-admin-secret': secret,
        },
      ),
      cache: GraphQLCache(store: InMemoryStore()),
    );
  }

  /// Test-only: replace client with a mock.
  void overrideClientForTest(GraphQLClient c) {
    _client = c;
  }

  /// Test-only: reset singleton.
  void resetForTest() {
    _client = null;
  }
}