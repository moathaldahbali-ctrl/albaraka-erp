import 'dart:math';

import 'migrations/sale_return_migration.dart';
import 'migrations/purchase_migration.dart';

import 'package:flutter/foundation.dart';

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

class LocalDatabase {
  @visibleForTesting
  static String? dbPathOverrideForTest;

  // v7.4 - Hardcoded IDs (single-branch, single-device v1)
  static const String kBranchId = '11111111-1111-1111-1111-111111111111';
  static const String kWarehouseId = '33333333-3333-3333-3333-333333333333';
  static const String kCashRegisterId = '88888888-8888-8888-8888-888888888888';
  static const String kPosDeviceId = '66666666-6666-6666-6666-666666666666';
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  Database? _db;
  String? _activeDbPath;

  static const _uuid = Uuid();

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    if (isDesktop) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final overridePath = dbPathOverrideForTest;
    late final String dbPath;

    if (overridePath != null) {
      dbPath = overridePath;
    } else if (isDesktop) {
      final dir = Directory(r'D:\albaraka\data');

      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      dbPath = p.join(dir.path, 'albaraka_local.db');
    } else {
      dbPath = p.join(await sqflite.getDatabasesPath(), 'albaraka_local.db');
    }

    _activeDbPath = dbPath;

    return openDatabase(
      dbPath,
      version: 23,
      onCreate: (db, version) async {
        await _createCurrenciesTable(db);
        await _createCategoriesTable(db);
        await _createProductsTable(db);
        await _createProductUnitsTable(db);
        await _createSalesTables(db);
        await _createDraftsTable(db);
        await _createCustomersTable(db);
        await _createUsersTables(db);
        await _createRegisterSessionsTable(db);
        await _createBootstrapStateTable(db);
        await _createPermissionsTables(db);
        await _createProductBarcodesTable(db);
        await _createSuppliersTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createProductsTable(db);
        }
        if (oldVersion < 3) {
          await _createSalesTables(db);
        }
        if (oldVersion < 4) {
          await _addColumnIfMissing(db, 'products_local', 'unit_id', 'TEXT');
          await _addColumnIfMissing(db, 'sales_local', 'branch_id', 'TEXT');
          await _addColumnIfMissing(db, 'sales_local', 'warehouse_id', 'TEXT');
          await _addColumnIfMissing(db, 'sales_local', 'customer_id', 'TEXT');
          await _addColumnIfMissing(
            db,
            'sales_local',
            'register_session_id',
            'TEXT',
          );
          await _addColumnIfMissing(db, 'sales_local', 'occurred_at', 'TEXT');
        }
        if (oldVersion < 5) {
          await db.execute('DELETE FROM sale_lines_local');
          await db.execute('DELETE FROM sales_local');
        }
        if (oldVersion < 6) {
          await _addColumnIfMissing(
            db,
            'products_local',
            'category_slug',
            'TEXT',
          );
          await _addColumnIfMissing(db, 'products_local', 'stock_qty', 'REAL');
        }
        if (oldVersion < 7) {
          await _createProductUnitsTable(db);
          await _addColumnIfMissing(
            db,
            'sale_lines_local',
            'product_unit_id',
            'TEXT',
          );
          await _addColumnIfMissing(
            db,
            'sale_lines_local',
            'unit_code',
            'TEXT',
          );
          await _addColumnIfMissing(
            db,
            'sale_lines_local',
            'conversion_factor',
            'REAL',
          );
          await _addColumnIfMissing(
            db,
            'sales_local',
            'payment_method',
            'TEXT NOT NULL DEFAULT \'cash\'',
          );
          await _addColumnIfMissing(db, 'sales_local', 'customer_name', 'TEXT');
        }
        if (oldVersion < 8) {
          await _createCategoriesTable(db);
        }
        if (oldVersion < 9) {
          await _createDraftsTable(db);
        }
        if (oldVersion < 10) {
          await _addColumnIfMissing(db, 'sales_local', 'paid_amount', 'REAL');
          await _addColumnIfMissing(db, 'sales_local', 'change_amount', 'REAL');
        }
        if (oldVersion < 11) {
          await _createCustomersTable(db);
        }
        if (oldVersion < 12) {
          await _createUsersTables(db);
        }
        if (oldVersion < 13) {
          await _addColumnIfMissing(db, 'sales_local', 'cashier_id', 'TEXT');
        }
        if (oldVersion < 14) {
          await _createRegisterSessionsTable(db);
          debugPrint('[DB] v13 -> v14: register_sessions_local created');
        }
        if (oldVersion < 15) {
          await _createBootstrapStateTable(db);
          debugPrint('[DB] v14 -> v15: bootstrap_state created');
        }
        if (oldVersion < 16) {
          await _createPermissionsTables(db);
          debugPrint('[DB] v15 -> v16: permissions/roles tables created');
        }
        if (oldVersion < 17) {
          await _createPermissionsTables(db);
          debugPrint('[DB] v16 -> v17: permissions tables recreated');
        }
        if (oldVersion < 18) {
          await db.execute('DROP TABLE IF EXISTS permissions_local');
          await db.execute('DROP TABLE IF EXISTS roles_local');
          await db.execute('DROP TABLE IF EXISTS role_permissions_local');
          await _createPermissionsTables(db);
          debugPrint('[DB] v17 -> v18: permissions tables recreated');
        }
        if (oldVersion < 19) {
          await _createProductBarcodesTable(db);
          debugPrint('[DB] v18 -> v19: product_barcodes_local created');
        }
        if (oldVersion < 20) {
          await _addColumnIfMissing(
            db,
            'categories_local',
            'parent_id',
            'TEXT',
          );
          await _addColumnIfMissing(
            db,
            'categories_local',
            'parent_slug',
            'TEXT',
          );
          debugPrint('[DB] v19 -> v20: categories_local.parent_id added');
        }
        if (oldVersion < 21) {
          // v8.3.10 — fix legacy UUID role_ids (v18 dropped roles_local
          // and recreated with name-based ids, orphaning user_roles_local)
          await db.execute('''
            UPDATE user_roles_local
            SET role_id = (
              CASE role_id
                WHEN '44444444-4444-4444-4444-444444444441' THEN 'General_Manager'
                WHEN '44444444-4444-4444-4444-444444444442' THEN 'Store_Manager'
                WHEN '44444444-4444-4444-4444-444444444443' THEN 'Accountant'
                WHEN '44444444-4444-4444-4444-444444444444' THEN 'Inventory_Clerk'
                WHEN '44444444-4444-4444-4444-444444444445' THEN 'Cashier'
                ELSE role_id
              END
            )
            WHERE role_id LIKE '44444444-4444-4444-4444-%'
          ''');
          await migrateSaleReturns(db);
          debugPrint(
            '[DB] v20 -> v21: user_roles_local UUIDs mapped to role codes',
          );
        }

        // هنا نضع الترقية الجديدة الخاصة بنا في مكانها الصحيح (بعد إغلاق كتلة 21)
        if (oldVersion < 22) {
          await _createSuppliersTable(db);
          debugPrint('[DB] v21 -> v22: suppliers_local created');
        }
        if (oldVersion < 23) {
          await migratePurchases(db);
          debugPrint('[DB] v22 -> v23: purchases_local created');
        }
      },
    );
  }

  /// v8.3.8.1: Hierarchical tree — parents with their children
  Future<List<Map<String, dynamic>>> getCategoriesTree() async {
    final db = await database;
    final roots = await db.rawQuery(
      'SELECT slug, name FROM categories_local WHERE parent_slug IS NULL ORDER BY name',
    );
    final result = <Map<String, dynamic>>[];
    for (final r in roots) {
      final children = await db.rawQuery(
        'SELECT slug, name FROM categories_local WHERE parent_slug = ? ORDER BY name',
        [r['slug']],
      );
      result.add(<String, dynamic>{
        'slug': r['slug'],
        'name': r['name'],
        'children': children,
      });
    }
    return result;
  }

  /// G1 — خريطة slug → name (للعرض بالعربية)
  Future<Map<String, String>> getCategoryNameMap() async {
    final db = await database;
    final rows = await db.query('categories_local', columns: ['slug', 'name']);
    final map = <String, String>{};
    for (final r in rows) {
      final slug = r['slug'] as String?;
      final name = r['name'] as String?;
      if (slug != null && name != null) map[slug] = name;
    }
    return map;
  }

  Future<void> _addColumnIfMissing(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    final exists = info.any((r) => r['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<void> _createRegisterSessionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS register_sessions_local (
        id                    TEXT PRIMARY KEY,
        client_transaction_id TEXT UNIQUE,
        cashier_id            TEXT NOT NULL,
        cash_register_id      TEXT NOT NULL,
        pos_device_id         TEXT NOT NULL,
        branch_id             TEXT NOT NULL,
        warehouse_id          TEXT NOT NULL,
        status                TEXT NOT NULL DEFAULT 'open',
        opened_at             TEXT NOT NULL,
        closed_at             TEXT,
        opening_cash          REAL NOT NULL DEFAULT 0,
        closing_cash          REAL,
        expected_cash         REAL,
        difference            REAL,
        notes                 TEXT,
        synced_at             TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_status ON register_sessions_local(status)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_cashier ON register_sessions_local(cashier_id, status)',
    );
  }

  Future<void> _createCurrenciesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS currencies_local (
        id TEXT PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL,
        exchange_rate REAL NOT NULL, synced_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createCategoriesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS categories_local (
        slug TEXT PRIMARY KEY, name TEXT NOT NULL, synced_at TEXT NOT NULL, parent_id TEXT, parent_slug TEXT
      )
    ''');
  }

  Future<void> _createProductBarcodesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS product_barcodes_local (
        id TEXT PRIMARY KEY,
        product_id TEXT NOT NULL,
        product_unit_id TEXT,
        barcode TEXT NOT NULL,
        synced_at TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bc_barcode ON product_barcodes_local(barcode)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bc_product ON product_barcodes_local(product_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bc_unit ON product_barcodes_local(product_unit_id)',
    );
  }

  Future<void> _createProductsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS products_local (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, sku TEXT,
        standard_cost REAL NOT NULL, sale_price REAL NOT NULL,
        unit_id TEXT, category_slug TEXT, stock_qty REAL,
        synced_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createProductUnitsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS product_units_local (
        id TEXT PRIMARY KEY, product_id TEXT NOT NULL,
        unit_code TEXT NOT NULL, conversion_factor REAL NOT NULL,
        is_default INTEGER NOT NULL DEFAULT 0, synced_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pu_product ON product_units_local(product_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pu_default ON product_units_local(product_id, is_default)',
    );
  }

  Future<void> _createSalesTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sales_local (
        id TEXT PRIMARY KEY, invoice_number TEXT NOT NULL UNIQUE,
        client_transaction_id TEXT NOT NULL, total REAL NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending', branch_id TEXT,
        warehouse_id TEXT, customer_id TEXT, register_session_id TEXT,
        occurred_at TEXT, created_at TEXT NOT NULL, synced_at TEXT,
        payment_method TEXT NOT NULL DEFAULT 'cash', customer_name TEXT,
        paid_amount REAL, change_amount REAL, cashier_id TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sale_lines_local (
        id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT NOT NULL,
        product_name TEXT NOT NULL, quantity REAL NOT NULL,
        unit_price REAL NOT NULL, subtotal REAL NOT NULL,
        product_unit_id TEXT, unit_code TEXT, conversion_factor REAL,
        FOREIGN KEY (sale_id) REFERENCES sales_local (id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sales_status ON sales_local(status)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_lines_sale_id ON sale_lines_local(sale_id)',
    );
  }

  Future<void> _createDraftsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS drafts_local (
        key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL
      )
    ''');
  }

  /// v9.4.6: bootstrap_state — حالة تشغيل AppInitializer
  Future<void> _createBootstrapStateTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bootstrap_state (
        key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL
      )
    ''');
    debugPrint('[DB] bootstrap_state table ready');
  }

  /// v9.4.6: permissions/roles — لـ SeedRunner
  Future<void> _createPermissionsTables(Database db) async {
    // v17: نحذف أولاً لضمان بنية صحيحة
    await db.execute('DROP TABLE IF EXISTS permissions_local');
    await db.execute('DROP TABLE IF EXISTS roles_local');
    await db.execute('DROP TABLE IF EXISTS role_permissions_local');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS permissions_local (
        id          TEXT PRIMARY KEY,
        code        TEXT NOT NULL,
        name_ar     TEXT,
        category    TEXT,
        sort_order  INTEGER DEFAULT 0,
        is_active   INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_permissions_category ON permissions_local(category)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS roles_local (
        id        TEXT PRIMARY KEY,
        code      TEXT NOT NULL,
        name_ar   TEXT,
        is_system INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS role_permissions_local (
        role_id       TEXT NOT NULL,
        permission_id TEXT NOT NULL,
        allowed       INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (role_id, permission_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_role_perms_role ON role_permissions_local(role_id)',
    );

    debugPrint('[DB] permissions/roles/role_permissions tables ready');
    await migrateSaleReturns(db);
    await migratePurchases(db);
  }

  Future<void> _createCustomersTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS customers_local (
        id TEXT PRIMARY KEY, code TEXT NOT NULL, name TEXT NOT NULL,
        account_number TEXT, phone TEXT, credit_limit REAL NOT NULL DEFAULT 0,
        notes TEXT, is_active INTEGER NOT NULL DEFAULT 1,
        synced_at TEXT NOT NULL
      )
    ''');
  }

  // ═══════════════════════════════════════════════════════════════════
  // v9.0.2 / P1 — الموردون محليًا
  // تبعيات مؤجلة: chart_of_accounts / branches_local / آلية الترقيم
  // وسياسة العملة الافتراضية — لا تُخترع هنا.
  // ═══════════════════════════════════════════════════════════════════
  Future<void> _createSuppliersTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS suppliers_local (
        id                  TEXT PRIMARY KEY,
        supplier_number     TEXT NOT NULL UNIQUE,
        identification_code TEXT,
        sequence_number     TEXT,
        name_ar             TEXT NOT NULL,
        name_en             TEXT,
        phone               TEXT,
        fax                 TEXT,
        po_box              TEXT,
        email               TEXT,
        address             TEXT,
        category            TEXT,
        activity_type       TEXT,
        branch_id           TEXT,
        region              TEXT,
        extra_field_1       TEXT,
        extra_field_2       TEXT,
        extra_field_3       TEXT,
        notes               TEXT,
        is_active           INTEGER NOT NULL DEFAULT 1,
        account_group_code  TEXT,
        account_number      TEXT,
        account_opened_at   TEXT,
        opening_balance     REAL NOT NULL DEFAULT 0,
        credit_limit        REAL NOT NULL DEFAULT 0,
        currency_code       TEXT,
        payment_method      TEXT,
        shipping_method     TEXT,
        synced_at           TEXT,
        created_at          TEXT NOT NULL,
        updated_at          TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_suppliers_idcode
        ON suppliers_local(identification_code)
        WHERE identification_code IS NOT NULL
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_suppliers_active ON suppliers_local(is_active)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_suppliers_synced ON suppliers_local(synced_at)',
    );
    debugPrint('[DB] suppliers_local table ready');
  }

  /// الحقول الوحيدة التي يُسمح بتعديلها عبر updateSupplierLocal.
  static const _supplierEditableFields = <String>{
    'supplier_number',
    'identification_code',
    'sequence_number',
    'name_ar',
    'name_en',
    'phone',
    'fax',
    'po_box',
    'email',
    'address',
    'category',
    'activity_type',
    'branch_id',
    'region',
    'extra_field_1',
    'extra_field_2',
    'extra_field_3',
    'notes',
    'is_active',
    'account_group_code',
    'account_number',
    'account_opened_at',
    'opening_balance',
    'credit_limit',
    'currency_code',
    'payment_method',
    'shipping_method',
  };

  static String? _normalizeNullableText(Object? v) {
    if (v == null) return null;
    if (v is! String) {
      throw ArgumentError('قيمة نصية غير صحيحة: ${v.runtimeType}($v)');
    }
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  static int _normalizeIsActive(Object? raw, {required bool forInsert}) {
    if (raw == null) {
      if (forInsert) return 1;
      throw ArgumentError('is_active لا يمكن أن يكون null في التعديل');
    }
    if (raw is bool) return raw ? 1 : 0;
    if (raw is int && (raw == 0 || raw == 1)) return raw;
    throw ArgumentError(
      'is_active يجب أن يكون true/false أو 1/0، تم استلام: '
      '${raw.runtimeType}($raw)',
    );
  }

  Future<String> insertSupplierLocal(Map<String, dynamic> supplier) async {
    final rawNumber = supplier['supplier_number'];
    if (rawNumber is! String || rawNumber.trim().isEmpty) {
      throw ArgumentError('supplier_number مطلوب ولا يمكن أن يكون فارغًا');
    }
    final rawNameAr = supplier['name_ar'];
    if (rawNameAr is! String || rawNameAr.trim().isEmpty) {
      throw ArgumentError('name_ar مطلوب ولا يمكن أن يكون فارغًا');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    final id = (supplier['id'] as String?) ?? _newId('sup');

    final row = <String, dynamic>{
      'id': id,
      'supplier_number': rawNumber.trim(),
      'identification_code': _normalizeNullableText(
        supplier['identification_code'],
      ),
      'sequence_number': _normalizeNullableText(supplier['sequence_number']),
      'name_ar': rawNameAr.trim(),
      'name_en': _normalizeNullableText(supplier['name_en']),
      'phone': _normalizeNullableText(supplier['phone']),
      'fax': _normalizeNullableText(supplier['fax']),
      'po_box': _normalizeNullableText(supplier['po_box']),
      'email': _normalizeNullableText(supplier['email']),
      'address': _normalizeNullableText(supplier['address']),
      'category': _normalizeNullableText(supplier['category']),
      'activity_type': _normalizeNullableText(supplier['activity_type']),
      'branch_id': _normalizeNullableText(supplier['branch_id']),
      'region': _normalizeNullableText(supplier['region']),
      'extra_field_1': _normalizeNullableText(supplier['extra_field_1']),
      'extra_field_2': _normalizeNullableText(supplier['extra_field_2']),
      'extra_field_3': _normalizeNullableText(supplier['extra_field_3']),
      'notes': _normalizeNullableText(supplier['notes']),
      'is_active': _normalizeIsActive(supplier['is_active'], forInsert: true),
      'account_group_code': _normalizeNullableText(
        supplier['account_group_code'],
      ),
      'account_number': _normalizeNullableText(supplier['account_number']),
      'account_opened_at': _normalizeNullableText(
        supplier['account_opened_at'],
      ),
      'opening_balance': (supplier['opening_balance'] as num?)?.toDouble() ?? 0,
      'credit_limit': (supplier['credit_limit'] as num?)?.toDouble() ?? 0,
      'currency_code': _normalizeNullableText(supplier['currency_code']),
      'payment_method': _normalizeNullableText(supplier['payment_method']),
      'shipping_method': _normalizeNullableText(supplier['shipping_method']),
      'synced_at': null,
      'created_at': now,
      'updated_at': now,
    };

    await db.insert('suppliers_local', row);
    return id;
  }

  Future<int> updateSupplierLocal(
    String id,
    Map<String, dynamic> updates,
  ) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();

    // تصفية: يُقبل فقط ما هو داخل القائمة المسموحة.
    final data = <String, dynamic>{};
    for (final entry in updates.entries) {
      if (_supplierEditableFields.contains(entry.key)) {
        data[entry.key] = entry.value;
      }
    }
    if (data.isEmpty) return 0;

    // الحقول النصية المطلوبة إن وُجدت.
    if (data.containsKey('supplier_number')) {
      final v = data['supplier_number'];
      if (v is! String || v.trim().isEmpty) {
        throw ArgumentError('supplier_number لا يمكن أن يكون فارغًا');
      }
      data['supplier_number'] = v.trim();
    }
    if (data.containsKey('name_ar')) {
      final v = data['name_ar'];
      if (v is! String || v.trim().isEmpty) {
        throw ArgumentError('name_ar لا يمكن أن يكون فارغًا');
      }
      data['name_ar'] = v.trim();
    }

    // تطبيع النصوص الاختيارية.
    for (final k in const <String>[
      'identification_code',
      'sequence_number',
      'name_en',
      'phone',
      'fax',
      'po_box',
      'email',
      'address',
      'category',
      'activity_type',
      'branch_id',
      'region',
      'extra_field_1',
      'extra_field_2',
      'extra_field_3',
      'notes',
      'account_group_code',
      'account_number',
      'account_opened_at',
      'currency_code',
      'payment_method',
      'shipping_method',
    ]) {
      if (data.containsKey(k)) {
        data[k] = _normalizeNullableText(data[k]);
      }
    }

    // is_active: قبول صريح لـ true/false/1/0 فقط.
    if (data.containsKey('is_active')) {
      data['is_active'] = _normalizeIsActive(
        data['is_active'],
        forInsert: false,
      );
    }

    // الأرقام: رفض غير الرقمي بدل تحويل صامت.
    if (data.containsKey('opening_balance')) {
      final v = data['opening_balance'];
      if (v is! num) {
        throw ArgumentError(
          'opening_balance يجب أن يكون رقمًا، تم استلام: '
          '${v.runtimeType}($v)',
        );
      }
      data['opening_balance'] = v.toDouble();
    }
    if (data.containsKey('credit_limit')) {
      final v = data['credit_limit'];
      if (v is! num) {
        throw ArgumentError(
          'credit_limit يجب أن يكون رقمًا، تم استلام: '
          '${v.runtimeType}($v)',
        );
      }
      data['credit_limit'] = v.toDouble();
    }

    data['updated_at'] = now;
    data['synced_at'] = null;

    return db.update('suppliers_local', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getAllSuppliers({
    bool includeInactive = true,
  }) async {
    final db = await database;
    return db.query(
      'suppliers_local',
      where: includeInactive ? null : 'is_active = 1',
      orderBy: 'supplier_number ASC',
    );
  }

  Future<Map<String, dynamic>?> getSupplierById(String id) async {
    final db = await database;
    final r = await db.query(
      'suppliers_local',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return r.isEmpty ? null : r.first;
  }

  Future<Map<String, dynamic>?> getSupplierBySupplierNumber(
    String number,
  ) async {
    final db = await database;
    final r = await db.query(
      'suppliers_local',
      where: 'supplier_number = ?',
      whereArgs: [number],
      limit: 1,
    );
    return r.isEmpty ? null : r.first;
  }

  Future<Map<String, dynamic>?> getSupplierByIdentificationCode(
    String code,
  ) async {
    final db = await database;
    final r = await db.query(
      'suppliers_local',
      where: 'identification_code = ?',
      whereArgs: [code],
      limit: 1,
    );
    return r.isEmpty ? null : r.first;
  }

  Future<List<Map<String, dynamic>>> searchSuppliers(
    String query, {
    bool onlyActive = true,
  }) async {
    final db = await database;
    final q = '%${query.trim()}%';
    final where = <String>[];
    final args = <dynamic>[];
    if (onlyActive) where.add('is_active = 1');
    where.add(
      '(supplier_number LIKE ? OR name_ar LIKE ? OR name_en LIKE ? OR '
      'identification_code LIKE ? OR phone LIKE ?)',
    );
    args.addAll([q, q, q, q, q]);
    return db.query(
      'suppliers_local',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'supplier_number ASC',
      limit: 50,
    );
  }

  Future<int> deactivateSupplier(String id) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.update(
      'suppliers_local',
      {'is_active': 0, 'updated_at': now, 'synced_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> reactivateSupplier(String id) async {
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.update(
      'suppliers_local',
      {'is_active': 1, 'updated_at': now, 'synced_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> upsertCustomers(
    List<Map<String, dynamic>> customers, {
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await database;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch();
    for (final c in customers) {
      batch.rawInsert(
        "INSERT INTO customers_local "
        "(id, code, name, account_number, phone, credit_limit, notes, is_active, synced_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(id) DO UPDATE SET "
        "  code = excluded.code, name = excluded.name, "
        "  account_number = excluded.account_number, phone = excluded.phone, "
        "  credit_limit = excluded.credit_limit, notes = excluded.notes, "
        "  is_active = excluded.is_active, synced_at = excluded.synced_at "
        "WHERE customers_local.synced_at IS NOT NULL AND customers_local.synced_at != ''",
        [
          c['id'],
          c['code'].toString(),
          c['name'],
          c['account_number'],
          c['phone'],
          (c['credit_limit'] as num?)?.toDouble() ?? 0,
          c['notes'],
          (c['is_active'] == true) ? 1 : 0,
          now,
        ],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, dynamic>>> getCustomers() async {
    final db = await database;
    return db.query(
      'customers_local',
      where: 'is_active = 1',
      orderBy: 'code ASC',
    );
  }

  Future<List<Map<String, dynamic>>> searchCustomers(String query) async {
    final db = await database;
    final q = '%${query.trim()}%';
    return db.query(
      'customers_local',
      where: 'is_active = 1 AND (name LIKE ? OR phone LIKE ? OR code LIKE ? OR account_number LIKE ?)',
      whereArgs: [q, q, q, q],
      orderBy: 'code ASC',
      limit: 50,
    );
  }

  Future<int> countPendingSales() async {
    final db = await database;
    final r = await db.rawQuery(
      "SELECT COUNT(*) as c FROM sales_local WHERE status = 'pending'",
    );
    return (r.first['c'] as int?) ?? 0;
  }

  Future<void> upsertCurrencies(
    List<Map<String, dynamic>> currencies, {
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await database;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch();
    for (final c in currencies) {
      batch.rawInsert(
        "INSERT INTO currencies_local "
        "(id, code, name, exchange_rate, synced_at) "
        "VALUES (?, ?, ?, ?, ?) "
        "ON CONFLICT(id) DO UPDATE SET "
        "  code = excluded.code, name = excluded.name, "
        "  exchange_rate = excluded.exchange_rate, "
        "  synced_at = excluded.synced_at "
        "WHERE currencies_local.synced_at IS NOT NULL AND currencies_local.synced_at != ''",
        [
          c['id'],
          c['code'],
          c['name'],
          (c['exchange_rate'] as num).toDouble(),
          now,
        ],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> upsertCategories(
    List<Map<String, dynamic>> categories, {
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await database;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch();
    for (final c in categories) {
      batch.insert('categories_local', {
        'slug': c['slug'],
        'name': c['name'],
        'synced_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<void> upsertProducts(
    List<Map<String, dynamic>> products, {
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await database;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch();
    for (final p in products) {
      batch.rawInsert(
        "INSERT INTO products_local "
        "(id, name, sku, standard_cost, sale_price, unit_id, category_slug, stock_qty, synced_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(id) DO UPDATE SET "
        "  name = excluded.name, sku = excluded.sku, "
        "  standard_cost = excluded.standard_cost, "
        "  sale_price = excluded.sale_price, "
        "  unit_id = excluded.unit_id, "
        "  category_slug = excluded.category_slug, "
        "  synced_at = excluded.synced_at "
        "WHERE products_local.synced_at IS NOT NULL AND products_local.synced_at != ''",
        [
          p['id'],
          p['name'],
          p['sku'],
          (p['standard_cost'] as num).toDouble(),
          (p['sale_price'] as num).toDouble(),
          p['unit_id'],
          p['category_slug'],
          p['stock_qty'] == null ? null : (p['stock_qty'] as num).toDouble(),
          now,
        ],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> upsertProductUnits(
    List<Map<String, dynamic>> units, {
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await database;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch();
    for (final u in units) {
      batch.rawInsert(
        "INSERT INTO product_units_local "
        "(id, product_id, unit_code, conversion_factor, is_default, synced_at) "
        "VALUES (?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(id) DO UPDATE SET "
        "  product_id = excluded.product_id, "
        "  unit_code = excluded.unit_code, "
        "  conversion_factor = excluded.conversion_factor, "
        "  is_default = excluded.is_default, "
        "  synced_at = excluded.synced_at "
        "WHERE product_units_local.synced_at IS NOT NULL AND product_units_local.synced_at != ''",
        [
          u['id'],
          u['product_id'],
          u['unit_code'],
          (u['conversion_factor'] as num).toDouble(),
          (u['is_default'] == true) ? 1 : 0,
          now,
        ],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, dynamic>>> getProductUnits(String productId) async {
    final db = await database;
    return db.query(
      'product_units_local',
      where: 'product_id = ?',
      whereArgs: [productId],
      orderBy: 'conversion_factor ASC',
    );
  }

  Future<Map<String, dynamic>?> getProductById(String id) async {
    final db = await database;
    final r = await db.query(
      'products_local',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return r.isEmpty ? null : r.first;
  }

  Future<List<Map<String, dynamic>>> getAllCurrencies() async {
    final db = await database;
    return db.query('currencies_local', orderBy: 'code ASC');
  }

  Future<List<Map<String, dynamic>>> getUsedCategories() async {
    final db = await database;
    return db.rawQuery('''
      SELECT p.category_slug AS slug, c.name AS name, COUNT(*) AS cnt
      FROM products_local p
      LEFT JOIN categories_local c ON c.slug = p.category_slug
      WHERE p.category_slug IS NOT NULL
      GROUP BY p.category_slug
      ORDER BY c.name ASC
    ''');
  }

  /// v8.3.7a-FIX — بحث سريع (استعلامان منفصلان + دمج في Dart)
  /// أسرع بكثير من JOIN + GROUP BY (0.2s بدل 3-5s لـ 1220 صف)
  List<String> _arabicVariants(String word, {int max = 12}) {
    final r = <String>{word};
    final sub = <String, List<String>>{
      'ا': ['ا', 'أ', 'إ'],
      'أ': ['ا', 'أ', 'إ'],
      'إ': ['ا', 'أ', 'إ'],
      'ي': ['ي', 'ى'],
      'ى': ['ي', 'ى'],
      'ه': ['ه', 'ة'],
      'ة': ['ه', 'ة'],
    };
    void exp(String s, int p) {
      if (r.length >= max || p >= s.length) return;
      final ch = s[p];
      final vs = sub[ch];
      if (vs != null) {
        for (final v in vs) {
          if (v != ch) {
            final n = s.substring(0, p) + v + s.substring(p + 1);
            if (r.add(n)) exp(n, p + 1);
          }
        }
      }
      exp(s, p + 1);
    }

    exp(word, 0);
    return r.take(max).toList();
  }

  Future<List<Map<String, dynamic>>> searchProductsFast(
    String query, {
    String? categorySlug,
    int limit = 500,
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (categorySlug != null && categorySlug.isNotEmpty) {
      whereParts.add('category_slug = ?');
      args.add(categorySlug);
    }
    if (trimmed.isNotEmpty) {
      final words = trimmed
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      for (final w in words) {
        final variants = _arabicVariants(w);
        final variantParts = <String>[];
        for (final v in variants) {
          variantParts.add('(name LIKE ? OR sku LIKE ?)');
          final q = '%' + v + '%';
          args.add(q);
          args.add(q);
        }
        whereParts.add('(' + variantParts.join(' OR ') + ')');
      }
    }
    final whereClause = whereParts.isEmpty ? null : whereParts.join(' AND ');

    // 1) استعلام الأصناف فقط (سريع جداً)
    final rawProducts = await db.query(
      'products_local',
      where: whereClause,
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'stock_qty ASC, name ASC',
      limit: limit,
    );

    if (rawProducts.isEmpty) return [];

    // v8.3.7a-FIX: تحويل QueryRow (read-only) إلى Map قابل للتعديل
    final products = rawProducts
        .map((r) => Map<String, dynamic>.from(r))
        .toList();

    // 2) استعلام الوحدات لهذه الأصناف فقط
    final ids = products.map((p) => p['id'] as String).toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    final units = await db.rawQuery(
      'SELECT product_id, unit_code, is_default, conversion_factor '
      'FROM product_units_local WHERE product_id IN ($placeholders)',
      ids,
    );

    // 3) بناء Map: product_id → {count, default_unit}
    final unitsMap = <String, Map<String, dynamic>>{};
    for (final u in units) {
      final pid = u['product_id'] as String;
      unitsMap.putIfAbsent(pid, () => {'count': 0, 'default': null});
      unitsMap[pid]!['count'] = (unitsMap[pid]!['count'] as int) + 1;
      if ((u['is_default'] as int? ?? 0) == 1) {
        unitsMap[pid]!['default'] = u['unit_code'];
      }
    }

    // 4) إثراء كل صنف بـ units_count + default_unit
    for (final p in products) {
      final pid = p['id'] as String;
      final info = unitsMap[pid];
      p['units_count'] = info?['count'] ?? 0;
      p['default_unit'] = info?['default'];
    }

    return products;
  }

  /// v8.3.7a-FIX — بحث موسّع للأصناف مع JOIN للوحدات (بدل N+1 subqueries)
  /// يعيد: كل حقول products_local + units_count + default_unit
  Future<List<Map<String, dynamic>>> searchProductsWithUnits(
    String query, {
    String? categorySlug,
    int limit = 500,
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (categorySlug != null && categorySlug.isNotEmpty) {
      whereParts.add('p.category_slug = ?');
      args.add(categorySlug);
    }
    if (trimmed.isNotEmpty) {
      final words = trimmed
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      for (final w in words) {
        whereParts.add('(p.name LIKE ? OR p.sku LIKE ?)');
        final q = '%' + w + '%';
        args.add(q);
        args.add(q);
      }
    }
    final whereClause = whereParts.isEmpty
        ? ''
        : 'WHERE ${whereParts.join(' AND ')}';
    args.add(limit);

    return db.rawQuery('''
      SELECT
        p.id, p.sku, p.name, p.category_slug, p.unit_id,
        p.stock_qty, p.standard_cost, p.sale_price,
        COUNT(pu.id) AS units_count,
        MAX(CASE WHEN pu.is_default = 1 THEN pu.unit_code END) AS default_unit
      FROM products_local p
      LEFT JOIN product_units_local pu ON pu.product_id = p.id
      $whereClause
      GROUP BY p.id
      ORDER BY p.stock_qty ASC, p.name ASC
      LIMIT ?
    ''', args);
  }

  Future<List<Map<String, dynamic>>> searchProducts(
    String query, {
    String? categorySlug,
    bool hideZeroStock = false, // v8.3.9 - Cashier filter
  }) async {
    final db = await database;
    final trimmed = query.trim();
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (categorySlug != null && categorySlug.isNotEmpty) {
      whereParts.add('category_slug = ?');
      args.add(categorySlug);
    }
    // v8.3.9 - hide zero/sold-out items from cashier.
    // NULL = no stock_balance row -> treated as unlimited -> keep visible.
    if (hideZeroStock) {
      whereParts.add('(stock_qty IS NULL OR stock_qty > 0)');
    }
    if (trimmed.isNotEmpty) {
      final words = trimmed
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      for (final w in words) {
        whereParts.add('(name LIKE ? OR sku LIKE ?)');
        final q = '%' + w + '%';
        args.add(q);
        args.add(q);
      }
    }
    final baseWhere = whereParts.isEmpty ? null : whereParts.join(' AND ');
    final baseArgs = args.isEmpty ? null : args;

    if (trimmed.isNotEmpty) {
      final exactWhere = <String>[];
      final exactArgs = <dynamic>[];
      if (categorySlug != null && categorySlug.isNotEmpty) {
        exactWhere.add('category_slug = ?');
        exactArgs.add(categorySlug);
      }
      // v8.3.9 - same filter applies to exact SKU lookup
      // (prevents showing sold-out items when cashier scans a barcode)
      if (hideZeroStock) {
        exactWhere.add('(stock_qty IS NULL OR stock_qty > 0)');
      }
      exactWhere.add('sku = ?');
      exactArgs.add(trimmed);

      final exact = await db.query(
        'products_local',
        where: exactWhere.join(' AND '),
        whereArgs: exactArgs,
        limit: 1,
      );
      if (exact.isNotEmpty) {
        final rest = await db.query(
          'products_local',
          where: baseWhere == null ? 'sku != ?' : '($baseWhere) AND sku != ?',
          whereArgs: baseArgs == null ? [trimmed] : [...baseArgs, trimmed],
          orderBy: 'name ASC',
          limit: 49,
        );
        return [...exact, ...rest];
      }
    }
    String orderBy = 'name ASC';
    if (trimmed.isNotEmpty) {
      final firstWord = trimmed.split(RegExp(r'\s+')).first;
      final safeFirst = firstWord.replaceAll("'", "''");
      orderBy = "CASE WHEN name LIKE '$safeFirst%' THEN 0 ELSE 1 END, name ASC";
    }
    return db.query(
      'products_local',
      where: baseWhere,
      whereArgs: baseArgs,
      orderBy: orderBy,
      limit: 50,
    );
  }

  // ============ Drafts ============
  Future<void> saveDraft(String key, Map<String, dynamic> value) async {
    final db = await database;
    await db.insert('drafts_local', {
      'key': key,
      'value': jsonEncode(value),
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, dynamic>?> loadDraft(String key) async {
    final db = await database;
    final r = await db.query(
      'drafts_local',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (r.isEmpty) return null;
    try {
      final raw = r.first['value'] as String;
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearDraft(String key) async {
    final db = await database;
    await db.delete('drafts_local', where: 'key = ?', whereArgs: [key]);
  }

  Future<String> _generateInvoiceNumber() async {
    final db = await database;
    final now = DateTime.now();
    final ymd =
        now.year.toString().padLeft(4, '0') +
        now.month.toString().padLeft(2, '0') +
        now.day.toString().padLeft(2, '0');
    final prefix = 'LOCAL-' + ymd + '-';
    final r = await db.rawQuery(
      'SELECT COUNT(*) as c FROM sales_local WHERE invoice_number LIKE ?',
      [prefix + '%'],
    );
    final count = (r.first['c'] as int?) ?? 0;
    return prefix + (count + 1).toString().padLeft(4, '0');
  }

  Future<void> _createUsersTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS users_local (
        id              TEXT PRIMARY KEY,
        username        TEXT UNIQUE NOT NULL,
        display_name    TEXT,
        email           TEXT,
        branch_id       TEXT,
        pin_hash        TEXT,
        pin_salt        TEXT,
        is_active       INTEGER DEFAULT 1,
        failed_attempts INTEGER DEFAULT 0,
        locked_until    TEXT,
        synced_at       TEXT,
        created_at      TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS roles_local (
        id          TEXT PRIMARY KEY,
        name        TEXT NOT NULL,
        description TEXT,
        synced_at   TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_roles_local (
        user_id TEXT NOT NULL,
        role_id TEXT NOT NULL,
        PRIMARY KEY (user_id, role_id)
      )
    ''');
  }
  // ==================== Users / Roles (v7) ====================

  Future<void> upsertUsers(List<Map<String, dynamic>> users) async {
    if (users.isEmpty) return;
    final db = await database;
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      for (final u in users) {
        await txn.rawInsert(
          'INSERT INTO users_local '
          '(id, username, display_name, email, branch_id, pin_hash, pin_salt, is_active, synced_at, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT(id) DO UPDATE SET '
          'username = excluded.username, '
          'display_name = excluded.display_name, '
          'email = excluded.email, '
          'branch_id = excluded.branch_id, '
          'pin_hash = excluded.pin_hash, '
          'pin_salt = excluded.pin_salt, '
          'is_active = excluded.is_active, '
          'synced_at = excluded.synced_at',
          [
            u['id'],
            u['username'],
            u['display_name'],
            u['email'],
            u['branch_id'],
            u['pin_hash'],
            u['pin_salt'],
            (u['is_active'] == false) ? 0 : 1,
            now,
            u['created_at'] ?? now,
          ],
        );
      }
    });
  }

  Future<void> upsertRoles(List<Map<String, dynamic>> roles) async {
    if (roles.isEmpty) return;
    final db = await database;
    final now = DateTime.now().toIso8601String();
    final batch = db.batch();
    for (final r in roles) {
      batch.insert('roles_local', {
        'id': r['id'],
        'name': r['name'],
        'description': r['description'],
        'synced_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<void> upsertUserRoles(List<Map<String, dynamic>> userRoles) async {
    if (userRoles.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final ur in userRoles) {
      batch.insert('user_roles_local', {
        'user_id': ur['user_id'],
        'role_id': ur['role_id'],
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<Map<String, dynamic>?> getUserByUsername(String username) async {
    final db = await database;
    final rows = await db.query(
      'users_local',
      where: 'username = ? AND is_active = 1',
      whereArgs: [username],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<String?> getUserRoleName(String userId) async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT r.name FROM user_roles_local ur '
      'INNER JOIN roles_local r ON r.id = ur.role_id '
      'WHERE ur.user_id = ? LIMIT 1',
      [userId],
    );
    return rows.isEmpty ? null : rows.first['name'] as String?;
  }

  Future<void> recordFailedAttempt(
    String userId,
    int newCount,
    String? lockedUntil,
  ) async {
    final db = await database;
    await db.update(
      'users_local',
      {'failed_attempts': newCount, 'locked_until': lockedUntil},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<void> resetFailedAttempts(String userId) async {
    final db = await database;
    await db.update(
      'users_local',
      {'failed_attempts': 0, 'locked_until': null},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  /// Returns an ID that the caller can retain across retries of one invoice.
  String createClientTransactionId() => _newId('tx');

  String _newId(String prefix) => _uuid.v4();

  Future<String?> _getCurrentUserId() async {
    final db = await database;
    final rows = await db.query(
      'drafts_local',
      where: 'key = ?',
      whereArgs: ['current_user_id'],
      limit: 1,
    );
    return rows.isNotEmpty ? rows.first['value'] as String? : null;
  }

  Future<String?> getCurrentUserId() async {
    return _getCurrentUserId();
  }

  Future<String?> getCurrentUserName() async {
    final userId = await _getCurrentUserId();
    if (userId == null) return null;
    final db = await database;
    final rows = await db.query(
      'users_local',
      columns: ['display_name', 'username'],
      where: 'id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final name = r['display_name'] ?? r['username'];
    return name?.toString();
  }

  Future<Map<String, dynamic>> saveInvoice({
    required List<Map<String, dynamic>> items,
    required double total,
    String paymentMethod = 'cash',
    String? customerName,
    String? customerId,
    double? paidAmount,
    double? changeAmount,
    String? clientTransactionId,
    String? cashierId,
  }) async {
    if (items.isEmpty) throw Exception('الفاتورة فارغة');
    final db = await database;
    final clientTxId = clientTransactionId ?? createClientTransactionId();

    // Idempotency fast path: a retry with the same logical transaction ID
    // returns the already committed invoice before requiring an open session.
    final prior = await db.query(
      'sales_local',
      columns: ['id', 'invoice_number', 'total'],
      where: 'client_transaction_id = ?',
      whereArgs: [clientTxId],
      limit: 1,
    );
    if (prior.isNotEmpty) {
      final row = prior.first;
      return {
        'id': row['id'],
        'invoice_number': row['invoice_number'],
        'total': row['total'],
      };
    }

    final now = DateTime.now();
    final invoiceNumber = await _generateInvoiceNumber();
    final saleId = _newId('sale');
    final effectiveCashierId = cashierId ?? await _getCurrentUserId();
    final activeSession = await getActiveSession();
    if (activeSession == null) {
      throw Exception(
        '\u0644\u0627 \u062a\u0648\u062c\u062f \u0648\u0631\u062f\u064a\u0629 \u0645\u0641\u062a\u0648\u062d\u0629',
      );
    }
    final activeSessionId = activeSession['id'] as String;

    Map<String, dynamic>? existingInsideTransaction;
    await db.transaction((txn) async {
      // Recheck at the write boundary to avoid duplicating an already committed ID.
      final duplicate = await txn.query(
        'sales_local',
        columns: ['id', 'invoice_number', 'total'],
        where: 'client_transaction_id = ?',
        whereArgs: [clientTxId],
        limit: 1,
      );
      if (duplicate.isNotEmpty) {
        final row = duplicate.first;
        existingInsideTransaction = {
          'id': row['id'],
          'invoice_number': row['invoice_number'],
          'total': row['total'],
        };
        return;
      }

      await txn.insert('sales_local', {
        'id': saleId,
        'invoice_number': invoiceNumber,
        'client_transaction_id': clientTxId,
        'total': total,
        'status': 'pending',
        'branch_id': '11111111-1111-1111-1111-111111111111',
        'warehouse_id': '33333333-3333-3333-3333-333333333333',
        'customer_id': customerId ?? '77777777-7777-7777-7777-777777777777',
        'register_session_id': activeSessionId,
        'occurred_at': now.toUtc().toIso8601String(),
        'created_at': now.toIso8601String(),
        'synced_at': null,
        'payment_method': paymentMethod,
        'customer_name': customerName,
        'paid_amount': paidAmount,
        'change_amount': changeAmount,
        'cashier_id': effectiveCashierId,
      });
      for (final it in items) {
        await txn.insert('sale_lines_local', {
          'id': _newId('line'),
          'sale_id': saleId,
          'product_id': it['product_id'],
          'product_name': it['product_name'],
          'quantity': it['quantity'],
          'unit_price': it['unit_price'],
          'subtotal': it['subtotal'],
          'product_unit_id': it['product_unit_id'],
          'unit_code': it['unit_code'],
          'conversion_factor': it['conversion_factor'],
        });
      }
    });

    if (existingInsideTransaction != null) {
      return existingInsideTransaction!;
    }
    return {'id': saleId, 'invoice_number': invoiceNumber, 'total': total};
  }

  // ═══════════════════════════════════════════════════════════
  // v7.4 — Register Sessions
  // ═══════════════════════════════════════════════════════════

  Future<String> openSession({
    required String cashierId,
    required double openingCash,
    required String cashRegisterId,
    required String posDeviceId,
    required String branchId,
    required String warehouseId,
    String? notes,
  }) async {
    final db = await database;
    final existing = await db.query(
      'register_sessions_local',
      where: 'cashier_id = ? AND status = ?',
      whereArgs: [cashierId, 'open'],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final existingId = existing.first['id'] as String;
      debugPrint('[Sessions] reusing existing: ' + existingId);
      return existingId;
    }
    final id = _generateUuidV4();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('register_sessions_local', {
      'id': id,
      'client_transaction_id': id,
      'cashier_id': cashierId,
      'cash_register_id': cashRegisterId,
      'pos_device_id': posDeviceId,
      'branch_id': branchId,
      'warehouse_id': warehouseId,
      'status': 'open',
      'opened_at': now,
      'opening_cash': openingCash,
      'notes': ?notes,
    });
    debugPrint('[Sessions] opened ' + id);
    return id;
  }

  Future<Map<String, dynamic>?> getActiveSession() async {
    final db = await database;
    final rows = await db.query(
      'register_sessions_local',
      where: 'status = ?',
      whereArgs: ['open'],
      orderBy: 'opened_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, dynamic>>> getSessionInvoices(
    String sessionId,
  ) async {
    final db = await database;
    return db.query(
      'sales_local',
      columns: [
        'invoice_number',
        'occurred_at',
        'payment_method',
        'total',
        'customer_name',
      ],
      where: 'register_session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'occurred_at ASC',
    );
  }

  Future<Map<String, dynamic>> getSessionSummary(String sessionId) async {
    final db = await database;
    final session = (await db.query(
      'register_sessions_local',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    )).first;
    final totals = await db.rawQuery(
      '''
      SELECT
        COUNT(*) AS invoice_count,
        COALESCE(SUM(total), 0) AS total_sales,
        COALESCE(SUM(CASE WHEN payment_method = 'cash' THEN total ELSE 0 END), 0) AS cash_sales,
        COALESCE(SUM(CASE WHEN payment_method = 'credit' THEN total ELSE 0 END), 0) AS credit_sales
      FROM sales_local
      WHERE register_session_id = ?
    ''',
      [sessionId],
    );
    final t = totals.first;
    final openingCash = (session['opening_cash'] as num?)?.toDouble() ?? 0;
    final cashSales = (t['cash_sales'] as num?)?.toDouble() ?? 0;
    return {
      'session': session,
      'invoice_count': (t['invoice_count'] as num?)?.toInt() ?? 0,
      'total_sales': (t['total_sales'] as num?)?.toDouble() ?? 0,
      'cash_sales': cashSales,
      'credit_sales': (t['credit_sales'] as num?)?.toDouble() ?? 0,
      'opening_cash': openingCash,
      'expected_cash': openingCash + cashSales,
    };
  }

  Future<void> closeSession({
    required String sessionId,
    required double closingCash,
    String? notes,
  }) async {
    final db = await database;
    final summary = await getSessionSummary(sessionId);
    final expected = summary['expected_cash'] as double;
    final diff = closingCash - expected;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'register_sessions_local',
      {
        'status': 'closed',
        'closed_at': now,
        'closing_cash': closingCash,
        'expected_cash': expected,
        'difference': diff,
        'notes': ?notes,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    debugPrint('[Sessions] closed ' + sessionId);
  }

  String _generateUuidV4() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String h(int b) => b.toRadixString(16).padLeft(2, '0');
    final s = bytes.map(h).join();
    return s.substring(0, 8) +
        '-' +
        s.substring(8, 12) +
        '-' +
        s.substring(12, 16) +
        '-' +
        s.substring(16, 20) +
        '-' +
        s.substring(20);
  }

  @visibleForTesting
  Future<void> closeForTest() async {
    final db = _db;

    if (db == null) {
      _activeDbPath = null;
      return;
    }

    final overridePath = dbPathOverrideForTest;

    if (overridePath == null || _activeDbPath != overridePath) {
      throw StateError(
        'Refusing to close a database not opened with the test override.',
      );
    }

    await db.close();

    _db = null;
    _activeDbPath = null;
  }
}
