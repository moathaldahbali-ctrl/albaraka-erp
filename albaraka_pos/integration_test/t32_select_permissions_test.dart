import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:graphql/client.dart';

import 'package:albaraka_pos/core/env.dart';
import 'package:albaraka_pos/services/auth_service.dart';
import 'package:albaraka_pos/services/graphql_client_service.dart';
import 'package:albaraka_pos/sync/sync_manager.dart';

const String salesQuery = r'''
query T32SelectSales {
  sales(limit: 1) {
    id
    client_transaction_id
    invoice_number
    occurred_at
    branch_id
    warehouse_id
    customer_id
    register_session_id
    total
    payment_method
    paid_amount
    change_amount
    customer_name
    cashier_id
  }
}
''';

const String saleLinesQuery = r'''
query T32SelectSaleLines {
  sale_lines(limit: 1) {
    id
    product_id
    product_unit_id
    quantity
    unit_price
    subtotal
  }
}
''';

const String verifyFixtureQuery = r'''
query T32FindVerifyFixture {
  sales(limit: 10) {
    id
    client_transaction_id
    invoice_number
    occurred_at
    branch_id
    warehouse_id
    customer_id
    register_session_id
    total
    payment_method
    paid_amount
    change_amount
    customer_name
    cashier_id
    sale_lines {
      id
      product_id
      product_unit_id
      quantity
      unit_price
      subtotal
    }
  }
}
''';
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late GraphQLClient client;

  setUpAll(() async {
    await Env.load();

    if (!Env.isJwtMode) {
      throw StateError(
        'ABORTED: AUTH_MODE is not jwt; no permission probe was executed.',
      );
    }

    final username = Platform.environment['ALBARAKA_TEST_USERNAME']?.trim();
    final pin = Platform.environment['ALBARAKA_TEST_PIN'];

    if (username == null || username.isEmpty || pin == null || pin.isEmpty) {
      throw StateError(
        'TEST_CREDENTIALS_MISSING: set ALBARAKA_TEST_USERNAME '
        'and ALBARAKA_TEST_PIN in the local process environment.',
      );
    }

    try {
      await AuthService.instance.loginWithPin(username, pin);
    } catch (_) {
      // Intentionally suppress the exception, since AuthService may
      // include the raw authentication response in its exception text.
      throw StateError(
        'LOGIN_FAILED: verify the test account and Auth endpoint; '
        'response details were suppressed.',
      );
    }

    final session = AuthService.instance.currentSession;

    if (session == null || !AuthService.instance.hasActiveSession) {
      throw StateError(
        'AUTH_FAILED: no active authenticated session was established.',
      );
    }

    final role = session.role.trim().toLowerCase();

    if (role == 'admin' || role == 'hasura_admin') {
      await AuthService.instance.logout();
      throw StateError(
        'ABORTED_ADMIN_ROLE: use an ordinary user account, not an admin account.',
      );
    }

    print('auth=PASS role=$role');

    // Reinitialize the existing client using the confirmed JWT mode.
    // No admin-secret header is used by this branch.
    GraphQLClientService.instance.resetForTest();
    await GraphQLClientService.instance.initialize();
    client = GraphQLClientService.instance.client;
  });

  tearDownAll(() async {
    await AuthService.instance.logout();
    GraphQLClientService.instance.resetForTest();
  });

  testWidgets('T3.2 SELECT permission: sales', (_) async {
    await _runSelectProbe(client, 'sales', salesQuery);
  });

  testWidgets('T3.2 SELECT permission: sale_lines', (_) async {
    await _runSelectProbe(client, 'sale_lines', saleLinesQuery);
  });

  testWidgets('T3.2 VerifySale accepts matching data and rejects mismatches', (
    _,
  ) async {
    final fixtureResult = await client.query(
      QueryOptions(
        document: gql(verifyFixtureQuery),
        fetchPolicy: FetchPolicy.networkOnly,
      ),
    );

    if (fixtureResult.exception != null) {
      fail('BLOCKED-FIXTURE-QUERY: could not fetch a verification fixture.');
    }

    final rawSales = fixtureResult.data?['sales'];
    if (rawSales is! List) {
      fail('BLOCKED-FIXTURE-DATA: sales response was not a list.');
    }

    Map<String, dynamic>? fixture;

    for (final row in rawSales) {
      if (row is! Map) continue;

      final sale = Map<String, dynamic>.from(row);
      final rawLines = sale['sale_lines'];

      if (sale['client_transaction_id'] is String &&
          rawLines is List &&
          rawLines.isNotEmpty &&
          rawLines.every((line) => line is Map)) {
        fixture = sale;
        break;
      }
    }

    if (fixture == null) {
      fail(
        'BLOCKED-NO-VISIBLE-SALE: no visible sale with lines '
        'was available to the cashier.',
      );
    }

    final sale = fixture;
    final clientTxId = sale['client_transaction_id'] as String;
    final rawLines = sale['sale_lines'] as List;

    final lines = rawLines
        .map((line) => Map<String, dynamic>.from(line as Map))
        .toList();

    final manager = SyncManager.instance;

    final matchingAccepted = await manager.verifySaleOnServerForTesting(
      client: client,
      clientTxId: clientTxId,
      salePayload: Map<String, dynamic>.from(sale),
      linePayloads: lines
          .map((line) => Map<String, dynamic>.from(line))
          .toList(),
    );

    expect(
      matchingAccepted,
      isTrue,
      reason: 'VERIFY-MATCH-FAIL: matching server data was rejected.',
    );

    final wrongHeader = Map<String, dynamic>.from(sale);
    wrongHeader['invoice_number'] = '${sale['invoice_number']}__T32_MISMATCH__';

    final headerMismatchAccepted = await manager.verifySaleOnServerForTesting(
      client: client,
      clientTxId: clientTxId,
      salePayload: wrongHeader,
      linePayloads: lines
          .map((line) => Map<String, dynamic>.from(line))
          .toList(),
    );

    expect(
      headerMismatchAccepted,
      isFalse,
      reason: 'VERIFY-HEADER-MISMATCH-FAIL: changed header was accepted.',
    );

    final wrongTotal = Map<String, dynamic>.from(sale);
    final originalTotal = wrongTotal['total'];
    final parsedTotal = originalTotal is num
        ? originalTotal
        : num.tryParse(originalTotal.toString());

    if (parsedTotal == null) {
      fail('BLOCKED-TOTAL-FORMAT: could not parse the fixture total.');
    }

    wrongTotal['total'] = parsedTotal + 1;

    final totalMismatchAccepted = await manager.verifySaleOnServerForTesting(
      client: client,
      clientTxId: clientTxId,
      salePayload: wrongTotal,
      linePayloads: lines
          .map((line) => Map<String, dynamic>.from(line))
          .toList(),
    );

    expect(
      totalMismatchAccepted,
      isFalse,
      reason: 'VERIFY-TOTAL-MISMATCH-FAIL: changed total was accepted.',
    );
    final wrongLines = lines
        .map((line) => Map<String, dynamic>.from(line))
        .toList();

    final originalQuantity = wrongLines.first['quantity'];
    final parsedQuantity = originalQuantity is num
        ? originalQuantity
        : num.tryParse(originalQuantity.toString());

    if (parsedQuantity != null) {
      wrongLines.first['quantity'] = parsedQuantity + 1;
    } else {
      wrongLines.first['product_unit_id'] = '__T32_MISMATCH__';
    }

    final lineMismatchAccepted = await manager.verifySaleOnServerForTesting(
      client: client,
      clientTxId: clientTxId,
      salePayload: Map<String, dynamic>.from(sale),
      linePayloads: wrongLines,
    );

    expect(
      lineMismatchAccepted,
      isFalse,
      reason: 'VERIFY-LINE-MISMATCH-FAIL: changed line was accepted.',
    );

    print(
      'verify-sale=PASS matching=accepted '
      'header-mismatch=rejected total-mismatch=rejected line-mismatch=rejected',
    );
  });
}

