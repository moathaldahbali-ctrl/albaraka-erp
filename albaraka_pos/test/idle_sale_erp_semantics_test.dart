import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('stock-related last-sale queries exclude ERP-local-only invoices', () {
    final alerts = File('lib/screens/reports/alerts_screen.dart')
        .readAsStringSync();
    final expired = File('lib/screens/reports/expired_products_screen.dart')
        .readAsStringSync();

    expect(
      RegExp(
        "WHERE sl\\.product_id = p\\.id AND s\\.status != 'erp_local_only'",
      ).allMatches(alerts).length,
      3,
    );
    expect(
      RegExp(
        "WHERE sl\\.product_id = products_local\\.id AND s\\.status != 'erp_local_only'",
      ).allMatches(expired).length,
      1,
    );
    expect(
      RegExp(r'WHERE p\.stock_qty > 0\s+AND\s+\([\s\S]*?ORDER BY last_sale ASC')
          .hasMatch(alerts),
      isTrue,
    );
  });

  test('idle alert counts POS sales only and applies stock-positive guard to both branches', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE products_local (
              id TEXT PRIMARY KEY, stock_qty REAL NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE sales_local (
              id TEXT PRIMARY KEY, occurred_at TEXT NOT NULL, status TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE sale_lines_local (
              id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT NOT NULL
            )
          ''');
        },
      ),
    );
    try {
      final now = DateTime.now().toUtc();
      final cutoff = now.subtract(const Duration(days: 90)).toIso8601String();
      Future<void> addProduct(String id, double stock) async {
        await db.insert('products_local', {'id': id, 'stock_qty': stock});
      }

      Future<void> addSale(
        String id,
        String productId,
        String status,
        int ageDays,
      ) async {
        await db.insert('sales_local', {
          'id': id,
          'status': status,
          'occurred_at': now
              .subtract(Duration(days: ageDays))
              .toIso8601String(),
        });
        await db.insert('sale_lines_local', {
          'id': 'line-$id',
          'sale_id': id,
          'product_id': productId,
        });
      }

      await addProduct('only-erp', 5);
      await addProduct('old-pos', 7);
      await addProduct('recent-pos', 4);
      await addProduct('zero-stock-no-sale', 0);
      await addSale('erp-recent', 'only-erp', 'erp_local_only', 2);
      await addSale('pos-old', 'old-pos', 'synced', 120);
      await addSale('pos-recent', 'recent-pos', 'synced', 5);

      final rows = await db.rawQuery(
        '''
        SELECT p.id,
          (SELECT MAX(s.occurred_at) FROM sale_lines_local sl
           JOIN sales_local s ON s.id = sl.sale_id
           WHERE sl.product_id = p.id AND s.status != 'erp_local_only') AS last_sale
        FROM products_local p
        WHERE p.stock_qty > 0
          AND (
            (SELECT MAX(s.occurred_at) FROM sale_lines_local sl
             JOIN sales_local s ON s.id = sl.sale_id
             WHERE sl.product_id = p.id AND s.status != 'erp_local_only') < ?
            OR (SELECT MAX(s.occurred_at) FROM sale_lines_local sl
                JOIN sales_local s ON s.id = sl.sale_id
                WHERE sl.product_id = p.id AND s.status != 'erp_local_only') IS NULL
          )
        ORDER BY last_sale ASC
      ''',
        [cutoff],
      );
      final idleIds = rows.map((row) => row['id']).toSet();
      expect(idleIds, contains('only-erp'));
      expect(idleIds, contains('old-pos'));
      expect(idleIds, isNot(contains('recent-pos')));
      expect(idleIds, isNot(contains('zero-stock-no-sale')));

      final onlyErpHistory = await db.rawQuery(
        '''
        SELECT (SELECT MAX(s.occurred_at) FROM sale_lines_local sl
                JOIN sales_local s ON s.id = sl.sale_id
                WHERE sl.product_id = p.id AND s.status != 'erp_local_only') AS last_sale
        FROM products_local p WHERE p.id = ?
      ''',
        ['only-erp'],
      );
      expect(onlyErpHistory.single['last_sale'], isNull);
    } finally {
      await db.close();
    }
  });
}
