import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:albaraka_pos/screens/settings/suppliers_manage_screen.dart';
import 'package:albaraka_pos/screens/settings/suppliers_repository.dart';

// ─────────────── Fake Repository (In-Memory) ───────────────
class FakeSuppliersRepository implements SuppliersRepository {
  final List<Map<String, dynamic>> _data = [];
  int _idCounter = 1;

  @override
  Future<List<Map<String, dynamic>>> getAllSuppliers({bool includeInactive = true}) async {
    if (includeInactive) return List.from(_data);
    return _data.where((e) => e['is_active'] == 1).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> searchSuppliers(String query, {bool onlyActive = true}) async {
    var results = _data.where((e) =>
        (e['supplier_number']?.toString().contains(query) ?? false) ||
        (e['name_ar']?.toString().contains(query) ?? false)).toList();
    if (onlyActive) results = results.where((e) => e['is_active'] == 1).toList();
    return results;
  }

  @override
  Future<Map<String, dynamic>?> getSupplierById(String id) async {
    final match = _data.where((e) => e['id'] == id);
    return match.isNotEmpty ? Map<String, dynamic>.from(match.first) : null;
  }

  @override
  Future<String> insertSupplierLocal(Map<String, dynamic> supplier) async {
    final id = 'sup-${_idCounter++}';
    final row = Map<String, dynamic>.from(supplier);
    row['id'] = id;
    // الإصلاح: معالجة القيمة سواء كانت true أو 1
    final isAct = supplier['is_active'];
    row['is_active'] = (isAct == true || isAct == 1) ? 1 : 0;
    _data.add(row);
    return id;
  }

  @override
  Future<int> updateSupplierLocal(String id, Map<String, dynamic> updates) async {
    final index = _data.indexWhere((e) => e['id'] == id);
    if (index == -1) return 0;
    _data[index].addAll(updates);
    return 1;
  }

  @override
  Future<int> deactivateSupplier(String id) async {
    final index = _data.indexWhere((e) => e['id'] == id);
    if (index == -1) return 0;
    _data[index]['is_active'] = 0;
    return 1;
  }

  @override
  Future<int> reactivateSupplier(String id) async {
    final index = _data.indexWhere((e) => e['id'] == id);
    if (index == -1) return 0;
    _data[index]['is_active'] = 1;
    return 1;
  }
}

// ─────────────── الاختبارات ───────────────
void main() {
  late FakeSuppliersRepository fakeRepo;

  setUp(() {
    fakeRepo = FakeSuppliersRepository();
  });

  Widget wrap({bool Function(String)? checker}) => MaterialApp(
        home: SuppliersManageScreen(
          repository: fakeRepo,
          permissionChecker: checker,
        ),
      );

  testWidgets('1) عرض التبويبين للمستخدم الذي يملك صلاحية العرض', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view'));
    await tester.pumpAndSettle();
    expect(find.text('جدول البيانات'), findsOneWidget);
    expect(find.text('التفاصيل'), findsOneWidget);
  });