Future<void> _runSelectProbe(
  GraphQLClient client,
  String field,
  String query,
) async {
  dynamic result;

  try {
    result = await client.query(
      QueryOptions(document: gql(query), fetchPolicy: FetchPolicy.networkOnly),
    );
  } catch (_) {
    expect(
      false,
      isTrue,
      reason: 'FAIL-NET: request threw before a GraphQL result was received.',
    );
    return;
  }

  final exception = result.exception;

  if (exception != null) {
    final errors = exception.graphqlErrors;

    if (errors.isNotEmpty) {
      final codes = errors
          .map(
            (error) => _safeCode(
              error.extensions?['code']?.toString() ?? 'unspecified',
            ),
          )
          .toSet()
          .toList();

      final diagnostics = [
        ...codes,
        ...errors.map((error) => error.message.toLowerCase()),
      ].join(' ').toLowerCase();

      final String category;

      if (diagnostics.contains('invalid-jwt') ||
          diagnostics.contains('unauthenticated') ||
          diagnostics.contains('authentication-failed')) {
        category = 'FAIL-AUTH';
      } else if (diagnostics.contains('permission') ||
          diagnostics.contains('access-denied') ||
          diagnostics.contains('access denied') ||
          diagnostics.contains('forbidden')) {
        category = 'FAIL-PERM';
      } else if (diagnostics.contains('validation-failed') ||
          diagnostics.contains('not found in type')) {
        category = 'FAIL-SCHEMA';
      } else {
        category = 'FAIL-GRAPHQL';
      }

      expect(false, isTrue, reason: '$category:${codes.join(",")}');
      return;
    }

    if (exception.linkException != null) {
      expect(
        false,
        isTrue,
        reason: 'FAIL-NET:${exception.linkException.runtimeType}',
      );
      return;
    }

    expect(false, isTrue, reason: 'FAIL-EXCEPTION:unspecified');
    return;
  }

  final value = result.data?[field];

  expect(
    value,
    isA<List>(),
    reason: 'FAIL-DATA:missing-or-not-a-list for $field',
  );

  print('probe=$field result=PASS');
}

String _safeCode(String code) {
  if (RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(code)) {
    return code;
  }
  return 'unspecified';
}
