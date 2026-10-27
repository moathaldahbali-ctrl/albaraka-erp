import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:albaraka_pos/db/local_db.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  late String dbPath;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('albaraka_suppliers_test_');
    dbPath = '${tmp.path}/test.db';
    LocalDatabase.dbPathOverrideForTest = dbPath;
  });

  // الترتيب: إغلاق أولًا، ثم إعادة override إلى null، ثم حذف المجلد.
  tearDown(() async {
    await LocalDatabase.instance.closeForTest();
    LocalDatabase.dbPathOverrideForTest = null;
    await tmp.delete(recursive: true);
  });

  Future<void> seedV21WithCustomer() async {
    final raw = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 21,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE customers_local (
              id TEXT PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL,
              account_number TEXT, phone TEXT,
              credit_limit REAL NOT NULL DEFAULT 0,
              notes TEXT, is_active INTEGER NOT NULL DEFAULT 1,
              synced_at TEXT NOT NULL
            )
          ''');
          await db.insert('customers_local', {
            'id': 'c1',
            'code': 'C001',
            'name': 'عميل اختبار',
            'synced_at': '2026-10-20T00:00:00Z',
          });
        },
      ),
    );
    await raw.close();
  }

  test(
    '1) إنشاء suppliers_local في قاعدة جديدة (v22) + الجداول القديمة سليمة',
    () async {
      final db = await LocalDatabase.instance.database;
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final names = tables.map((r) => r['name'] as String).toSet();

      expect(names, contains('suppliers_local'));
      expect(
        names,
        containsAll(<String>[
          'customers_local',
          'sales_local',
          'sale_lines_local',
          'sale_returns_local',
          'sale_return_lines_local',
          'permissions_local',
          'role_permissions_local',
          'products_local',
        ]),
      );
    },
  );

  test(
    '2) ترقية 21 → 22: suppliers_local تُنشأ وبيانات customers تبقى',
    () async {
      await seedV21WithCustomer();
      final db = await LocalDatabase.instance.database;

      final sup = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='suppliers_local'",
      );
      expect(sup, hasLength(1));

      final customers = await db.query(
        'customers_local',
        where: 'id = ?',
        whereArgs: ['c1'],
      );
      expect(customers, hasLength(1));
      expect(customers.first['name'], 'عميل اختبار');
      expect(customers.first['synced_at'], '2026-10-20T00:00:00Z');
    },
  );

  test('3) إنشاء/قراءة/تعديل/بحث + تحديث updated_at بمقارنة ثابتة', () async {
    final id = await LocalDatabase.instance.insertSupplierLocal({
      'supplier_number': 'SUP-001',
      'identification_code': 'ID-100',
      'name_ar': 'مورد الاختبار',
      'name_en': 'Test Supplier',
      'phone': '777000000',
      'account_number': '2210001',
      'credit_limit': 5000.0,
    });

    final byId = await LocalDatabase.instance.getSupplierById(id);
    expect(byId, isNotNull);
    expect(byId!['supplier_number'], 'SUP-001');
    expect(byId['identification_code'], 'ID-100');
    expect(byId['credit_limit'], 5000.0);
    expect(byId['synced_at'], isNull);
    expect(byId['is_active'], 1);

    // زرع updated_at ثابتًا لتجنب الاعتماد على دقة الساعة.
    final db = await LocalDatabase.instance.database;
    const pastStamp = '2020-01-01T00:00:00.000Z';
    await db.update(
      'suppliers_local',
      {'updated_at': pastStamp},
      where: 'id = ?',
      whereArgs: [id],
    );
    final before = await LocalDatabase.instance.getSupplierById(id);
    expect(before!['updated_at'], pastStamp);

    await LocalDatabase.instance.updateSupplierLocal(id, {
      'name_ar': 'مورد محدث',
      'credit_limit': 8000.0,
    });

    final after = await LocalDatabase.instance.getSupplierById(id);
    expect(after!['name_ar'], 'مورد محدث');
    expect(after['credit_limit'], 8000.0);
    expect(after['updated_at'], isNot(pastStamp));
    expect(after['synced_at'], isNull);

    expect(
      (await LocalDatabase.instance.getSupplierBySupplierNumber(
        'SUP-001',
      ))?['id'],
      id,
    );
    expect(
      (await LocalDatabase.instance.getSupplierByIdentificationCode(
        'ID-100',
      ))?['id'],
      id,
    );
    expect(
      (await LocalDatabase.instance.searchSuppliers('محدث'))
          .any((r) => r['id'] == id),
      isTrue,
    );
  });

  test(
    '4) قيود UNIQUE + تحقق is_active والأرقام في الإنشاء والتعديل',
    () async {
      // (أ) حقول إلزامية.
      await expectLater(
        LocalDatabase.instance.insertSupplierLocal({
          'supplier_number': '',
          'name_ar': 'اسم',
        }),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        LocalDatabase.instance.insertSupplierLocal({
          'supplier_number': 'SUP-X',
          'name_ar': '   ',
        }),
        throwsA(isA<ArgumentError>()),
      );

      // (ب) is_active في الإنشاء — القيم المسموحة.
      await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-ACT-T',
        'name_ar': 'a',
        'is_active': true,
      });
      await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-ACT-F',
        'name_ar': 'b',
        'is_active': false,
      });
      final idOne = await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-ACT-ONE',
        'name_ar': 'c',
        'is_active': 1,
      });
      final idZero = await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-ACT-ZERO',
        'name_ar': 'd',
        'is_active': 0,
      });
      expect(
        (await LocalDatabase.instance.getSupplierById(idOne))!['is_active'],
        1,
      );
      expect(
        (await LocalDatabase.instance.getSupplierById(idZero))!['is_active'],
        0,
      );

      // (ج) is_active في الإنشاء — القيم المرفوضة.
      for (final bad in <Object>[2, -1, 'yes', 1.0]) {
        await expectLater(
          LocalDatabase.instance.insertSupplierLocal({
            'supplier_number': 'SUP-BAD-$bad',
            'name_ar': 'bad',
            'is_active': bad,
          }),
          throwsA(isA<ArgumentError>()),
        );
      }

      // (د) UNIQUE على supplier_number.
      final idA = await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-DUP-A',
        'name_ar': 'A',
        'identification_code': 'ID-A',
      });

      final uniqueMatcher = predicate(
        (e) =>
            e is DatabaseException &&
            e.toString().toUpperCase().contains('UNIQUE'),
        'DatabaseException with UNIQUE constraint',
      );

      await expectLater(
        LocalDatabase.instance.insertSupplierLocal({
          'supplier_number': 'SUP-DUP-A',
          'name_ar': 'B',
          'identification_code': 'ID-B',
        }),
        throwsA(uniqueMatcher),
      );

      // (هـ) UNIQUE على identification_code عند إدخاله.
      await expectLater(
        LocalDatabase.instance.insertSupplierLocal({
          'supplier_number': 'SUP-DUP-B',
          'name_ar': 'C',
          'identification_code': 'ID-A',
        }),
        throwsA(uniqueMatcher),
      );

      // (و) identification_code = NULL متعدد مسموح.
      await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-C',
        'name_ar': 'x',
      });
      await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-D',
        'name_ar': 'y',
        'identification_code': null,
      });
      await LocalDatabase.instance.insertSupplierLocal({
        'supplier_number': 'SUP-E',
        'name_ar': 'z',
        'identification_code': '   ',
      });

      final all = await LocalDatabase.instance.getAllSuppliers();
      final nullCodeRows = all
          .where((r) => r['identification_code'] == null)
          .map((r) => r['supplier_number'])
          .toSet();
      expect(nullCodeRows, containsAll(<String>['SUP-C', 'SUP-D', 'SUP-E']));

      // (ز) is_active في التعديل.
      await expectLater(
        LocalDatabase.instance.updateSupplierLocal(idA, {'is_active': 2}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        LocalDatabase.instance.updateSupplierLocal(idA, {'is_active': 'yes'}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        LocalDatabase.instance.updateSupplierLocal(idA, {'is_active': null}),
        throwsA(isA<ArgumentError>()),
      );
      await LocalDatabase.instance.updateSupplierLocal(idA, {
        'is_active': false,
      });
      expect(
        (await LocalDatabase.instance.getSupplierById(idA))!['is_active'],
        0,
      );

      // (ح) الأرقام في التعديل — القيم المرفوضة.
      await expectLater(
        LocalDatabase.instance.updateSupplierLocal(idA, {
          'opening_balance': 'abc',
        }),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        LocalDatabase.instance.updateSupplierLocal(idA, {
          'credit_limit': 'xyz',
        }),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        LocalDatabase.instance.updateSupplierLocal(idA, {'credit_limit': null}),
        throwsA(isA<ArgumentError>()),
      );

      // (ط) الأرقام في التعديل — القيم المقبولة.
      await LocalDatabase.instance.updateSupplierLocal(idA, {
        'opening_balance': 123.45,
        'credit_limit': 500,
      });
      final afterNums = await LocalDatabase.instance.getSupplierById(idA);
      expect(afterNums!['opening_balance'], 123.45);
      expect(afterNums['credit_limit'], 500.0);

      // (ي) id/created_at/synced_at تُصفّى من المدخلات.
      final beforeFilter = await LocalDatabase.instance.getSupplierById(idA);
      await LocalDatabase.instance.updateSupplierLocal(idA, {
        'id': 'SHOULD-NOT-CHANGE',
        'created_at': '1999-01-01T00:00:00Z',
        'synced_at': '2026-10-25T00:00:00Z',
        'name_ar': 'اسم بعد محاولة حقن',
      });
      final afterFilter = await LocalDatabase.instance.getSupplierById(idA);
      expect(afterFilter!['id'], idA);
      expect(afterFilter['created_at'], beforeFilter!['created_at']);
      expect(afterFilter['synced_at'], isNull);
    },
  );

  test('5) إيقاف التعامل لا يمحو بيانات المورد', () async {
    final id = await LocalDatabase.instance.insertSupplierLocal({
      'supplier_number': 'SUP-OLD',
      'name_ar': 'مورد قديم',
      'phone': '711111111',
    });

    await LocalDatabase.instance.deactivateSupplier(id);

    final after = await LocalDatabase.instance.getSupplierById(id);
    expect(after, isNotNull);
    expect(after!['is_active'], 0);
    expect(after['name_ar'], 'مورد قديم');
    expect(after['phone'], '711111111');

    expect(
      (await LocalDatabase.instance.searchSuppliers('قديم'))
          .any((r) => r['id'] == id),
      isFalse,
    );
    expect(
      (await LocalDatabase.instance.searchSuppliers(
        'قديم',
        onlyActive: false,
      )).any((r) => r['id'] == id),
      isTrue,
    );

    await LocalDatabase.instance.reactivateSupplier(id);
    expect((await LocalDatabase.instance.getSupplierById(id))!['is_active'], 1);
  });

  test('6) لا أثر جانبي على sales_local أو permissions_local', () async {
    final db = await LocalDatabase.instance.database;

    await db.insert('sales_local', {
      'id': 'sale-x',
      'invoice_number': 'LOCAL-TEST-0001',
      'client_transaction_id': 'tx-x',
      'total': 100.0,
      'created_at': '2026-10-25T00:00:00Z',
    });

    await db.insert('permissions_local', {
      'id': 'p-x',
      'code': 'ops.purchase_invoice.create',
    });

    await LocalDatabase.instance.insertSupplierLocal({
      'supplier_number': 'SUP-SIDE',
      'name_ar': 'مورد أثر جانبي',
    });
    await LocalDatabase.instance.updateSupplierLocal('non-existent', {
      'name_ar': 'x',
    });

    expect(
      await db.query('sales_local', where: 'id = ?', whereArgs: ['sale-x']),
      hasLength(1),
    );
    expect(
      await db.query('permissions_local', where: 'id = ?', whereArgs: ['p-x']),
      hasLength(1),
    );
  });
}
