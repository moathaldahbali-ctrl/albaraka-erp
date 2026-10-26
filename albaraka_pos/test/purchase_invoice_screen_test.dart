import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:albaraka_pos/db/local_db.dart';
import 'package:albaraka_pos/screens/operations/purchase_invoice_screen.dart';

void main() {
  setUp(() {
    LocalDatabase.dbPathOverrideForTest = inMemoryDatabasePath;
  });

  tearDown(() async {
    try {
      await LocalDatabase.instance.closeForTest();
    } finally {
      LocalDatabase.dbPathOverrideForTest = null;
    }
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: PurchaseInvoiceScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('بناء الشاشة بنجاح', (tester) async {
    await pumpScreen(tester);
    expect(find.byType(PurchaseInvoiceScreen), findsOneWidget);
    expect(find.text('فاتورة مشتريات'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'التفاصيل'), findsOneWidget);
    expect(find.text('القيد المحاسبي'), findsOneWidget);
    expect(find.text('تفاصيل إضافية'), findsOneWidget);
  });

  testWidgets('ظهور حقل الصندوق في النقد وحقل المورد في الآجل', (tester) async {
    await pumpScreen(tester);

    // نقد افتراضيًا
    expect(find.byKey(PurchaseInvoiceKeys.cashBox), findsOneWidget);
    expect(find.byKey(PurchaseInvoiceKeys.supplier), findsNothing);

    // تبديل إلى آجل
    await tester.tap(find.text('آجل'));
    await tester.pumpAndSettle();

    expect(find.byKey(PurchaseInvoiceKeys.supplier), findsOneWidget);
    expect(find.byKey(PurchaseInvoiceKeys.cashBox), findsNothing);

    // تبديل إلى شيك — يعرض المورد (سياسة مبدئية)
    await tester.tap(find.text('شيك'));
    await tester.pumpAndSettle();
    expect(find.byKey(PurchaseInvoiceKeys.supplier), findsOneWidget);
  });

  testWidgets('تغيير العملة إلى أجنبية يُظهر سعر التحويل', (tester) async {
    await pumpScreen(tester);

    // افتراضيًا: لا يظهر سعر التحويل (العملة = 1)
    expect(find.byKey(PurchaseInvoiceKeys.exchangeRate), findsNothing);

    // أدخل 2 في حقل العملة
    await tester.enterText(find.byKey(PurchaseInvoiceKeys.currency), '2');
    await tester.pumpAndSettle();

    expect(find.byKey(PurchaseInvoiceKeys.exchangeRate), findsOneWidget);
  });

  testWidgets('تحديث الكمية والسعر والخصم السطري يُحدّث الإجمالي', (
    tester,
  ) async {
    await pumpScreen(tester);

    await tester.enterText(find.byKey(PurchaseInvoiceKeys.firstLineQty), '5');
    await tester.enterText(
      find.byKey(PurchaseInvoiceKeys.firstLinePrice),
      '10',
    );
    await tester.enterText(
      find.byKey(PurchaseInvoiceKeys.firstLineDiscount),
      '2',
    );
    await tester.pumpAndSettle();

    // الإجمالي السطري = 5*10 - 2 = 48
    final lineTotal = tester.widget<Text>(
      find.byKey(PurchaseInvoiceKeys.firstLineTotal),
    );
    expect(lineTotal.data, '48.00');

    // إجمالي الفاتورة (subtotal) = 48
    final subtotal = tester.widget<Text>(
      find.byKey(PurchaseInvoiceKeys.subtotalValue),
    );
    expect(subtotal.data, '48.00');
  });

  testWidgets('تغيير الأعباء والتخفيض يُعيد حساب صافي الفاتورة', (
    tester,
  ) async {
    await pumpScreen(tester);

    // إجمالي السطر = 4*10 - 0 = 40
    await tester.enterText(find.byKey(PurchaseInvoiceKeys.firstLineQty), '4');
    await tester.enterText(
      find.byKey(PurchaseInvoiceKeys.firstLinePrice),
      '10',
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(PurchaseInvoiceKeys.expensesField), '3');
    await tester.enterText(find.byKey(PurchaseInvoiceKeys.discountField), '2');
    await tester.pumpAndSettle();

    // صافي = 40 + 3 - 2 = 41
    final net = tester.widget<Text>(
      find.byKey(PurchaseInvoiceKeys.netTotalValue),
    );
    expect(net.data, '41.00');
  });

  testWidgets(
    'النقر المزدوج على حفظ ينشئ فاتورة واحدة، '
    'والفاتورة الجديدة بعد النجاح تحصل على معرّف معاملة مختلف',
    (tester) async {
      await pumpScreen(tester);

      // ── الفاتورة الأولى ──
      await tester.enterText(
        find.byKey(PurchaseInvoiceKeys.firstLineItemCode),
        'ITEM-A',
      );
      await tester.enterText(
        find.byKey(PurchaseInvoiceKeys.firstLineQty),
        '2',
      );
      await tester.enterText(
        find.byKey(PurchaseInvoiceKeys.firstLinePrice),
        '10',
      );
      await tester.pumpAndSettle();

      // نقرتان متتاليتان دون انتظار بينهما — يجب ألا تنشئ سوى فاتورة واحدة
      // (معرّف معاملة ثابت + حماية من الحفظ المتزامن).
      await tester.tap(find.text('حفظ'));
      await tester.tap(find.text('حفظ'));

      // السماح لعمليات SQLite FFI غير المتزامنة بالاكتمال (نمط المشروع).
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      final afterFirst =
          await tester.runAsync<List<Map<String, Object?>>>(() async {
        final db = await LocalDatabase.instance.database;
        return db.query('purchases_local');
      });
      expect(afterFirst, hasLength(1));
      expect(afterFirst!.single['client_transaction_id'], isNotNull);

      // إخفاء رسالة نجاح الفاتورة الأولى حتى لا تتداخل
      // مع التفاعل مع زر حفظ الفاتورة الجديدة.
      final messenger = tester.state<ScaffoldMessengerState>(
        find.byType(ScaffoldMessenger),
      );
      messenger.hideCurrentSnackBar();
      await tester.pumpAndSettle();

      // ── الفاتورة الثانية بعد نجاح الأولى (إعادة تهيئة تلقائية) ──
      await tester.enterText(
        find.byKey(PurchaseInvoiceKeys.firstLineItemCode),
        'ITEM-B',
      );
      await tester.enterText(
        find.byKey(PurchaseInvoiceKeys.firstLineQty),
        '1',
      );
      await tester.enterText(
        find.byKey(PurchaseInvoiceKeys.firstLinePrice),
        '5',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('حفظ'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      final afterSecond =
          await tester.runAsync<List<Map<String, Object?>>>(() async {
        final db = await LocalDatabase.instance.database;
        return db.query('purchases_local', orderBy: 'created_at');
      });
      expect(afterSecond, hasLength(2));
      expect(
        afterSecond![0]['client_transaction_id'],
        isNot(equals(afterSecond[1]['client_transaction_id'])),
      );

      // تمرير زمن SnackBar لتفادي مؤقتات معلقة عند نهاية الاختبار.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );
}
