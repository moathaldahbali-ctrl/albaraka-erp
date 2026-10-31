// lib/db/migrations/sale_return_migration.dart
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<int> migrateSaleReturns(Database db) async {
  final beforeVersion = await _readUserVersion(db);

  final existedReturns = await _tableExists(db, 'sale_returns_local');
  final existedLines = await _tableExists(db, 'sale_return_lines_local');
  final existedEvents = await _tableExists(db, 'economic_event_registry_local');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS economic_event_registry_local (
      client_transaction_id TEXT PRIMARY KEY,
      event_type TEXT NOT NULL,
      created_at TEXT NOT NULL,
      synced_at TEXT
    )
  ''');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS sale_returns_local (
      id TEXT PRIMARY KEY,
      client_transaction_id TEXT NOT NULL UNIQUE,
      branch_id TEXT,
      warehouse_id TEXT NOT NULL,
      original_sale_id TEXT NOT NULL,
      original_invoice_number TEXT,
      customer_id TEXT,
      customer_name TEXT,
      user_id TEXT,
      occurred_at TEXT NOT NULL,
      payment_method TEXT NOT NULL DEFAULT 'cash',
      subtotal REAL NOT NULL DEFAULT 0,
      discount REAL NOT NULL DEFAULT 0,
      tax REAL NOT NULL DEFAULT 0,
      total REAL NOT NULL DEFAULT 0,
      paid_amount REAL NOT NULL DEFAULT 0,
      change_amount REAL NOT NULL DEFAULT 0,
      notes TEXT,
      status TEXT NOT NULL DEFAULT 'pending',
      synced_at TEXT,
      created_at TEXT NOT NULL
    )
  ''');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS sale_return_lines_local (
      id TEXT PRIMARY KEY,
      sale_return_id TEXT NOT NULL,
      sale_line_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      product_unit_id TEXT,
      unit_code TEXT,
      conversion_factor REAL NOT NULL DEFAULT 1,
      quantity REAL NOT NULL,
      unit_price REAL NOT NULL,
      subtotal REAL NOT NULL,
      returned_base_qty REAL NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      FOREIGN KEY (sale_return_id) REFERENCES sale_returns_local(id) ON DELETE CASCADE
    )
  ''');

  await db.execute('''
    CREATE UNIQUE INDEX IF NOT EXISTS idx_sale_returns_client_tx
      ON sale_returns_local(client_transaction_id)
  ''');

  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_sale_returns_original_sale
      ON sale_returns_local(original_sale_id)
  ''');

  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_sale_return_lines_return
      ON sale_return_lines_local(sale_return_id)
  ''');

  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_sale_return_lines_sale_line
      ON sale_return_lines_local(sale_line_id)
  ''');

  final createdAny = !existedReturns || !existedLines || !existedEvents;
  if (createdAny) {
    final nextVersion = beforeVersion + 1;
    await db.execute('PRAGMA user_version = $nextVersion');
    return nextVersion;
  }

  return beforeVersion;
}

Future<int> _readUserVersion(Database db) async {
  final rows = await db.rawQuery('PRAGMA user_version');
  if (rows.isEmpty) return 0;
  final value = rows.first.values.first;
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '0') ?? 0;
}

Future<bool> _tableExists(Database db, String table) async {
  final rows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
    [table],
  );
  return rows.isNotEmpty;
}