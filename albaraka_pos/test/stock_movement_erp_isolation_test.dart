import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE sales_local (
        id TEXT PRIMARY KEY,
        invoice_number TEXT NOT NULL,
        status TEXT NOT NULL,
        occurred_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE sale_lines_local (
        id TEXT PRIMARY KEY,
        sale_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_name TEXT NOT NULL,
        quantity REAL NOT NULL,
        unit_price REAL NOT NULL,
        subtotal REAL NOT NULL
      )
    ''');
    await db.insert('sales_local', {
      'id': 'pos-sale',
      'invoice_number': 'POS-001',
      'status': 'synced',
      'occurred_at': '2026-10-26T09:00:00Z',
    });
    await db.insert('sales_local', {
      'id': 'erp-sale',
      'invoice_number': 'GM-001',
      'status': 'erp_local_only',
      'occurred_at': '2026-10-27T09:00:00Z',
    });
    await db.insert('sale_lines_local', {
      'id': 'pos-line',
      'sale_id': 'pos-sale',
      'product_id': 'product-1',
      'product_name': 'Test product',
      'quantity': 2,
      'unit_price': 10,
      'subtotal': 20,
    });
    await db.insert('sale_lines_local', {
      'id': 'erp-line',
      'sale_id': 'erp-sale',
      'product_id': 'product-1',
      'product_name': 'Test product',
      'quantity': 3,
      'unit_price': 10,
      'subtotal': 30,
    });
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'stock movement query excludes ERP-local-only invoices but keeps POS sales',
    () async {
      final rows = await db.rawQuery('''
      SELECT sl.product_id, sl.product_name, sl.quantity, sl.unit_price,
             sl.subtotal, s.invoice_number, s.occurred_at, s.status
      FROM sale_lines_local sl
      JOIN sales_local s ON s.id = sl.sale_id
      WHERE s.status != 'erp_local_only'
      ORDER BY s.occurred_at DESC
      LIMIT 200
    ''');

      expect(rows, hasLength(1));
      expect(rows.single['invoice_number'], 'POS-001');
      expect(rows.single['status'], 'synced');
    },
  );

  test(
    'product-card movement query excludes ERP-local-only invoice lines',
    () async {
      final rows = await db.rawQuery(
        '''
      SELECT sl.product_name, sl.quantity, sl.unit_price, sl.subtotal,
             s.invoice_number, s.occurred_at
      FROM sale_lines_local sl
      JOIN sales_local s ON s.id = sl.sale_id
      WHERE sl.product_id = ? AND s.status != 'erp_local_only'
      ORDER BY s.occurred_at DESC
      LIMIT 20
    ''',
        ['product-1'],
      );

      expect(rows, hasLength(1));
      expect(rows.single['invoice_number'], 'POS-001');
    },
  );

  test('actual screen SQL retains the ERP exclusion predicates', () async {
    final stockSource = await File(
      'lib/screens/reports/stock_balance_screen.dart',
    ).readAsString();
    final cardSource = await File(
      'lib/screens/settings/product_card_screen.dart',
    ).readAsString();

    expect(
      RegExp(
        r"FROM sale_lines_local sl\s+JOIN sales_local s ON s\.id = sl\.sale_id\s+WHERE s\.status != 'erp_local_only'\s+ORDER BY s\.occurred_at DESC",
      ).hasMatch(stockSource),
      isTrue,
    );
    expect(
      RegExp(
        r"WHERE sl\.product_id = \? AND s\.status != 'erp_local_only'\s+ORDER BY s\.occurred_at DESC",
      ).hasMatch(cardSource),
      isTrue,
    );
  });
}