  testWidgets('2) رفض العرض عندما لا يمتلك المستخدم صلاحية العرض', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => false));
    await tester.pumpAndSettle();
    expect(find.text('لا تملك صلاحية عرض بيانات الموردين'), findsOneWidget);
  });

  testWidgets('3) تحميل مورد موجود والتحقق من ظهور بياناته', (tester) async {
    await fakeRepo.insertSupplierLocal({
      'supplier_number': 'SUP-001',
      'name_ar': 'مورد اختبار',
    });

    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view'));
    await tester.pumpAndSettle();
    
    expect(find.text('SUP-001'), findsOneWidget);
    expect(find.text('مورد اختبار'), findsOneWidget);
  });

  testWidgets('4) البحث برقم المورد والتحقق من النتيجة', (tester) async {
    await fakeRepo.insertSupplierLocal({'supplier_number': 'A-1', 'name_ar': 'مورد أ'});
    await fakeRepo.insertSupplierLocal({'supplier_number': 'B-2', 'name_ar': 'مورد ب'});

    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'A-1');
    await tester.pumpAndSettle();

    // البحث داخل الجدول فقط لتجنب الخلط مع حقل البحث النصي
    final tableFinder = find.byType(DataTable);
    expect(find.descendant(of: tableFinder, matching: find.text('A-1')), findsOneWidget);
    expect(find.descendant(of: tableFinder, matching: find.text('B-2')), findsNothing);
  });

  testWidgets('5) إنشاء مورد وحفظه والتحقق من قاعدة البيانات', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.create'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('التفاصيل'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'رقم المورد *'), 'NEW-SUP');
    await tester.enterText(find.widgetWithText(TextFormField, 'اسم المورد *'), 'مورد جديد');
    
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();

    final dbRows = await fakeRepo.getAllSuppliers();
    expect(dbRows.any((r) => r['supplier_number'] == 'NEW-SUP'), isTrue);
    expect(dbRows.any((r) => r['name_ar'] == 'مورد جديد'), isTrue);

    // بعد الحفظ، انتقال التبويب يجب ألّا يُظهر حوار التعديلات.
    await tester.tap(find.text('جدول البيانات'));
    await tester.pumpAndSettle();
    expect(find.text('تعديلات غير محفوظة'), findsNothing);
  });

  testWidgets('6) تعديل مورد وإعادة تحميله والتحقق من حفظ التعديل', (tester) async {
    await fakeRepo.insertSupplierLocal({'supplier_number': 'EDIT-1', 'name_ar': 'اسم قديم'});

    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.edit'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('EDIT-1'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'اسم المورد *'), 'اسم جديد');
    await tester.tap(find.text('تحديث'));
    await tester.pumpAndSettle();

    final dbRows = await fakeRepo.getAllSuppliers();
    final updated = dbRows.firstWhere((r) => r['supplier_number'] == 'EDIT-1');
    expect(updated['name_ar'], 'اسم جديد');
  });

  testWidgets('7) إيقاف مورد وإعادة تفعيله', (tester) async {
    // استخدام true بدلاً من 1 لتجنب أي غموض
    await fakeRepo.insertSupplierLocal({'supplier_number': 'TOG-1', 'name_ar': 'للتجربة', 'is_active': true});

    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.delete'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('TOG-1'));
    await tester.pumpAndSettle();

    final checkboxTileFinder = find.byType(CheckboxListTile);
    
    // تأكد من ظهور مربع الاختيار في الشاشة
    await tester.ensureVisible(checkboxTileFinder);
    await tester.pumpAndSettle();

    // Toggle off
    await tester.tap(checkboxTileFinder); 
    await tester.pumpAndSettle();
    
    expect(find.text('إيقاف التعامل؟'), findsOneWidget);
    await tester.tap(find.text('إيقاف')); // Confirm dialog
    await tester.pumpAndSettle();

    var row = (await fakeRepo.getAllSuppliers()).firstWhere((r) => r['supplier_number'] == 'TOG-1');
    expect(row['is_active'], 0);

    var checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
    expect(checkbox.value, isTrue);

    // تأكد من بقاء المربع مرئياً
    await tester.ensureVisible(checkboxTileFinder);
    await tester.pumpAndSettle();

    // Toggle on
    await tester.tap(checkboxTileFinder);
    await tester.pumpAndSettle();
    
    expect(find.text('إعادة التنشيط؟'), findsOneWidget);
    await tester.tap(find.text('تنشيط')); // Confirm dialog
    await tester.pumpAndSettle();

    row = (await fakeRepo.getAllSuppliers()).firstWhere((r) => r['supplier_number'] == 'TOG-1');
    expect(row['is_active'], 1);

    checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
    expect(checkbox.value, isFalse);
  });

  testWidgets('8) منع تعديل حد الائتمان دون الصلاحية', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التفاصيل'));
    await tester.pumpAndSettle();

    final textFieldFinder = find.descendant(
      of: find.widgetWithText(TextFormField, 'حد الائتمان'),
      matching: find.byType(TextField),
    );
    final textField = tester.widget<TextField>(textFieldFinder);
    expect(textField.readOnly, isTrue);
  });

  testWidgets('9) منع الحفظ عند إدخال قيمة مالية غير صالحة', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التفاصيل'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'رقم المورد *'), 'VAL-1');
    await tester.enterText(find.widgetWithText(TextFormField, 'اسم المورد *'), 'مورد');
    await tester.enterText(find.widgetWithText(TextFormField, 'الرصيد الإفتتاحي'), 'abc');
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();

    expect(find.text('رقم غير صالح'), findsOneWidget);
    final rows = await fakeRepo.getAllSuppliers();
    expect(rows.isEmpty, isTrue); // لم يحفظ
  });

  testWidgets('10) الحفاظ على التغييرات غير المحفوظة وعدم فقدانها دون تأكيد', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التفاصيل'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'اسم المورد *'), 'مسودة غير محفوظة');
    await tester.pump();

    // محاولة الانتقال للجدول
    await tester.tap(find.text('جدول البيانات'));
    await tester.pumpAndSettle();

    expect(find.text('تعديلات غير محفوظة'), findsOneWidget);
    await tester.tap(find.text('إلغاء')); // البقاء في التفاصيل
    await tester.pumpAndSettle();

    expect(find.text('التفاصيل'), findsOneWidget);
    expect(find.text('مسودة غير محفوظة'), findsOneWidget);
  });

  testWidgets('11) منع الحفظ عند ترك حقل مالي إلزامي فارغًا', (tester) async {
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view' || s == 'settings.suppliers.create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التفاصيل'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'رقم المورد *'), 'EMPTY-FIN');
    await tester.enterText(find.widgetWithText(TextFormField, 'اسم المورد *'), 'مورد');
    // تفريغ حقل رقمي إلزامي (الرصيد الافتتاحي)
    await tester.enterText(find.widgetWithText(TextFormField, 'الرصيد الإفتتاحي'), '');

    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();

    // يجب أن يظهر خطأ «مطلوب»، ولا يُحفظ السجل.
    expect(find.text('مطلوب'), findsWidgets);
    final rows = await fakeRepo.getAllSuppliers();
    expect(rows.any((r) => r['supplier_number'] == 'EMPTY-FIN'), isFalse);
  });

  testWidgets('12) مستخدم العرض فقط لا يمكنه تغيير حالة مورد جديد', (tester) async {
    // المستخدم يملك عرض فقط (لا create، لا edit، لا delete).
    await tester.pumpWidget(wrap(checker: (s) => s == 'settings.suppliers.view'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('التفاصيل'));
    await tester.pumpAndSettle();

    // مربع «إيقاف التعامل» يجب أن يكون معطلاً (onChanged == null)
    final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
    expect(checkbox.onChanged, isNull);
  });
}