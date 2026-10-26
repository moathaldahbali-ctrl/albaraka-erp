// test/local_db_v22_to_v23_upgrade_test.dart
// إثبات أن الترقية الفعلية لقاعدة قائمة على user_version=22 إلى 23
// (عبر مسار onUpgrade في LocalDatabase._open) تنشئ مخطط المشتريات
// وتحافظ على البيانات القديمة — لا شبكة ولا قاعدة إنتاج.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/services/purchase_invoice_repository.dart';

void main() {
  late Directory tempDir;
  late String v22Path;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('albaraka_v22_upgrade_');
    v22Path = p.join(tempDir.path, 'v22_test.db');

    // ── 1) إنشاء قاعدة إصدار 22 بجدول قديم وسجل موجود ──
    // نستخدم المصنع مباشرة هنا فقط لبناء "ما قبل" الترقية؛
    // الترقية نفسها ستجري لاحقًا عبر مسار LocalDatabase الحقيقي.
    sqfliteFfiInit();
    final setupDb = await databaseFactoryFfi.openDatabase(
      v22Path,
      options: OpenDatabaseOptions(version: 1),
    );
    await setupDb.execute('''
      CREATE TABLE suppliers_local (
        id                  TEXT PRIMARY KEY,
        supplier_number     TEXT NOT NULL UNIQUE,
        name_ar             TEXT NOT NULL
      )
    ''');
    await setupDb.insert('suppliers_local', {
      'id': 'legacy-supplier-1',
      'supplier_number': 'SUP-LEGACY-001',
      'name_ar': 'مورد قديم',
    });
    await setupDb.execute('PRAGMA user_version = 22');
    await setupDb.close();
  });

  tearDown(() async {
    try {
      await LocalDatabase.instance.closeForTest();
    } finally {
      LocalDatabase.dbPathOverrideForTest = null;
    }
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {
        // تجاهل فشل تنظيف مجلد مؤقت
      }
    }
  });

  test(
    'الترقية الفعلية v22 -> v23 عبر onUpgrade: تحفظ البيانات القديمة '
    'وتنشئ مخطط المشتريات مرة واحدة دون مكرر',
    () async {
      // ── 2) إثبات أن الملف فعلاً على v22 قبل إشراك LocalDatabase ──
      final probe = await databaseFactoryFfi.openDatabase(v22Path);
      final before = await probe.rawQuery('PRAGMA user_version');
      expect(before.first.values.first, 22);
      await probe.close();

      // ── 3) الفتح عبر المسار الفعلي: LocalDatabase._open
      //        -> openDatabase(version: 23, onUpgrade: ...) ──
      LocalDatabase.dbPathOverrideForTest = v22Path;
      final db = await LocalDatabase.instance.database;

      // ── 4) الترقية وصلت إلى v23 ──
      final after = await db.rawQuery('PRAGMA user_version');
      expect(after.first.values.first, 23);

      // ── 5) السجل القديم باقٍ دون تغيير ──
      final suppliers = await db.query(
        'suppliers_local',
        where: 'id = ?',
        whereArgs: ['legacy-supplier-1'],
      );
      expect(suppliers, hasLength(1));
      expect(suppliers.single['supplier_number'], 'SUP-LEGACY-001');
      expect(suppliers.single['name_ar'], 'مورد قديم');

      // ── 6) جداول المشتريات موجودة ──
      Future<bool> tableExists(String name) async {
        final rows = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          [name],
        );
        return rows.isNotEmpty;
      }

      expect(await tableExists('purchases_local'), isTrue);
      expect(await tableExists('purchase_lines_local'), isTrue);

      // ── 7) economic_event_registry_local موجود مرة واحدة فقط ──
      final eventTables = await db.rawQuery(
        "SELECT name FROM sqlite_master "
        "WHERE type='table' AND name='economic_event_registry_local'",
      );
      expect(eventTables, hasLength(1));

      // ── 8) المخطط الناتج يقبل حفظ حدث شراء وفق التصميم المنفذ ──
      final result = await PurchaseInvoiceRepository(db).savePurchase(
        PurchaseDraft(
          occurredAt: '2026-10-26T10:00:00.000',
          paymentMethod: 'cash',
          supplierName: 'مورد قديم',
          lines: const [
            PurchaseLineInput(itemCode: 'P-1', quantity: 2, unitPrice: 10),
          ],
        ),
      );
      expect(result.total, closeTo(20, 0.001));

      final purchases = await db.query(
        'purchases_local',
        where: 'id = ?',
        whereArgs: [result.id],
      );
      expect(purchases, hasLength(1));
      expect(purchases.single['supplier_name'], 'مورد قديم');

      final events = await db.query(
        'economic_event_registry_local',
        where: 'client_transaction_id = ?',
        whereArgs: [result.clientTransactionId],
      );
      expect(events, hasLength(1));
      expect(events.single['event_type'], 'PURCHASE');
    },
  );
}
