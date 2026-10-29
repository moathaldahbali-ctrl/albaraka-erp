import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:albaraka_pos/services/sale_return_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  late Database db;
  late SaleReturnRepository repository;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE sales_local (
              id TEXT PRIMARY KEY,
              invoice_number TEXT NOT NULL,
              status TEXT
            )
          ''');
          await database.execute('''
            CREATE TABLE sale_returns_local (
              id TEXT PRIMARY KEY,
              client_transaction_id TEXT NOT NULL
            )
          ''');
        },
      ),
    );
    await db.insert('sales_local', {
      'id': 'pos-sale-1',
      'invoice_number': 'POS-INV-001',
      'status': 'synced',
    });
    await db.insert('sales_local', {
      'id': 'erp-sale-1',
      'invoice_number': 'GM-INV-001',
      'status': 'erp_local_only',
    });
    repository = SaleReturnRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'POS finder hides ERP-local-only invoices but still finds POS invoices',
    () async {
      expect(
        await repository.findOriginalSaleByReference('GM-INV-001'),
        isNull,
      );

      final posSale = await repository.findOriginalSaleByReference(
        'POS-INV-001',
      );
      expect(posSale, isNotNull);
      expect(posSale!['id'], 'pos-sale-1');
      expect(posSale['status'], 'synced');
    },
  );

  test('direct saveReturn call rejects ERP-local-only invoice before creating a return', () async {
    final draft = SaleReturnDraft(
      originalSaleId: 'erp-sale-1',
      clientTransactionId: 'erp-return-attempt-001',
      items: const [
        SaleReturnLineInput(
          saleLineId: 'erp-line-1',
          productId: 'product-1',
          productUnitId: null,
          unitCode: null,
          conversionFactor: 1,
          quantity: 1,
          unitPrice: 10,
          subtotal: 10,
        ),
      ],
    );

    await expectLater(repository.saveReturn(draft), throwsA(isA<StateError>()));
    expect(await db.query('sale_returns_local'), isEmpty);
  });
}
