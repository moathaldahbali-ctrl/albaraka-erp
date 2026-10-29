import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/services/sales_invoice_repository.dart';

void main() {
  const stockWarehouseId = '33333333-3333-3333-3333-333333333333';
  late Directory tempDir;
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('albaraka_sales_s2_');
    LocalDatabase.dbPathOverrideForTest = p.join(tempDir.path, 'sales_s2.db');
    db = await LocalDatabase.instance.database;
    await db.insert('products_local', {
      'id': 'product-s2-test',
      'name': 'S2 test product',
      'sku': 'S2-TEST',
      'standard_cost': 2.0,
      'sale_price': 5.0,
      'unit_id': 'EA',
      'category_slug': 'test',
      'stock_qty': 20.0,
      'synced_at': 'test-fixture',
    });

    await db.insert('customers_local', {
      'id': 'customer-s2-test',
      'code': 'C-S2',
      'name': 'S2 Test Customer',
      'account_number': 'ACC-S2',
      'phone': '555-S2',
      'credit_limit': 0.0,
      'notes': null,
      'is_active': 1,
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

  SalesInvoiceDraft draft(
    String txId, {
    double quantity = 2,
    double freeQuantity = 0,
    double conversionFactor = 1,
    double? exchangeRate = 1,
    String currencyCode = '1',
    double expenses = 2,
    double discount = 1,
    String? warehouseId,
    List<SalesInvoiceLineInput>? lines,
    String? customerId,
    String paymentMethod = 'cash',
    String occurredAt = '2026-10-26T00:00:00.000',
    String? customerAccount,
    String? cashBox,
    String? classification,
    String? shipping,
    String? address,
    String? department,
    String? costCenter,
    String? region,
    String? operationCode,
    int attachmentsCount = 0,
    String? collector,
    String? salesperson,
    String? statement,
  }) => SalesInvoiceDraft(
    clientTransactionId: txId,
    customerId: customerId,
    customerAccount: customerAccount,
    branchId: 'branch-s2-test',
    warehouseId: warehouseId ?? stockWarehouseId,
    occurredAt: occurredAt,
    paymentMethod: paymentMethod,
    currencyCode: currencyCode,
    referenceNumber: 'S2-REF',
    warehouseName: 'S2 test warehouse',
    exchangeRate: exchangeRate,
    expenses: expenses,
    discount: discount,
    paidAmount: 10,
    cashBox: cashBox,
    classification: classification,
    shipping: shipping,
    address: address,
    department: department,
    costCenter: costCenter,
    region: region,
    operationCode: operationCode,
    attachmentsCount: attachmentsCount,
    collector: collector,
    salesperson: salesperson,
    statement: statement,
    lines:
        lines ??
        [
          SalesInvoiceLineInput(
            productId: 'product-s2-test',
            productName: 'S2 test product',
            quantity: quantity,
            unitPrice: 5,
            productUnitId: 'unit-s2-test',
            unitCode: 'EA',
            conversionFactor: conversionFactor,
            freeQuantity: freeQuantity,
            lineDiscount: 1,
          ),
        ],
  );

  Future<double?> stockQty() async {
    final rows = await db.query(
      'products_local',
      columns: ['stock_qty'],
      where: 'id = ?',
      whereArgs: ['product-s2-test'],
    );

    return (rows.single['stock_qty'] as num?)?.toDouble();
  }

  test('saves an ERP invoice without a POS register session and replays idempotently', () async {
    final repository = SalesInvoiceRepository(db);
    final first = await repository.saveSalesInvoice(
      draft('sales-s2-idempotency-001', customerId: 'customer-s2-test'),
    );
    final replay = await repository.saveSalesInvoice(
      draft('sales-s2-idempotency-001', customerId: 'customer-s2-test'),
    );

    expect(first.replayed, isFalse);
    expect(replay.replayed, isTrue);
    expect(replay.id, first.id);
    expect(replay.invoiceNumber, first.invoiceNumber);
    expect(
      first.total,
      10.0,
    ); // 10 gross - 1 line discount + 2 expenses - 1 invoice discount
    final savedSales = await db.query('sales_local');
    expect(savedSales, hasLength(1));
    expect(savedSales.single['status'], 'erp_local_only');
    // Same predicate used by SyncManager for POS sales must not select an ERP invoice.
    expect(await db.query('sales_local', where: "status = 'pending'"), isEmpty);
    expect(await db.query('sale_lines_local'), hasLength(1));
    final events = await db.query(
      'economic_event_registry_local',
      where: 'client_transaction_id = ?',
      whereArgs: ['sales-s2-idempotency-001'],
    );
    expect(events, hasLength(1));
    expect(await db.query('sales_invoice_metadata_local'), hasLength(1));
    expect(await db.query('sales_invoice_line_metadata_local'), hasLength(1));
    expect(await db.query('register_sessions_local'), isEmpty);

    final savedCustomer = await db.query(
      'sales_local',
      columns: ['customer_id', 'branch_id', 'warehouse_id'],
      where: 'client_transaction_id = ?',
      whereArgs: ['sales-s2-idempotency-001'],
    );
    expect(savedCustomer, hasLength(1));
    expect(savedCustomer.single['customer_id'], 'customer-s2-test');
    expect(savedCustomer.single['branch_id'], 'branch-s2-test');
    expect(savedCustomer.single['warehouse_id'], stockWarehouseId);

    final products = await db.query(
      'products_local',
      columns: ['stock_qty'],
      where: 'id = ?',
      whereArgs: ['product-s2-test'],
    );
    expect((products.single['stock_qty'] as num).toDouble(), 18.0);
  });

  test('saves a cash invoice without a customer ID', () async {
    final repository = SalesInvoiceRepository(db);
    const txId = 'sales-s2-cash-null-customer-001';

    final result = await repository.saveSalesInvoice(draft(txId));

    expect(result.replayed, isFalse);

    final savedRows = await db.query(
      'sales_local',
      where: 'client_transaction_id = ?',
      whereArgs: [txId],
    );

    expect(savedRows, hasLength(1));
    expect(savedRows.single['payment_method'], 'cash');
    expect(savedRows.single['customer_id'], isNull);
  });

  test('rejects credit and check invoices without a customer ID', () async {
    final repository = SalesInvoiceRepository(db);

    for (final method in ['credit', 'check']) {
      final txId = 'sales-s2-$method-null-customer-001';

      await expectLater(
        repository.saveSalesInvoice(draft(txId, paymentMethod: method)),
        throwsA(isA<StateError>()),
      );

      expect(
        await db.query(
          'sales_local',
          where: 'client_transaction_id = ?',
          whereArgs: [txId],
        ),
        isEmpty,
        reason: '$method invoice must not be saved without a customer',
      );
    }
  });

  test(
    'warehouse cache is user-scoped and available for offline selection',
    () async {
      final repository = SalesInvoiceRepository(db);
      await repository.cacheWarehouses(
        scopeUserId: 'user-s2-cache-a',
        warehouses: const [
          {
            'id': 'warehouse-cache-a',
            'branch_id': 'branch-cache-a',
            'code': 'WH-A',
            'name': 'Test warehouse A',
          },
        ],
      );
      await repository.cacheWarehouses(
        scopeUserId: 'user-s2-cache-b',
        warehouses: const [
          {
            'id': 'warehouse-cache-b',
            'branch_id': 'branch-cache-b',
            'code': 'WH-B',
            'name': 'Test warehouse B',
          },
        ],
      );

      final cachedA = await repository.getCachedWarehouses(
        scopeUserId: 'user-s2-cache-a',
      );
      expect(cachedA, hasLength(1));
      expect(cachedA.single['id'], 'warehouse-cache-a');
      expect(cachedA.single['branch_id'], 'branch-cache-a');

      final cachedB = await repository.getCachedWarehouses(
        scopeUserId: 'user-s2-cache-b',
      );
      expect(cachedB, hasLength(1));
      expect(cachedB.single['id'], 'warehouse-cache-b');
    },
  );

  test('a line-write failure rolls back header, lines, and metadata', () async {
    await db.execute('''
      CREATE TRIGGER s2_force_line_failure
      BEFORE INSERT ON sale_lines_local
      BEGIN
        SELECT RAISE(ABORT, 'forced S.2 line failure');
      END
    ''');

    await expectLater(
      SalesInvoiceRepository(db)
          .saveSalesInvoice(draft('sales-s2-atomicity-001')),
      throwsA(anything),
    );

    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
    expect(
      await db.query(
        'economic_event_registry_local',
        where: 'client_transaction_id = ?',
        whereArgs: ['sales-s2-atomicity-001'],
      ),
      isEmpty,
    );
    expect(await db.query('sales_invoice_metadata_local'), isEmpty);
    expect(await db.query('sales_invoice_line_metadata_local'), isEmpty);
    expect(await stockQty(), 20.0);
  });

  test('rejects warehouse without a matching local stock balance', () async {
    final repository = SalesInvoiceRepository(db);

    await expectLater(
      repository.saveSalesInvoice(
        draft(
          'sales-s2-other-warehouse-001',
          warehouseId: 'warehouse-other-test',
        ),
      ),
      throwsA(isA<StateError>()),
    );

    expect(await stockQty(), 20.0);
    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
  });

  test('rejects insufficient stock without saving invoice or lines', () async {
    final repository = SalesInvoiceRepository(db);

    await db.update(
      'products_local',
      {'stock_qty': 1.0},
      where: 'id = ?',
      whereArgs: ['product-s2-test'],
    );

    await expectLater(
      repository.saveSalesInvoice(draft('sales-s2-insufficient-stock-001')),
      throwsA(isA<StateError>()),
    );

    expect(await stockQty(), 1.0);
    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);

    expect(
      await db.query(
        'economic_event_registry_local',
        where: 'client_transaction_id = ?',
        whereArgs: ['sales-s2-insufficient-stock-001'],
      ),
      isEmpty,
    );
  });

  test('deducts converted quantity including free quantity', () async {
    final repository = SalesInvoiceRepository(db);

    await repository.saveSalesInvoice(
      draft(
        'sales-s2-conversion-free-001',
        quantity: 2,
        freeQuantity: 1,
        conversionFactor: 6,
      ),
    );

    // (2 + 1) * 6 = 18 وحدة أساسية؛ الرصيد 20 يصبح 2.
    expect(await stockQty(), 2.0);

    final lineMetadata = await db.query('sales_invoice_line_metadata_local');

    expect(lineMetadata, hasLength(1));
    expect((lineMetadata.single['free_quantity'] as num).toDouble(), 1.0);

    final saleLines = await db.query('sale_lines_local');

    expect(saleLines, hasLength(1));
    expect((saleLines.single['conversion_factor'] as num).toDouble(), 6.0);
  });

  test('aggregates duplicate product lines before stock deduction', () async {
    final repository = SalesInvoiceRepository(db);

    await db.update(
      'products_local',
      {'stock_qty': 1.5},
      where: 'id = ?',
      whereArgs: ['product-s2-test'],
    );

    final duplicateLines = [
      SalesInvoiceLineInput(
        productId: 'product-s2-test',
        productName: 'S2 test product',
        quantity: 1,
        unitPrice: 5,
        productUnitId: 'unit-s2-test',
        unitCode: 'EA',
        conversionFactor: 1,
      ),
      SalesInvoiceLineInput(
        productId: 'product-s2-test',
        productName: 'S2 test product',
        quantity: 1,
        unitPrice: 5,
        productUnitId: 'unit-s2-test',
        unitCode: 'EA',
        conversionFactor: 1,
      ),
    ];

    await expectLater(
      repository.saveSalesInvoice(
        draft('sales-s2-duplicate-product-001', lines: duplicateLines),
      ),
      throwsA(isA<StateError>()),
    );

    // مجموع الطلب 2، بينما المتاح 1.5.
    expect(await stockQty(), 1.5);
    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
  });

  test('rejects sale when local stock is unknown', () async {
    final repository = SalesInvoiceRepository(db);

    await db.update(
      'products_local',
      {'stock_qty': null},
      where: 'id = ?',
      whereArgs: ['product-s2-test'],
    );

    await expectLater(
      repository.saveSalesInvoice(draft('sales-s2-unknown-stock-001')),
      throwsA(isA<StateError>()),
    );

    expect(await stockQty(), isNull);
    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
  });
  test('calculates base-currency subtotal, line discounts, expenses, and invoice discount', () {
    final invoice = draft(
      'sales-s2-finance-base-001',
      currencyCode: '1',
      exchangeRate: 1,
      expenses: 2.50,
      discount: 1.00,
      lines: const [
        SalesInvoiceLineInput(
          productId: 'product-s2-test',
          productName: 'S2 test product',
          quantity: 2,
          unitPrice: 10,
          productUnitId: 'unit-s2-test',
          unitCode: 'EA',
          conversionFactor: 1,
          lineDiscount: 1.25,
        ),
        SalesInvoiceLineInput(
          productId: 'product-s2-test',
          productName: 'S2 test product',
          quantity: 3,
          unitPrice: 4,
          productUnitId: 'unit-s2-test',
          unitCode: 'EA',
          conversionFactor: 1,
          lineDiscount: 0.75,
        ),
      ],
    );

    expect(invoice.subtotal, 32.00);
    expect(invoice.lineDiscountTotal, 2.00);
    expect(invoice.discountableSubtotal, 30.00);
    expect(invoice.total, 31.50); // 32 - 2 + 2.50 - 1
    expect(invoice.totalInBaseCurrency, 31.50); // rate 1
  });

  test(
    'calculates foreign-currency equivalent and persists rate metadata',
    () async {
      final invoice = draft(
        'sales-s2-finance-fx-001',
        currencyCode: 'USD',
        exchangeRate: 250,
        expenses: 2,
        discount: 1,
      );

      expect(invoice.total, 10.00); // 2 * 5 - 1 + 2 - 1
      expect(invoice.totalInBaseCurrency, 2500.00); // 10 USD * 250 base units

      final result = await SalesInvoiceRepository(db).saveSalesInvoice(invoice);
      expect(
        result.total,
        10.00,
      ); // sales_local.total remains in invoice currency

      final metadata = await db.query(
        'sales_invoice_metadata_local',
        columns: ['currency_code', 'exchange_rate', 'expenses', 'discount'],
        where: 'sale_id = ?',
        whereArgs: [result.id],
      );
      expect(metadata, hasLength(1));
      expect(metadata.single['currency_code'], 'USD');
      expect((metadata.single['exchange_rate'] as num).toDouble(), 250.0);
      expect((metadata.single['expenses'] as num).toDouble(), 2.0);
      expect((metadata.single['discount'] as num).toDouble(), 1.0);
    },
  );

  test(
    'rounds monetary values to two decimals before totals and conversion',
    () {
      final invoice = draft(
        'sales-s2-finance-rounding-001',
        currencyCode: '1',
        exchangeRate: 1,
        expenses: 0,
        discount: 0,
        lines: const [
          SalesInvoiceLineInput(
            productId: 'product-s2-test',
            productName: 'S2 test product',
            quantity: 1,
            unitPrice: 1.005,
            productUnitId: 'unit-s2-test',
            unitCode: 'EA',
            conversionFactor: 1,
          ),
        ],
      );

      expect(invoice.subtotal, 1.01);
      expect(invoice.total, 1.01);
      expect(invoice.totalInBaseCurrency, 1.01);
    },
  );

  test('rejects invoice discount above net goods even when expenses keep total positive', () async {
    final repository = SalesInvoiceRepository(db);
    final invoice = draft(
      'sales-s2-finance-excess-discount-001',
      exchangeRate: 1,
      expenses: 5,
      discount: 9.01,
    );

    // Net goods are 10 - 1 = 9.00; expenses do not expand the discount limit.
    expect(invoice.total, 4.99);
    await expectLater(
      repository.saveSalesInvoice(invoice),
      throwsA(isA<StateError>()),
    );

    expect(await stockQty(), 20.0);
    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
  });

  test(
    'rejects missing exchange rate before saving or deducting stock',
    () async {
      final invoice = draft(
        'sales-s2-finance-missing-rate-001',
        currencyCode: 'USD',
        exchangeRate: null,
      );

      await expectLater(
        SalesInvoiceRepository(db).saveSalesInvoice(invoice),
        throwsA(isA<StateError>()),
      );

      expect(await stockQty(), 20.0);
      expect(await db.query('sales_local'), isEmpty);
      expect(await db.query('sale_lines_local'), isEmpty);
    },
  );
  test(
    'rejects zero and negative quantities before writing invoice data',
    () async {
      final repository = SalesInvoiceRepository(db);

      for (final quantity in <double>[0, -1]) {
        final suffix = quantity == 0 ? 'zero' : 'negative';

        final invoice = draft(
          'sales-s2-invalid-quantity-$suffix-001',
          exchangeRate: 1,
          expenses: 0,
          discount: 0,
          lines: [
            SalesInvoiceLineInput(
              productId: 'product-s2-test',
              productName: 'S2 test product',
              quantity: quantity,
              unitPrice: 5,
              productUnitId: 'unit-s2-test',
              unitCode: 'EA',
              conversionFactor: 1,
              lineDiscount: 0,
            ),
          ],
        );

        await expectLater(
          repository.saveSalesInvoice(invoice),
          throwsA(isA<StateError>()),
        );
      }

      expect(await db.query('sales_local'), isEmpty);
      expect(await db.query('sale_lines_local'), isEmpty);
    },
  );

  test(
    'accepts fractional quantities and saves the requested quantity',
    () async {
      final repository = SalesInvoiceRepository(db);

      final invoice = draft(
        'sales-s2-fractional-quantity-001',
        exchangeRate: 1,
        expenses: 0,
        discount: 0,
        lines: const [
          SalesInvoiceLineInput(
            productId: 'product-s2-test',
            productName: 'S2 test product',
            quantity: 0.5,
            unitPrice: 5,
            productUnitId: 'unit-s2-test',
            unitCode: 'EA',
            conversionFactor: 1,
            lineDiscount: 0,
          ),
        ],
      );

      await repository.saveSalesInvoice(invoice);

      final rows = await db.query('sale_lines_local', columns: ['quantity']);

      expect(rows, hasLength(1));
      expect((rows.single['quantity'] as num).toDouble(), 0.5);
    },
  );

  test('rejects negative unit prices before writing invoice data', () async {
    final repository = SalesInvoiceRepository(db);

    final invoice = draft(
      'sales-s2-negative-price-001',
      exchangeRate: 1,
      expenses: 0,
      discount: 0,
      lines: const [
        SalesInvoiceLineInput(
          productId: 'product-s2-test',
          productName: 'S2 test product',
          quantity: 1,
          unitPrice: -0.01,
          productUnitId: 'unit-s2-test',
          unitCode: 'EA',
          conversionFactor: 1,
          lineDiscount: 0,
        ),
      ],
    );

    await expectLater(
      repository.saveSalesInvoice(invoice),
      throwsA(isA<StateError>()),
    );

    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
  });

  test('rejects line discount above the line gross total', () async {
    final repository = SalesInvoiceRepository(db);

    final invoice = draft(
      'sales-s2-line-discount-over-gross-001',
      exchangeRate: 1,
      expenses: 0,
      discount: 0,
      lines: const [
        SalesInvoiceLineInput(
          productId: 'product-s2-test',
          productName: 'S2 test product',
          quantity: 2,
          unitPrice: 5,
          productUnitId: 'unit-s2-test',
          unitCode: 'EA',
          conversionFactor: 1,
          lineDiscount: 10.01,
        ),
      ],
    );

    await expectLater(
      repository.saveSalesInvoice(invoice),
      throwsA(isA<StateError>()),
    );

    expect(await db.query('sales_local'), isEmpty);
    expect(await db.query('sale_lines_local'), isEmpty);
  });

  test('rejects invalid payment method', () async {
    final repository = SalesInvoiceRepository(db);
    expect(
      () => repository.saveSalesInvoice(
        draft('tx-inv-pm', paymentMethod: 'invalid'),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'نوع البيع غير صالح.',
        ),
      ),
    );
  });

  test('rejects future invoice date', () async {
    final repository = SalesInvoiceRepository(db);
    final futureDate = DateTime.now()
        .add(const Duration(days: 2))
        .toIso8601String();
    expect(
      () => repository.saveSalesInvoice(
        draft('tx-future', occurredAt: futureDate),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'لا يمكن أن يكون تاريخ الفاتورة في المستقبل.',
        ),
      ),
    );
  });

  test('generates sequential daily invoice numbers GM-YYYYMMDD-XXXX', () async {
    final repository = SalesInvoiceRepository(db);
    final first = await repository.saveSalesInvoice(
      draft('tx-seq-001', occurredAt: '2026-10-26T10:00:00.000'),
    );
    final second = await repository.saveSalesInvoice(
      draft('tx-seq-002', occurredAt: '2026-10-26T11:00:00.000'),
    );

    expect(first.invoiceNumber, 'GM-20261026-0001');
    expect(second.invoiceNumber, 'GM-20261026-0002');
  });

  test('persists customer ID and customer account snapshot', () async {
    final repository = SalesInvoiceRepository(db);

    final result = await repository.saveSalesInvoice(
      draft(
        'sales-s2-05-customer-account-001',
        customerId: 'customer-s2-test',
        customerAccount: 'ACC-S2',
        paymentMethod: 'credit',
      ),
    );

    final sales = await db.query(
      'sales_local',
      columns: ['id', 'customer_id', 'payment_method'],
      where: 'client_transaction_id = ?',
      whereArgs: ['sales-s2-05-customer-account-001'],
    );

    expect(sales, hasLength(1));
    expect(sales.single['customer_id'], 'customer-s2-test');
    expect(sales.single['payment_method'], 'credit');

    final metadata = await db.query(
      'sales_invoice_metadata_local',
      where: 'sale_id = ?',
      whereArgs: [sales.single['id']],
    );

    expect(metadata, hasLength(1));
    expect(metadata.single['customer_account'], 'ACC-S2');

    expect(result.replayed, isFalse);
  });

  test('persists S2-07 invoice metadata fields', () async {
    final repository = SalesInvoiceRepository(db);
    const txId = 'tx-metadata-s2-07-001';

    final result = await repository.saveSalesInvoice(
      draft(
        txId,
        cashBox: 'صندوق المبيعات الرئيسي',
        classification: 'جملة تجاري',
        shipping: 'نقل داخلي سريع',
        address: 'صنعاء - شارع تعز',
        department: 'قسم المواد الغذائية',
        costCenter: 'مركز تكلفة الإدارة',
        region: 'أمانة العاصمة',
        operationCode: 'OP-2026-01',
        attachmentsCount: 3,
        collector: 'أحمد المحصل',
        salesperson: 'محمد المندوب',
        statement: 'فاتورة توريد بضائع مجدولة',
      ),
    );

    expect(result.replayed, isFalse);

    final metadataRows = await db.query(
      'sales_invoice_metadata_local',
      where: 'sale_id = ?',
      whereArgs: [result.id],
    );

    expect(metadataRows, hasLength(1));
    final meta = metadataRows.single;
    expect(meta['cash_box'], 'صندوق المبيعات الرئيسي');
    expect(meta['classification'], 'جملة تجاري');
    expect(meta['shipping'], 'نقل داخلي سريع');
    expect(meta['address'], 'صنعاء - شارع تعز');
    expect(meta['department'], 'قسم المواد الغذائية');
    expect(meta['cost_center'], 'مركز تكلفة الإدارة');
    expect(meta['region'], 'أمانة العاصمة');
    expect(meta['operation_code'], 'OP-2026-01');
    expect(meta['attachments_count'], 3);
    expect(meta['collector'], 'أحمد المحصل');
    expect(meta['salesperson'], 'محمد المندوب');
    expect(meta['statement'], 'فاتورة توريد بضائع مجدولة');
  });
}
