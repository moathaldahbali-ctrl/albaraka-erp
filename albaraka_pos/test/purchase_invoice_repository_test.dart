// test/purchase_invoice_repository_test.dart
// اختبار انحدار لحفظ فاتورة المشتريات محليًا (SQLite داخل الذاكرة).
// لا شبكة، لا قاعدة بيانات فعلية، لا مزامنة.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/services/purchase_invoice_repository.dart';

PurchaseDraft _draft({
  List<PurchaseLineInput>? lines,
  String? invoiceNumber,
  double expenses = 0,
  double discount = 0,
  double? expectedNetTotal,
}) {
  return PurchaseDraft(
    invoiceNumber: invoiceNumber,
    occurredAt: '2026-10-26T00:00:00.000',
    paymentMethod: 'credit',
    supplierName: 'مورد اختبار',
    expenses: expenses,
    discount: discount,
    expectedNetTotal: expectedNetTotal,
    lines: lines ??
        const [
          PurchaseLineInput(
            itemCode: 'P-1',
            itemName: 'صنف اختبار 1',
            unit: 'قطعة',
            quantity: 2,
            unitPrice: 10,
          ),
          PurchaseLineInput(
            itemCode: 'P-2',
            itemName: 'صنف اختبار 2',
            quantity: 3,
            unitPrice: 5,
            lineDiscount: 1,
          ),
        ],
  );
}

void main() {
  late Database db;
  late PurchaseInvoiceRepository repo;

  setUp(() async {
    LocalDatabase.dbPathOverrideForTest = inMemoryDatabasePath;
    db = await LocalDatabase.instance.database;
    repo = PurchaseInvoiceRepository(db);
  });

  tearDown(() async {
    try {
      await LocalDatabase.instance.closeForTest();
    } finally {
      LocalDatabase.dbPathOverrideForTest = null;
    }
  });

  test('1) حفظ رأس الفاتورة وبنودها في معاملة واحدة', () async {
    final result = await repo.savePurchase(_draft(invoiceNumber: 'INV-P-001'));

    expect(result.id, isNotEmpty);
    expect(result.invoiceNumber, 'INV-P-001');
    // 2*10 + (3*5 - 1) = 20 + 14 = 34
    expect(result.subtotal, closeTo(34, 0.001));
    expect(result.total, closeTo(34, 0.001));

    final heads = await db.query(
      'purchases_local',
      where: 'id = ?',
      whereArgs: [result.id],
    );
    expect(heads, hasLength(1));
    expect(heads.single['supplier_name'], 'مورد اختبار');
    expect(heads.single['payment_method'], 'credit');
    expect(heads.single['status'], 'pending');
    expect(heads.single['total'], closeTo(34, 0.001));

    final lines = await db.query(
      'purchase_lines_local',
      where: 'purchase_id = ?',
      whereArgs: [result.id],
      orderBy: 'item_code',
    );
    expect(lines, hasLength(2));
    expect(lines[0]['item_code'], 'P-1');
    expect(lines[0]['line_total'], closeTo(20, 0.001));
    expect(lines[1]['item_code'], 'P-2');
    expect(lines[1]['line_total'], closeTo(14, 0.001));

    final events = await db.query(
      'economic_event_registry_local',
      where: 'client_transaction_id = ?',
      whereArgs: [result.clientTransactionId],
    );
    expect(events, hasLength(1));
    expect(events.single['event_type'], 'PURCHASE');
  });

  test('2) رفض البيانات غير الصالحة دون أي كتابة', () async {
    await expectLater(
      repo.savePurchase(_draft(lines: const [])),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      repo.savePurchase(
        _draft(
          lines: const [
            PurchaseLineInput(itemCode: 'P-1', quantity: 0, unitPrice: 10),
          ],
        ),
      ),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      repo.savePurchase(_draft(expectedNetTotal: 999)),
      throwsA(isA<StateError>()),
    );

    expect(await db.query('purchases_local'), isEmpty);
    expect(await db.query('purchase_lines_local'), isEmpty);
    expect(await db.query('economic_event_registry_local'), isEmpty);
  });

  test('3) التراجع الكامل عند فشل إدراج أحد البنود', () async {
    // NaN يتجاوز فحص `quantity <= 0` (فحص غير المطابقة لا يلتقطه)،
    // لكن SQLite يربط NaN كـ NULL فيفشل قيد NOT NULL على عمود quantity
    // أثناء إدراج البند الثاني — بعد إدراج الرأس — فيجب أن يتراجع
    // SQLite عن المعاملة كاملة (رأس + بنود + حدث اقتصادي).
    final draft = _draft(
      lines: const [
        PurchaseLineInput(itemCode: 'P-1', quantity: 2, unitPrice: 10),
        PurchaseLineInput(
          itemCode: 'P-BAD',
          quantity: double.nan,
          unitPrice: 5,
        ),
      ],
    );

    await expectLater(repo.savePurchase(draft), throwsA(anything));

    expect(await db.query('purchases_local'), isEmpty);
    expect(await db.query('purchase_lines_local'), isEmpty);
    expect(await db.query('economic_event_registry_local'), isEmpty);
  });
}
