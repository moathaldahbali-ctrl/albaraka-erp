import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/sync/sync_manager.dart';

const String localSaleId = '11111111-1111-4111-8111-aaaaaaaaaaaa';
const String localLineId = '22222222-2222-4222-8222-bbbbbbbbbbbb';
const String localProductId = '33333333-3333-4333-8333-cccccccccccc';
const String localTransactionId = '44444444-4444-4444-8444-dddddddddddd';
const String testInvoiceNumber = 'TEST-LINE-MISMATCH-001';
const String testBranchId = '66666666-6666-4666-8666-eeeeeeeeeeee';
const String testWarehouseId = '77777777-7777-4777-8777-ffffffffffff';
const String testCustomerId = '88888888-8888-4888-8888-000000000000';
const String testRegisterSessionId = '99999999-9999-4999-8999-111111111111';

void main() {
  late Database db;
  late SyncManager syncManager;

  setUp(() async {
    _MismatchQuantityLink.mismatchQuantityOnVerification = false;
    LocalDatabase.dbPathOverrideForTest = inMemoryDatabasePath;
    db = await LocalDatabase.instance.database;

    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('sales_local', {
      'id': localSaleId,
      'invoice_number': testInvoiceNumber,
      'branch_id': testBranchId,
      'warehouse_id': testWarehouseId,
      'customer_id': testCustomerId,
      'register_session_id': testRegisterSessionId,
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
  });

  tearDown(() async {
    await LocalDatabase.instance.closeForTest();
    LocalDatabase.dbPathOverrideForTest = null;
  });

  test(
    'lost ACK with line quantity mismatch keeps the sale pending and unsynced',
    () async {
      _MismatchQuantityLink.mismatchQuantityOnVerification = true;

      final fakeLink = _MismatchQuantityLink();
      final client = GraphQLClient(link: fakeLink, cache: GraphQLCache());

      final firstResult = await syncManager.syncPendingSales(client);

      expect(firstResult.total, 1);
      expect(firstResult.synced, 0);
      expect(firstResult.failed, 1);

      var localRows = await db.query(
        'sales_local',
        where: 'id = ?',
        whereArgs: [localSaleId],
        limit: 1,
      );

      expect(localRows, hasLength(1));
      expect(localRows.single['status'], 'pending');
      expect(localRows.single['synced_at'], isNull);

      final secondResult = await syncManager.syncPendingSales(client);

      expect(secondResult.total, 1);
      expect(secondResult.synced, 0);
      expect(secondResult.failed, 1);

      localRows = await db.query(
        'sales_local',
        where: 'id = ?',
        whereArgs: [localSaleId],
        limit: 1,
      );

      expect(localRows, hasLength(1));
      expect(localRows.single['status'], 'pending');
      expect(localRows.single['synced_at'], isNull);

      expect(fakeLink.savedInvoices, hasLength(1));
      expect(fakeLink.attempts, hasLength(2));
    },
  );

  test(
    'lost ACK with identical line data marks the sale as synced',
    () async {
      _MismatchQuantityLink.mismatchQuantityOnVerification = false;

      final fakeLink = _MismatchQuantityLink();
      final client = GraphQLClient(link: fakeLink, cache: GraphQLCache());

      final firstResult = await syncManager.syncPendingSales(client);

      expect(firstResult.total, 1);
      expect(firstResult.synced, 0);
      expect(firstResult.failed, 1);

      final secondResult = await syncManager.syncPendingSales(client);

      expect(secondResult.total, 1);
      expect(secondResult.synced, 1);
      expect(secondResult.failed, 0);

      final localRows = await db.query(
        'sales_local',
        where: 'id = ?',
        whereArgs: [localSaleId],
        limit: 1,
      );

      expect(localRows, hasLength(1));
      expect(localRows.single['status'], 'synced');
      expect(localRows.single['synced_at'], isA<String>());

      expect(fakeLink.savedInvoices, hasLength(1));
      expect(fakeLink.attempts, hasLength(2));
    },
  );
}

class _SaleAttempt {
  final String saleId;
  final String invoiceNumber;
  final String clientTransactionId;
  final List<String> lineIds;
  final Map<String, dynamic> salePayload;

  const _SaleAttempt({
    required this.saleId,
    required this.invoiceNumber,
    required this.clientTransactionId,
    required this.lineIds,
    required this.salePayload,
  });
}

class _MismatchQuantityLink extends Link {
  static bool mismatchQuantityOnVerification = false;

  final Map<String, _SaleAttempt> savedInvoices = {};
  final List<_SaleAttempt> attempts = [];

  bool failNextVerification = true;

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
      final salePayload = Map<String, dynamic>.from(
        request.variables['sale'] as Map,
      );

      final event = Map<String, dynamic>.from(
        salePayload['economic_event_registry'] as Map,
      );

      final eventData = Map<String, dynamic>.from(event['data'] as Map);

      final saleLines = Map<String, dynamic>.from(
        salePayload['sale_lines'] as Map,
      );

      final lines = (saleLines['data'] as List)
          .map((line) => Map<String, dynamic>.from(line as Map))
          .toList();

      final attempt = _SaleAttempt(
        saleId: salePayload['id'] as String,
        invoiceNumber: salePayload['invoice_number'] as String,
        clientTransactionId: eventData['client_transaction_id'] as String,
        lineIds: lines.map((line) => line['id'] as String).toList(),
        salePayload: salePayload,
      );

      attempts.add(attempt);

      final existing = savedInvoices[attempt.invoiceNumber];

      if (existing == null) {
        savedInvoices[attempt.invoiceNumber] = attempt;
        throw StateError('Simulated response loss after server commit');
      }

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
      if (failNextVerification) {
        failNextVerification = false;
        throw StateError('Simulated temporary verification failure');
      }

      final clientTxId = request.variables['clientTxId'] as String;

      final matches = savedInvoices.values
          .where((attempt) => attempt.clientTransactionId == clientTxId)
          .toList();

      if (matches.length != 1) {
        yield Response(
          data: {
            '__typename': 'query_root',
            'sales': [],
          },
          response: {},
        );

        return;
      }

      final saved = matches.single;
      final sale = saved.salePayload;

      final saleLines = Map<String, dynamic>.from(sale['sale_lines'] as Map);
      final lines = (saleLines['data'] as List)
          .map((line) => Map<String, dynamic>.from(line as Map))
          .toList();

      yield Response(
        data: {
          '__typename': 'query_root',
          'sales': [
            {
              '__typename': 'sales',
              'id': sale['id'],
              'client_transaction_id': saved.clientTransactionId,
              'invoice_number': sale['invoice_number'],
              'occurred_at': sale['occurred_at'],
              'branch_id': sale['branch_id'],
              'warehouse_id': sale['warehouse_id'],
              'customer_id': sale['customer_id'],
              'register_session_id': sale['register_session_id'],
              'total': sale['total'].toString(),
              'payment_method': sale['payment_method'],
              'paid_amount': sale['paid_amount']?.toString(),
              'change_amount': sale['change_amount']?.toString(),
              'customer_name': sale['customer_name'],
              'cashier_id': sale['cashier_id'],
              'sale_lines': lines.map((line) {
                final quantity =
                    _MismatchQuantityLink.mismatchQuantityOnVerification
                        ? '2.0'
                        : line['quantity'].toString();
                return {
                  '__typename': 'sale_lines',
                  'id': line['id'],
                  'product_id': line['product_id'],
                  'product_unit_id': line['product_unit_id'],
                  'quantity': quantity,
                  'unit_price': line['unit_price'].toString(),
                  'subtotal': line['subtotal'].toString(),
                };
              }).toList(),
            },
          ],
        },
        response: {},
      );

      return;
    }

    throw StateError(
      'Unexpected GraphQL operation; '
      'variable keys: ${request.variables.keys.toList()}',
    );
  }
}