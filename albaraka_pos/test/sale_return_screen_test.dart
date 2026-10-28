import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/screens/operations/sale_return_screen.dart';

Future<void> _pumpBounded(WidgetTester tester) async {
  // Allow asynchronous SQLite FFI operations to complete.
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });

  // Process a bounded number of widget frames.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late Database db;

  const saleId = 'sale-screen-test-001';
  const lineId = 'line-screen-test-001';
  const productId = 'product-screen-test-001';
  const invoiceNumber = 'INV-SCREEN-UNIT-12';

  setUp(() async {
    LocalDatabase.dbPathOverrideForTest = inMemoryDatabasePath;

    db = await LocalDatabase.instance.database;

    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('products_local', {
      'id': productId,
      'name': 'Widget test product',
      'sku': 'WIDGET-UNIT-12',
      'standard_cost': 5.0,
      'sale_price': 10.0,
      'unit_id': 'unit-pack',
      'category_slug': 'test',
      'stock_qty': 0.0,
      'synced_at': now,
    });

    await db.insert('sales_local', {
      'id': saleId,
      'invoice_number': invoiceNumber,
      'client_transaction_id': 'sale-screen-tx-001',
      'total': 50.0,
      'status': 'synced',
      'branch_id': 'branch-screen-test',
      'warehouse_id': 'warehouse-screen-test',
      'customer_name': 'Widget test customer',
      'payment_method': 'cash',
      'created_at': now,
      'occurred_at': now,
    });

    await db.insert('sale_lines_local', {
      'id': lineId,
      'sale_id': saleId,
      'product_id': productId,
      'product_name': 'Widget test product',
      'product_unit_id': 'unit-pack',
      'unit_code': 'PACK',
      'conversion_factor': 12.0,
      'quantity': 5.0,
      'unit_price': 10.0,
      'subtotal': 50.0,
    });
  });

  tearDown(() async {
    try {
      await LocalDatabase.instance.closeForTest();
    } finally {
      LocalDatabase.dbPathOverrideForTest = null;
    }
  });

  testWidgets(
    'sale return screen carries invoice conversion factor into stock update',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;

      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const MaterialApp(home: SaleReturnScreen()));

      // Allow the screen's asynchronous repository initialization to finish.
      await tester.pump();
      await _pumpBounded(tester);

      final referenceField = find.byType(TextField).first;

      await tester.enterText(referenceField, invoiceNumber);
      await tester.tap(find.byIcon(Icons.search));
      await _pumpBounded(tester);

      // One reference field plus the editable return-quantity cell.
      expect(find.byType(TextField), findsNWidgets(2));

      final returnQuantityField = find.byType(TextField).last;
      await tester.enterText(returnQuantityField, '2');
      await tester.pump();

      await tester.tap(find.byIcon(Icons.save));
      await _pumpBounded(tester);

      List<Map<String, dynamic>>? headers;
      List<Map<String, dynamic>>? lines;
      List<Map<String, dynamic>>? products;

      // sqflite_common_ffi needs the real event loop. Running these
      // queries inside runAsync prevents the FFI channel from hanging
      // inside FakeAsync (which was the cause of the teardown timeout).
      await tester.runAsync(() async {
        headers = await db.query(
          'sale_returns_local',
          where: 'original_sale_id = ?',
          whereArgs: [saleId],
        );

        lines = await db.query(
          'sale_return_lines_local',
          where: 'sale_return_id = ?',
          whereArgs: [headers!.single['id']],
        );

        products = await db.query(
          'products_local',
          where: 'id = ?',
          whereArgs: [productId],
        );
      });

      expect(headers, isNotNull);
      expect(lines, isNotNull);
      expect(products, isNotNull);

      final fetchedHeaders = headers!;
      final fetchedLines = lines!;
      final fetchedProducts = products!;

      expect(fetchedHeaders, hasLength(1));
      expect((fetchedHeaders.single['total'] as num).toDouble(), 20.0);

      expect(fetchedLines, hasLength(1));
      expect(fetchedLines.single['sale_line_id'], lineId);
      expect((fetchedLines.single['quantity'] as num).toDouble(), 2.0);
      expect((fetchedLines.single['conversion_factor'] as num).toDouble(), 12.0);
      expect((fetchedLines.single['returned_base_qty'] as num).toDouble(), 24.0);

      expect(fetchedProducts, hasLength(1));
      expect((fetchedProducts.single['stock_qty'] as num).toDouble(), 24.0);

      print(
        'sale-return-screen-integration=PASS '
        'invoice=$invoiceNumber return-quantity=2 '
        'conversion-factor=12 stock-increase=24',
      );
      // Dispose the screen and grid before tearDown closes SQLite.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
    // Quarantined temporarily: data assertions reached PASS, but widget
    // teardown times out. Re-enable after teardown can complete normally.
    skip: false,
  );
}
