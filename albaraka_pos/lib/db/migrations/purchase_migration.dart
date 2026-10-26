// lib/db/migrations/purchase_migration.dart
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// ترحيل تزايدي v22 -> v23: جداول فواتير المشتريات المحلية.
/// يُعيد استخدام economic_event_registry_local (منشأ في ترحيل المرتجعات)
/// مع event_type = 'PURCHASE'، ولا ينشئ أي نظام ترقيم مستقل —
/// رقم الفاتورة اختياري حاليًا (TODO(numbering) يربطه بآلية الترقيم الفعلية لاحقًا).
Future<int> migratePurchases(Database db) async {
  final beforeVersion = await _readUserVersion(db);
  final existedPurchases = await _tableExists(db, 'purchases_local');
  final existedLines = await _tableExists(db, 'purchase_lines_local');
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
    CREATE TABLE IF NOT EXISTS purchases_local (
      id                  TEXT PRIMARY KEY,
      client_transaction_id TEXT NOT NULL UNIQUE,
      invoice_number      TEXT,
      occurred_at         TEXT NOT NULL,
      payment_method      TEXT NOT NULL DEFAULT 'cash',
      currency_code       TEXT NOT NULL DEFAULT '1',
      exchange_rate       REAL,
      cash_box            TEXT,
      supplier_name       TEXT,
      warehouse           TEXT,
      account             TEXT,
      classification      TEXT,
      shipping            TEXT,
      address             TEXT,
      department          TEXT,
      cost_center         TEXT,
      region              TEXT,
      operation_code      TEXT,
      attachments         TEXT,
      statement           TEXT,
      subtotal            REAL NOT NULL DEFAULT 0,
      expenses            REAL NOT NULL DEFAULT 0,
      discount            REAL NOT NULL DEFAULT 0,
      total               REAL NOT NULL DEFAULT 0,
      status              TEXT NOT NULL DEFAULT 'pending',
      synced_at           TEXT,
      created_at          TEXT NOT NULL
    )
  ''');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS purchase_lines_local (
      id            TEXT PRIMARY KEY,
      purchase_id   TEXT NOT NULL,
      item_code     TEXT,
      item_name     TEXT,
      unit          TEXT,
      expiry_date   TEXT,
      specs         TEXT,
      quantity      REAL NOT NULL,
      free_quantity REAL NOT NULL DEFAULT 0,
      unit_price    REAL NOT NULL,
      line_discount REAL NOT NULL DEFAULT 0,
      line_total    REAL NOT NULL,
      barcode       TEXT,
      new_price     REAL,
      percentage    REAL,
      notes         TEXT,
      statement     TEXT,
      details       TEXT,
      created_at    TEXT NOT NULL,
      FOREIGN KEY (purchase_id) REFERENCES purchases_local(id) ON DELETE CASCADE
    )
  ''');

  await db.execute(
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_purchases_client_tx "
    "ON purchases_local(client_transaction_id)",
  );
  await db.execute(
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_purchases_invoice_number "
    "ON purchases_local(invoice_number)",
  );
  await db.execute(
    "CREATE INDEX IF NOT EXISTS idx_purchase_lines_purchase "
    "ON purchase_lines_local(purchase_id)",
  );

  final createdAny = !existedPurchases || !existedLines || !existedEvents;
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
  final val = rows.first.values.first;
  if (val is int) return val;
  return int.tryParse(val?.toString() ?? '0') ?? 0;
}

Future<bool> _tableExists(Database db, String table) async {
  final rows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
    [table],
  );
  return rows.isNotEmpty;
}
