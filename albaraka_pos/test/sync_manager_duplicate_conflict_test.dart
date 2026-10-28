import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/sync/sync_manager.dart';

const String localSaleId = '11111111-1111-4111-8111-111111111111';
const String localLineId = '22222222-2222-4222-8222-222222222222';
const String localProductId = '33333333-3333-4333-8333-333333333333';
const String localTransactionId = '44444444-4444-4444-8444-444444444444';

const String existingServerSaleId =
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

const String existingServerTransactionId =
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

const String testInvoiceNumber = 'TEST-CONFLICT-001';

void main() {
  late Database db;
  late SyncManager syncManager;
  late _ConflictLink fakeLink;

  setUp(() async {
    LocalDatabase.dbPathOverrideForTest = inMemoryDatabasePath;

    db = await LocalDatabase.instance.database;

    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('sales_local', {
      'id': localSaleId,
      'invoice_number': testInvoiceNumber,
      'client_transaction_id': localTransactionId,
      'total': 100.0,
      'status': 'pending',
      'created_at': now,
      'occurred_at': now,
      'payment_method': 'cash',
      'paid_amount': 100.0,
      'change_amount': 0.0,
    });

    await db.insert('sale_lines_local', {
      'id': localLineId,
      'sale_id': localSaleId,
      'product_id': localProductId,
      'product_name': 'Test Product',
      'quantity': 1.0,
      'unit_price': 100.0,
      'subtotal': 100.0,
      'unit_code': 'each',
      'conversion_factor': 1.0,
    });

    syncManager = SyncManager.forTesting(
      hasActiveSession: () => true,
      sessionVersion: () => 1,
    );

    fakeLink = _ConflictLink();
  });

  tearDown(() async {
    await LocalDatabase.instance.closeForTest();
    LocalDatabase.dbPathOverrideForTest = null;
  });

  test(
    'unrelated uniqueness conflict must not mark local sale as synced',
    () async {
      final client = GraphQLClient(
        link: fakeLink,
        cache: GraphQLCache(),
      );

      final result = await syncManager.syncPendingSales(client);

      expect(result.total, 1);
      expect(result.synced, 0);
      expect(result.failed, 1);

      expect(fakeLink.mutationAttempts, 1);

      final rows = await db.query(
        'sales_local',
        where: 'id = ?',
        whereArgs: [localSaleId],
        limit: 1,
      );

      expect(rows, hasLength(1));
      expect(rows.single['status'], 'pending');
      expect(rows.single['synced_at'], isNull);
    },
  );
}

class _ConflictLink extends Link {
  int mutationAttempts = 0;

  @override
  Stream<Response> request(
    Request request, [
    NextLink? forward,
  ]) async* {
    
    if (request.variables.containsKey('ids')) {
      final ids = (request.variables['ids'] as List).cast<String>();

      yield Response(
        data: {
          '__typename': 'query_root',
          'product_units': ids.map((productId) {
            return {
              '__typename': 'product_units',
              'id': '55555555-5555-4555-8555-555555555555',
              'product_id': productId,
              'unit_code': 'each',
            };
          }).toList(),
        },
        response: {},
      );

      return;
    }

    if (request.variables.containsKey('sale')) {
      mutationAttempts++;

      final sale = Map<String, dynamic>.from(
        request.variables['sale'] as Map,
      );

      // The invoice number conflicts with a different server transaction.
      expect(sale['invoice_number'], testInvoiceNumber);
      expect(sale['id'], isNot(existingServerSaleId));
      expect(
        sale['client_transaction_id'],
        isNot(existingServerTransactionId),
      );

      yield Response(
        errors: [
          GraphQLError(
            message: 'Uniqueness violation: invoice_number already exists',
          ),
        ],
        response: {},
      );

      return;
    }

    if (request.variables.containsKey('clientTxId')) {
      yield Response(
        data: {
          '__typename': 'query_root',
          'sales': [],
        },
        response: {},
      );
      return;
    }

    throw StateError(
      'Unexpected GraphQL operation; variable keys: ${request.variables.keys.toList()}',
    );
  }
}