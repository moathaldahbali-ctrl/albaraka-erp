import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:albaraka_pos/db/local_db.dart';

void main() {
  late Directory tempDir;
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('albaraka_sales_s1_');
    LocalDatabase.dbPathOverrideForTest = p.join(tempDir.path, 'sales_s1.db');
    db = await LocalDatabase.instance.database;

    await LocalDatabase.instance.openSession(
      cashierId: 'cashier-s1-test',
      openingCash: 0,
      cashRegisterId: 'register-s1-test',
      posDeviceId: 'device-s1-test',
      branchId: 'branch-s1-test',
      warehouseId: 'warehouse-s1-test',
    );

    await db.insert('products_local', {
      'id': 'product-s1-test',
      'name': 'S1 test product',
      'sku': 'S1-TEST',
      'standard_cost': 2.0,
      'sale_price': 5.0,
      'unit_id': 'EA',
      'category_slug': 'test',
      'stock_qty': 20.0,
      'synced_at': 'test-fixture',
    });
  });

  tearDown(() async {
    try {
      await LocalDatabase.instance.closeForTest();
    } finally {
      LocalDatabase.dbPathOverrideForTest = null;
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    }
  });

  Map<String, dynamic> item({bool includeProductName = true}) {
    return {
      'product_id': 'product-s1-test',
      if (includeProductName) 'product_name': 'S1 test product',
      'quantity': 2.0,
      'unit_price': 5.0,
      'subtotal': 10.0,
      'product_unit_id': 'unit-s1-test',
      'unit_code': 'EA',
      'conversion_factor': 1.0,
    };
  }

  Future<Map<String, dynamic>> save({
    required String clientTransactionId,
    bool includeProductName = true,
  }) {
    return LocalDatabase.instance.saveInvoice(
      items: [item(includeProductName: includeProductName)],
      total: 10.0,
      paymentMethod: 'cash',
      customerName: 'S1 test customer',
      paidAmount: 10.0,
      changeAmount: 0.0,
      cashierId: 'cashier-s1-test',
      clientTransactionId: clientTransactionId,
    );
  }

  test('replaying the same client transaction ID does not duplicate invoice or lines', () async {
    const txId = 'sales-s1-idempotency-001';

    final first = await save(clientTransactionId: txId);

    // The committed local invoice must still be returned even if the POS session closes.
    await db.update(
      'register_sessions_local',
      {'status': 'closed'},
      where: 'id = ?',
      whereArgs: [(await LocalDatabase.instance.getActiveSession())!['id']],
    );

    final second = await save(clientTransactionId: txId);

    expect(second['id'], first['id']);
    expect(second['invoice_number'], first['invoice_number']);
    expect(second['total'], first['total']);
    expect(await db.query('sales_local'), hasLength(1));
    expect(await db.query('sale_lines_local'), hasLength(1));

    final stock = await db.query(
      'products_local',
      columns: ['stock_qty'],
      where: 'id = ?',
      whereArgs: ['product-s1-test'],
    );
    // This stage deliberately does not change stock behavior.
    expect((stock.single['stock_qty'] as num).toDouble(), 20.0);
  });

  test(
    'a line insert failure rolls back the sale header and all lines',
    () async {
      await expectLater(
        save(
          clientTransactionId: 'sales-s1-atomicity-001',
          includeProductName: false,
        ),
        throwsA(anything),
      );

      expect(await db.query('sales_local'), isEmpty);
      expect(await db.query('sale_lines_local'), isEmpty);
    },
  );
}
