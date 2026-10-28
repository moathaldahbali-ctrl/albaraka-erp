import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:albaraka_pos/db/migrations/sale_return_migration.dart';
import 'package:albaraka_pos/services/sale_return_repository.dart';

void main() {
  late Database db;
  late SaleReturnRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE sales_local (
              id TEXT PRIMARY KEY,
              invoice_number TEXT,
              branch_id TEXT,
              warehouse_id TEXT,
              customer_id TEXT,
              customer_name TEXT,
              payment_method TEXT
            )
          ''');

          await database.execute('''
            CREATE TABLE sale_lines_local (
              id TEXT PRIMARY KEY,
              sale_id TEXT NOT NULL,
              product_id TEXT NOT NULL,
              product_unit_id TEXT,
              unit_code TEXT,
              conversion_factor REAL,
              quantity REAL NOT NULL,
              unit_price REAL NOT NULL,
              subtotal REAL NOT NULL
            )
          ''');

          await database.execute('''
            CREATE TABLE products_local (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              sku TEXT,
              standard_cost REAL NOT NULL,
              sale_price REAL NOT NULL,
              unit_id TEXT,
              category_slug TEXT,
              stock_qty REAL,
              synced_at TEXT NOT NULL
            )
          ''');
        },
      ),
    );

    await migrateSaleReturns(db);

    await db.insert('sales_local', {
      'id': 'sale-1',
      'invoice_number': 'INV-1',
      'branch_id': 'branch-1',
      'warehouse_id': 'warehouse-1',
      'customer_name': 'Test customer',
      'payment_method': 'cash',
    });

    await db.insert('products_local', {
      'id': 'product-1',
      'name': 'Test product',
      'standard_cost': 0.0,
      'sale_price': 10.0,
      'stock_qty': 0.0,
      'synced_at': '2026-10-25T00:00:00Z',
    });

    await db.insert('sale_lines_local', {
      'id': 'line-1',
      'sale_id': 'sale-1',
      'product_id': 'product-1',
      'product_unit_id': 'unit-1',
      'unit_code': 'EA',
      'conversion_factor': 1.0,
      'quantity': 5.0,
      'unit_price': 10.0,
      'subtotal': 50.0,
    });

    repository = SaleReturnRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('reject duplicate return lines when aggregate quantity exceeds sold quantity', () async {
    final draft = SaleReturnDraft(
      originalSaleId: 'sale-1',
      warehouseId: 'warehouse-1',
      items: const [
        SaleReturnLineInput(
          saleLineId: 'line-1',
          productId: 'product-1',
          productUnitId: 'unit-1',
          unitCode: 'EA',
          conversionFactor: 1.0,
          quantity: 3.0,
          unitPrice: 10.0,
          subtotal: 30.0,
        ),
        SaleReturnLineInput(
          saleLineId: 'line-1',
          productId: 'product-1',
          productUnitId: 'unit-1',
          unitCode: 'EA',
          conversionFactor: 1.0,
          quantity: 3.0,
          unitPrice: 10.0,
          subtotal: 30.0,
        ),
      ],
    );

    await expectLater(repository.saveReturn(draft), throwsA(isA<StateError>()));

    expect(await db.query('sale_returns_local'), isEmpty);
    expect(await db.query('sale_return_lines_local'), isEmpty);

    final stockRows = await db.query(
      'products_local',
      where: 'id = ?',
      whereArgs: ['product-1'],
    );

    expect(stockRows, hasLength(1));
    expect((stockRows.single['stock_qty'] as num).toDouble(), 0.0);
  });
  test('save valid return once and replay same client transaction id without double stock', () async {
    const clientTransactionId = 'return-tx-idempotency-001';

    final draft = SaleReturnDraft(
      originalSaleId: 'sale-1',
      warehouseId: 'warehouse-1',
      clientTransactionId: clientTransactionId,
      items: const [
        SaleReturnLineInput(
          saleLineId: 'line-1',
          productId: 'product-1',
          productUnitId: 'unit-1',
          unitCode: 'EA',
          conversionFactor: 1.0,
          quantity: 2.0,
          unitPrice: 10.0,
          subtotal: 20.0,
        ),
      ],
      expectedTotal: 20.0,
    );

    final first = await repository.saveReturn(draft);

    expect(first.clientTransactionId, clientTransactionId);
    expect(first.total, 20.0);

    final second = await repository.saveReturn(draft);

    expect(second.id, first.id);
    expect(second.clientTransactionId, clientTransactionId);
    expect(second.total, first.total);

    expect(await db.query('sale_returns_local'), hasLength(1));
    expect(await db.query('sale_return_lines_local'), hasLength(1));
    expect(await db.query('economic_event_registry_local'), hasLength(1));

    final stockRows = await db.query(
      'products_local',
      where: 'id = ?',
      whereArgs: ['product-1'],
    );

    expect(stockRows, hasLength(1));
    expect((stockRows.single['stock_qty'] as num).toDouble(), 2.0);

    print(
      'sale-return-idempotency=PASS '
      'one-header one-line stock-increased-once',
    );
  });
  test('rejects subsequent return when cumulative quantity exceeds original sale quantity', () async {
    const firstTxId = 'return-partial-first-001';
    const secondTxId = 'return-partial-second-001';

    final firstDraft = SaleReturnDraft(
      originalSaleId: 'sale-1',
      warehouseId: 'warehouse-1',
      clientTransactionId: firstTxId,
      expectedTotal: 30.0,
      items: const [
        SaleReturnLineInput(
          saleLineId: 'line-1',
          productId: 'product-1',
          productUnitId: 'unit-1',
          unitCode: 'EA',
          conversionFactor: 1.0,
          quantity: 3.0,
          unitPrice: 10.0,
          subtotal: 30.0,
        ),
      ],
    );

    final firstResult = await repository.saveReturn(firstDraft);

    expect(firstResult.clientTransactionId, firstTxId);
    expect(firstResult.total, 30.0);

    final secondDraft = SaleReturnDraft(
      originalSaleId: 'sale-1',
      warehouseId: 'warehouse-1',
      clientTransactionId: secondTxId,
      expectedTotal: 30.0,
      items: const [
        SaleReturnLineInput(
          saleLineId: 'line-1',
          productId: 'product-1',
          productUnitId: 'unit-1',
          unitCode: 'EA',
          conversionFactor: 1.0,
          quantity: 3.0,
          unitPrice: 10.0,
          subtotal: 30.0,
        ),
      ],
    );

    await expectLater(
      repository.saveReturn(secondDraft),
      throwsA(isA<StateError>()),
    );

    final headers = await db.query('sale_returns_local');
    final lines = await db.query('sale_return_lines_local');
    final events = await db.query('economic_event_registry_local');

    expect(headers, hasLength(1));
    expect(headers.single['client_transaction_id'], firstTxId);

    expect(lines, hasLength(1));
    expect((lines.single['quantity'] as num).toDouble(), 3.0);

    expect(events, hasLength(1));
    expect(events.single['client_transaction_id'], firstTxId);

    final stockRows = await db.query(
      'products_local',
      where: 'id = ?',
      whereArgs: ['product-1'],
    );

    expect(stockRows, hasLength(1));
    expect((stockRows.single['stock_qty'] as num).toDouble(), 3.0);

    print(
      'sale-return-cumulative-quantity=PASS '
      'first-return=3 second-return=3 rejected '
      'saved-returns=1 stock-increase=3',
    );
  });
  test('converts returned pack quantity to base stock units', () async {
    const txId = 'return-unit-conversion-001';

    // Simulate an original sale line sold in packs of 12 base units.
    await db.update(
      'sale_lines_local',
      {'conversion_factor': 12.0},
      where: 'id = ?',
      whereArgs: ['line-1'],
    );

    final draft = SaleReturnDraft(
      originalSaleId: 'sale-1',
      warehouseId: 'warehouse-1',
      clientTransactionId: txId,
      expectedTotal: 20.0,
      items: const [
        SaleReturnLineInput(
          saleLineId: 'line-1',
          productId: 'product-1',
          productUnitId: 'unit-pack',
          unitCode: 'PACK',
          conversionFactor: 12.0,
          quantity: 2.0,
          unitPrice: 10.0,
          subtotal: 20.0,
        ),
      ],
    );

    final result = await repository.saveReturn(draft);

    expect(result.total, 20.0);

    final lines = await db.query(
      'sale_return_lines_local',
      where: 'sale_return_id = ?',
      whereArgs: [result.id],
    );

    expect(lines, hasLength(1));
    expect((lines.single['quantity'] as num).toDouble(), 2.0);
    expect((lines.single['conversion_factor'] as num).toDouble(), 12.0);
    expect((lines.single['returned_base_qty'] as num).toDouble(), 24.0);

    final products = await db.query(
      'products_local',
      where: 'id = ?',
      whereArgs: ['product-1'],
    );

    expect(products, hasLength(1));
    expect((products.single['stock_qty'] as num).toDouble(), 24.0);

    print(
      'sale-return-unit-conversion=PASS '
      'return-quantity=2 factor=12 stock-increase=24',
    );
  });
  test(
    'calculates return subtotal, discount, tax and total consistently',
    () async {
      const txId = 'return-accounting-001';

      final draft = SaleReturnDraft(
        originalSaleId: 'sale-1',
        warehouseId: 'warehouse-1',
        clientTransactionId: txId,
        discount: 2.0,
        tax: 1.0,
        paidAmount: 19.0,
        changeAmount: 0.0,
        expectedTotal: 19.0,
        items: const [
          SaleReturnLineInput(
            saleLineId: 'line-1',
            productId: 'product-1',
            productUnitId: 'unit-1',
            unitCode: 'EA',
            conversionFactor: 1.0,
            quantity: 2.0,
            unitPrice: 10.0,
            subtotal: 20.0,
          ),
        ],
      );

      final result = await repository.saveReturn(draft);

      expect(result.subtotal, 20.0);
      expect(result.discount, 2.0);
      expect(result.tax, 1.0);
      expect(result.total, 19.0);

      final headers = await db.query(
        'sale_returns_local',
        where: 'id = ?',
        whereArgs: [result.id],
      );

      expect(headers, hasLength(1));
      expect((headers.single['subtotal'] as num).toDouble(), 20.0);
      expect((headers.single['discount'] as num).toDouble(), 2.0);
      expect((headers.single['tax'] as num).toDouble(), 1.0);
      expect((headers.single['total'] as num).toDouble(), 19.0);
      expect((headers.single['paid_amount'] as num).toDouble(), 19.0);
      expect((headers.single['change_amount'] as num).toDouble(), 0.0);

      final lines = await db.query(
        'sale_return_lines_local',
        where: 'sale_return_id = ?',
        whereArgs: [result.id],
      );

      expect(lines, hasLength(1));
      expect((lines.single['subtotal'] as num).toDouble(), 20.0);

      print(
        'sale-return-accounting=PASS subtotal=20 discount=2 tax=1 total=19',
      );
    },
  );

  test(
    'rejects mismatched expected total without writes or stock changes',
    () async {
      const txId = 'return-accounting-mismatch-001';

      final draft = SaleReturnDraft(
        originalSaleId: 'sale-1',
        warehouseId: 'warehouse-1',
        clientTransactionId: txId,
        discount: 2.0,
        tax: 1.0,
        expectedTotal: 18.0,
        items: const [
          SaleReturnLineInput(
            saleLineId: 'line-1',
            productId: 'product-1',
            productUnitId: 'unit-1',
            unitCode: 'EA',
            conversionFactor: 1.0,
            quantity: 2.0,
            unitPrice: 10.0,
            subtotal: 20.0,
          ),
        ],
      );

      await expectLater(
        repository.saveReturn(draft),
        throwsA(isA<StateError>()),
      );

      expect(await db.query('sale_returns_local'), isEmpty);
      expect(await db.query('sale_return_lines_local'), isEmpty);
      expect(await db.query('economic_event_registry_local'), isEmpty);

      final stockRows = await db.query(
        'products_local',
        where: 'id = ?',
        whereArgs: ['product-1'],
      );

      expect(stockRows, hasLength(1));
      expect((stockRows.single['stock_qty'] as num).toDouble(), 0.0);

      print('sale-return-accounting-mismatch=PASS no-writes no-stock-change');
    },
  );
}
