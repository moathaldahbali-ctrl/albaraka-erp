import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../db/local_db.dart';
import '../../services/purchase_invoice_repository.dart';

/// ---------------------------------------------------------------------------
/// PurchaseInvoiceScreen — شاشة فاتورة مشتريات (البركة POS)
///
/// المرحلة الحالية: واجهة تفاعلية مع حفظ محلي في SQLite.
///   • الحفظ يكتب رأس الفاتورة وبنودها في purchases_local/purchase_lines_local
///     ضمن معاملة واحدة، مع تسجيل حدث اقتصادي محلي (PURCHASE).
///   • لا مزامنة Hasura بعد.
///   • لا تحديث مخزون.
///   • لا توليد قيد محاسبي.
///   • لا بحث أصناف / باركود / F9 / F8 فعلي.
///
/// نقاط الربط المستقبلية:
///   • TODO(grid): استبدال _buildDetailsGrid بـ AlBarakaExcelGrid بعد فحص واجهتها.
///   • [x] ربط الحفظ بـ purchases/purchase_lines/economic_event_registry (محلي).
///   • TODO(numbering): ربط رقم الفاتورة بآلية الترقيم الفعلية.
/// ---------------------------------------------------------------------------

/// مفاتيح ثابتة للاختبار والوصول البرمجي.
class PurchaseInvoiceKeys {
  const PurchaseInvoiceKeys._();

  // رأس
  static const invoiceNo = Key('pi.header.invoiceNo');
  static const date = Key('pi.header.date');
  static const paymentType = Key('pi.header.paymentType');
  static const currency = Key('pi.header.currency');
  static const exchangeRate = Key('pi.header.exchangeRate');
  static const cashBox = Key('pi.header.cashBox');
  static const supplier = Key('pi.header.supplier');

  // السطر الأول (لأغراض الاختبار)
  static const firstLineItemCode = Key('pi.line.0.itemCode');
  static const firstLineQty = Key('pi.line.0.qty');
  static const firstLinePrice = Key('pi.line.0.price');
  static const firstLineDiscount = Key('pi.line.0.lineDiscount');
  static const firstLineTotal = Key('pi.line.0.total');

  // الإجماليات
  static const subtotalValue = Key('pi.totals.subtotalValue');
  static const expensesField = Key('pi.totals.expenses');
  static const discountField = Key('pi.totals.discount');
  static const netTotalValue = Key('pi.totals.netValue');
}

enum PaymentType { cash, credit, check }

class PurchaseInvoiceScreen extends StatefulWidget {
  const PurchaseInvoiceScreen({super.key});

  @override
  State<PurchaseInvoiceScreen> createState() => _PurchaseInvoiceScreenState();
}

class _PurchaseInvoiceScreenState extends State<PurchaseInvoiceScreen>
    with SingleTickerProviderStateMixin {
  // ---------- رأس الفاتورة (وحدة تحكم لكل حقل، لا تكرار) ----------
  final _invoiceNoCtrl = TextEditingController(); // تلقائي - يظهر كـ hint
  final _dateCtrl = TextEditingController(text: _todayIso());
  final _referenceCtrl = TextEditingController();
  final _currencyCtrl = TextEditingController(text: '1'); // 1 = محلية
  final _exchangeCtrl = TextEditingController();
  final _classificationCtrl = TextEditingController();
  final _shippingCtrl = TextEditingController();
  final _warehouseCtrl = TextEditingController();
  final _accountCtrl = TextEditingController();
  final _cashBoxCtrl = TextEditingController();
  final _supplierCtrl = TextEditingController();
  final _supplierFromCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _departmentCtrl = TextEditingController();
  // حقول اختيارية مرتبطة بالتفضيلات (لا تظهر مكررة في التذييل)
  final _collectorCtrl = TextEditingController();
  final _delegateCtrl = TextEditingController();

  // ---------- الإجماليات (تذييل) ----------
  final _expensesCtrl = TextEditingController(text: '0');
  final _discountCtrl = TextEditingController(text: '0');
  final _costCenterCtrl = TextEditingController();
  final _regionCtrl = TextEditingController();
  final _operationCodeCtrl = TextEditingController();
  final _attachmentsCtrl = TextEditingController();
  final _statementCtrl = TextEditingController();

  // ---------- الحالة ----------
  PaymentType _paymentType = PaymentType.cash;
  late final TabController _tabs;
  final List<PurchaseLine> _lines = <PurchaseLine>[];

  /// سطور أُزيلت من الواجهة — تُحتجز للتنظيف في dispose() فقط
  /// لتفادي إتلاف وحدات تحكم ما تزال مربوطة بلحظة إعادة البناء.
  final List<PurchaseLine> _trash = <PurchaseLine>[];

  bool _autoStock = true;
  bool _linkedExtra = false;
  bool _printOnSave = false;
  bool _autoGroupQty = true;
  bool _tabularReport = false;

  // ---------- هوية الفاتورة والحفظ ----------
  /// معرّف معاملة ثابت لكل فاتورة: يُنشأ مرة واحدة فقط ويبقى نفسه
  /// عبر إعادة محاولات حفظ الفاتورة ذاتها، ويُصفَّر عند بدء فاتورة جديدة.
  String? _clientTransactionId;

  /// حماية من الحفظ المتزامن: لا يُسمح ببدء عملية حفظ ثانية
  /// قبل انتهاء الجارية.
  bool _saving = false;

  static const _uuidGen = Uuid();

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _lines.add(PurchaseLine.empty());
    _currencyCtrl.addListener(_recalc);
  }

  @override
  void dispose() {
    _tabs.dispose();
    // لا نلمس وحدات التحكم أثناء البناء؛ هنا فقط ننظف الجميع مرة واحدة.
    for (final l in [..._lines, ..._trash]) {
      l.dispose();
    }
    for (final c in <TextEditingController>[
      _invoiceNoCtrl,
      _dateCtrl,
      _referenceCtrl,
      _currencyCtrl,
      _exchangeCtrl,
      _classificationCtrl,
      _shippingCtrl,
      _warehouseCtrl,
      _accountCtrl,
      _cashBoxCtrl,
      _supplierCtrl,
      _supplierFromCtrl,
      _addressCtrl,
      _departmentCtrl,
      _collectorCtrl,
      _delegateCtrl,
      _expensesCtrl,
      _discountCtrl,
      _costCenterCtrl,
      _regionCtrl,
      _operationCodeCtrl,
      _attachmentsCtrl,
      _statementCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------- مساعدات ----------
  static String _todayIso() {
    final n = DateTime.now();
    final y = n.year.toString().padLeft(4, '0');
    final m = n.month.toString().padLeft(2, '0');
    final d = n.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _recalc() => setState(() {});

  bool get _isForeignCurrency =>
      _currencyCtrl.text.trim().isNotEmpty && _currencyCtrl.text.trim() != '1';

  double get _subtotal => _lines.fold(0.0, (s, l) => s + l.total);
  double get _expensesValue => double.tryParse(_expensesCtrl.text.trim()) ?? 0;
  double get _discountValue => double.tryParse(_discountCtrl.text.trim()) ?? 0;
  double get _netTotal => _subtotal + _expensesValue - _discountValue;

  void _addLine() => setState(() => _lines.add(PurchaseLine.empty()));

  void _removeLine(int i) {
    if (_lines.length <= 1) {
      setState(() {
        _lines.first.clear();
      });
      return;
    }

    setState(() {
      _trash.add(_lines.removeAt(i));
    });

    // تنظيف وحدات التحكم بعد إزالة السطر من شجرة الواجهة.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _drainTrash();
    });
  }

  /// يستهلك ما في _trash: يفرّغها أولًا ثم يتخلص من الوحدات.
  /// ترتيب "الفراغ ثم التخلص" يضمن عدم بقاء مرجع مزدوج في _trash
  /// عند وصول dispose() لاحقًا.
  void _drainTrash() {
    if (_trash.isEmpty) return;
    final pending = List<PurchaseLine>.from(_trash);
    _trash.clear();
    for (final l in pending) {
      l.dispose();
    }
  }

  void _resetNew() {
    setState(() {
      // فاتورة جديدة — معرّف معاملة جديد عند الحفظ القادم
      _clientTransactionId = null;
      // رأس
      _invoiceNoCtrl.clear();
      _dateCtrl.text = _todayIso();
      _referenceCtrl.clear();
      _currencyCtrl.text = '1';
      _exchangeCtrl.clear();
      _classificationCtrl.clear();
      _shippingCtrl.clear();
      _warehouseCtrl.clear();
      _accountCtrl.clear();
      _cashBoxCtrl.clear();
      _supplierCtrl.clear();
      _supplierFromCtrl.clear();
      _addressCtrl.clear();
      _departmentCtrl.clear();
      _collectorCtrl.clear();
      _delegateCtrl.clear();
      // إجماليات
      _expensesCtrl.text = '0';
      _discountCtrl.text = '0';
      _costCenterCtrl.clear();
      _regionCtrl.clear();
      _operationCodeCtrl.clear();
      _attachmentsCtrl.clear();
      _statementCtrl.clear();
      // سطور — ننقل الحالية إلى _trash ونبني سطرًا جديدًا واحدًا
      _trash.addAll(_lines);
      _lines
        ..clear()
        ..add(PurchaseLine.empty());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _drainTrash();
    });
  }

  void _notYetWired(String action) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.orange.shade700,
        content: Text('«$action» غير مربوطة بمخطط المشتريات بعد.'),
      ),
    );
  }

  // ---------- حفظ محلي ----------

  Future<void> _save() async {
    if (_saving) return; // منع بدء حفظ ثانٍ قبل انتهاء الحفظ الجاري
    _saving = true;
    try {
      // معرّف معاملة ثابت لهذه الفاتورة: يُنشأ مرة واحدة ويبقى عبر المحاولات،
      // ويُصفَّر فقط عند بدء فاتورة جديدة (_resetNew).
      final txId = _clientTransactionId ??= _uuidGen.v4();
      final draft = _buildDraft(clientTransactionId: txId);
      if (draft == null) return; // تم عرض رسالة الخطأ — والمعرّف يبقى للمحاولة التالية

      final db = await LocalDatabase.instance.database;
      final result = await PurchaseInvoiceRepository(db).savePurchase(draft);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم حفظ فاتورة المشتريات محليًا'
            '${result.invoiceNumber != null ? ' — ${result.invoiceNumber}' : ''}',
          ),
        ),
      );
      _resetNew(); // فاتورة جديدة: يصفّر المعرّف ليُخصَّص معرّف جديد للفاتورة التالية
    } catch (e) {
      if (!mounted) return;
      _showError('تعذر حفظ فاتورة المشتريات: $e');
      // المعرّف يبقى كما هو حتى تنجح إعادة المحاولة لنفس الفاتورة
    } finally {
      _saving = false; // إعادة الحالة حتى عند أي استثناء
    }
  }

  PurchaseDraft? _buildDraft({String? clientTransactionId}) {
    final dateText = _dateCtrl.text.trim();
    final date = DateTime.tryParse(dateText);
    if (date == null) {
      _showError('التاريخ غير صالح');
      return null;
    }

    final lines = <PurchaseLineInput>[];
    for (final l in _lines) {
      final code = l.itemCodeCtrl.text.trim();
      final name = l.itemNameCtrl.text.trim();
      if (code.isEmpty && name.isEmpty) continue;
      lines.add(PurchaseLineInput(
        itemCode: code.isEmpty ? null : code,
        itemName: name.isEmpty ? null : name,
        unit: _orNull(l.unitCtrl),
        expiryDate: _orNull(l.expiryCtrl),
        specs: _orNull(l.specsCtrl),
        quantity: l.qty,
        freeQuantity: double.tryParse(l.freeQtyCtrl.text.trim()) ?? 0,
        unitPrice: l.price,
        lineDiscount: l.lineDiscount,
        barcode: _orNull(l.barcodeCtrl),
        newPrice: double.tryParse(l.newPriceCtrl.text.trim()),
        percentage: double.tryParse(l.percentageCtrl.text.trim()),
        notes: _orNull(l.notesCtrl),
        statement: _orNull(l.statementCtrl),
        details: _orNull(l.detailsCtrl),
      ));
    }
    if (lines.isEmpty) {
      _showError('أضف بندًا واحدًا على الأقل لحفظ الفاتورة');
      return null;
    }

    final invoiceText = _invoiceNoCtrl.text.trim();
    return PurchaseDraft(
      clientTransactionId: clientTransactionId,
      invoiceNumber: invoiceText.isEmpty ? null : invoiceText,
      occurredAt: date.toIso8601String(),
      paymentMethod: _paymentType.name,
      currencyCode:
          _currencyCtrl.text.trim().isEmpty ? '1' : _currencyCtrl.text.trim(),
      exchangeRate: double.tryParse(_exchangeCtrl.text.trim()),
      cashBox: _orNull(_cashBoxCtrl),
      supplierName: _orNull(_supplierCtrl),
      warehouse: _orNull(_warehouseCtrl),
      account: _orNull(_accountCtrl),
      classification: _orNull(_classificationCtrl),
      shipping: _orNull(_shippingCtrl),
      address: _orNull(_addressCtrl),
      department: _orNull(_departmentCtrl),
      costCenter: _orNull(_costCenterCtrl),
      region: _orNull(_regionCtrl),
      operationCode: _orNull(_operationCodeCtrl),
      attachments: _orNull(_attachmentsCtrl),
      statement: _orNull(_statementCtrl),
      expenses: _expensesValue,
      discount: _discountValue,
      expectedNetTotal: _netTotal,
      lines: lines,
    );
  }

  String? _orNull(TextEditingController c) {
    final t = c.text.trim();
    return t.isEmpty ? null : t;
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(backgroundColor: Colors.red.shade700, content: Text(message)),
    );
  }

  // ---------- بناء ----------
  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          // لا نُثبّت لونًا — يتبع ثيم البركة.
          title: const Text('فاتورة مشتريات'),
          bottom: TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: 'التفاصيل'),
              Tab(text: 'القيد المحاسبي'),
              Tab(text: 'تفاصيل إضافية'),
            ],
          ),
        ),
        body: Column(
          children: [
            _buildHeader(context),
            const Divider(height: 1),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildDetailsTab(context),
                  _buildJournalTab(context),
                  _buildExtraTab(context),
                ],
              ),
            ),
            _buildTotalsBar(context),
            _buildOptionsBar(context),
            _buildBottomToolbar(context),
          ],
        ),
      ),
    );
  }

  // ======================= رأس الفاتورة =======================
  Widget _buildHeader(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          _row([
            _field(
              'رقم الفاتورة',
              _invoiceNoCtrl,
              key: PurchaseInvoiceKeys.invoiceNo,
              hintText: 'تلقائي',
              flex: 2,
            ),
            _field(
              'التاريخ',
              _dateCtrl,
              key: PurchaseInvoiceKeys.date,
              flex: 2,
            ),
            _paymentTypeSelector(),
            _field(
              'العملة',
              _currencyCtrl,
              key: PurchaseInvoiceKeys.currency,
              flex: 1,
            ),
            if (_isForeignCurrency)
              _field(
                'س. التحويل',
                _exchangeCtrl,
                key: PurchaseInvoiceKeys.exchangeRate,
                flex: 1,
              ),
          ]),
          _row([
            _field('رقم المرجع', _referenceCtrl, flex: 2),
            _field('التصنيف', _classificationCtrl, flex: 2),
            _field('طريقة الشحن', _shippingCtrl, flex: 2),
            _field('رقم المخزن', _warehouseCtrl, flex: 1),
            _field('رقم الحساب', _accountCtrl, flex: 2),
          ]),
          _row([
            if (_paymentType == PaymentType.cash)
              _field(
                'رقم الصندوق',
                _cashBoxCtrl,
                key: PurchaseInvoiceKeys.cashBox,
                flex: 2,
              )
            else
              _field(
                'رقم المورد',
                _supplierCtrl,
                key: PurchaseInvoiceKeys.supplier,
                flex: 2,
              ),
            _field('المورد من', _supplierFromCtrl, flex: 2),
            _field('العنوان', _addressCtrl, flex: 3),
            _field('رقم القسم', _departmentCtrl, flex: 1),
          ]),
          _row([
            _field('المحصل', _collectorCtrl, flex: 2),
            _field('المندوب', _delegateCtrl, flex: 2),
            const Spacer(flex: 3),
          ]),
        ],
      ),
    );
  }

  Widget _row(List<Widget> children) => Row(children: children);

  Widget _field(
    String label,
    TextEditingController ctrl, {
    Key? key,
    String? hintText,
    int flex = 2,
    bool singleLine = true,
  }) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            Flexible(
              flex: 2,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: SizedBox(
                height: singleLine ? 28 : 44,
                child: TextField(
                  key: key,
                  controller: ctrl,
                  maxLines: singleLine ? 1 : 2,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: hintText,
                    hintStyle: const TextStyle(
                      fontSize: 11,
                      color: Colors.grey,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    border: const OutlineInputBorder(),
                    filled: true,
                    fillColor: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paymentTypeSelector() {
    return Expanded(
      flex: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            const SizedBox(
              width: 40,
              child: Text(
                'النوع',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              child: SegmentedButton<PaymentType>(
                key: PurchaseInvoiceKeys.paymentType,
                segments: const [
                  ButtonSegment(value: PaymentType.cash, label: Text('نقدًا')),
                  ButtonSegment(value: PaymentType.credit, label: Text('آجل')),
                  ButtonSegment(value: PaymentType.check, label: Text('شيك')),
                ],
                selected: {_paymentType},
                onSelectionChanged: (s) =>
                    setState(() => _paymentType = s.first),
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 11),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ======================= تفاصيل =======================
  Widget _buildDetailsTab(BuildContext context) {
    return Column(
      children: [
        Container(
          color: Colors.amber.shade50,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: const Row(
            children: [
              Icon(Icons.info_outline, size: 14, color: Colors.orange),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'حفظ محلي في SQLite — القيد المحاسبي وتحديث المخزون سيُربطان لاحقًا.',
                  style: TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _buildDetailsGrid(context)),
      ],
    );
  }

  // TODO(grid): استبدل هذه الدالة بنداء AlBarakaExcelGrid بعد فحص واجهته.
  // الشبكة التالية بديل محلي مطابق للوصف، تستخدم 19 عمودًا + حذف.
  Widget _buildDetailsGrid(BuildContext context) {
    const widths = <String, double>{
      'ID': 40,
      'رقم الصنف': 70,
      'اسم الصنف': 160,
      'الوحدة': 60,
      'تاريخ الانتهاء': 90,
      'المواصفات': 110,
      'الكمية': 60,
      'كمية مجانية': 60,
      'القيمة': 70,
      'الخصم السطري': 75,
      'الإجمالي': 85,
      'الباركود': 90,
      'السعر الجديد': 80,
      'الرصيد': 60,
      'تكلفة الوحدة': 80,
      'ملاحظات': 110,
      'البيان': 110,
      'التفاصيل': 110,
      'النسبة': 60,
    };
    final totalWidth = widths.values.fold<double>(0, (a, b) => a + b) + 60;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: totalWidth,
        child: Column(
          children: [
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  for (final e in widths.entries)
                    _readonlyCell(
                      width: e.value,
                      color: const Color(0xFFCCCCFF),
                      child: Text(
                        e.key,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  _readonlyCell(
                    width: 60,
                    color: const Color(0xFFCCCCFF),
                    child: const Text(
                      'حذف',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (int i = 0; i < _lines.length; i++)
                      _buildLineRow(i, widths),
                    _buildAddRow(totalWidth),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLineRow(int i, Map<String, double> w) {
    final l = _lines[i];
    // ValueKey(line.id) يُبقي هوية السطر مستقرة عند إعادة ترتيب/إزالة الأسطر.
    return SizedBox(
      key: ValueKey<Key>(l.id),
      height: 32,
      child: Row(
        children: [
          _readonlyCell(
            width: w['ID']!,
            child: Text('${i + 1}', style: const TextStyle(fontSize: 11)),
          ),
          _editCell(
            w['رقم الصنف']!,
            l.itemCodeCtrl,
            key: i == 0 ? PurchaseInvoiceKeys.firstLineItemCode : null,
          ),
          _readonlyCell(
            width: w['اسم الصنف']!,
            child: Text(
              l.itemNameCtrl.text,
              style: const TextStyle(fontSize: 11),
            ),
          ),
          _readonlyCell(
            width: w['الوحدة']!,
            child: Text(l.unitCtrl.text, style: const TextStyle(fontSize: 11)),
          ),
          _editCell(w['تاريخ الانتهاء']!, l.expiryCtrl),
          _editCell(w['المواصفات']!, l.specsCtrl),
          _editCell(
            w['الكمية']!,
            l.qtyCtrl,
            numeric: true,
            key: i == 0 ? PurchaseInvoiceKeys.firstLineQty : null,
          ),
          _editCell(w['كمية مجانية']!, l.freeQtyCtrl, numeric: true),
          _editCell(
            w['القيمة']!,
            l.priceCtrl,
            numeric: true,
            key: i == 0 ? PurchaseInvoiceKeys.firstLinePrice : null,
          ),
          _editCell(
            w['الخصم السطري']!,
            l.lineDiscountCtrl,
            numeric: true,
            key: i == 0 ? PurchaseInvoiceKeys.firstLineDiscount : null,
          ),
          _readonlyCell(
            width: w['الإجمالي']!,
            child: Text(
              l.total.toStringAsFixed(2),
              key: i == 0 ? PurchaseInvoiceKeys.firstLineTotal : null,
              style: const TextStyle(fontSize: 11),
            ),
          ),
          _editCell(w['الباركود']!, l.barcodeCtrl),
          _editCell(w['السعر الجديد']!, l.newPriceCtrl, numeric: true),
          _readonlyCell(
            width: w['الرصيد']!,
            child: const Text('0', style: TextStyle(fontSize: 11)),
          ),
          _readonlyCell(
            width: w['تكلفة الوحدة']!,
            child: const Text('0', style: TextStyle(fontSize: 11)),
          ),
          _editCell(w['ملاحظات']!, l.notesCtrl),
          _editCell(w['البيان']!, l.statementCtrl),
          _editCell(w['التفاصيل']!, l.detailsCtrl),
          _editCell(w['النسبة']!, l.percentageCtrl, numeric: true),
          SizedBox(
            width: 60,
            height: 32,
            child: IconButton(
              icon: const Icon(
                Icons.remove_circle,
                size: 16,
                color: Colors.red,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => _removeLine(i),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddRow(double totalWidth) {
    return SizedBox(
      height: 32,
      child: SizedBox(
        width: totalWidth,
        child: TextButton.icon(
          onPressed: _addLine,
          icon: const Icon(Icons.add, size: 16),
          label: const Text('إضافة سطر', style: TextStyle(fontSize: 11)),
        ),
      ),
    );
  }

  Widget _readonlyCell({
    required double width,
    required Widget child,
    Color color = const Color(0xFFFFFFCC),
  }) {
    return Container(
      width: width,
      height: 32,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: color,
        border: Border(
          right: BorderSide(color: Colors.grey.shade400),
          bottom: BorderSide(color: Colors.grey.shade400),
        ),
      ),
      child: child,
    );
  }

  Widget _editCell(
    double width,
    TextEditingController ctrl, {
    Key? key,
    bool numeric = false,
  }) {
    return Container(
      width: width,
      height: 32,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          right: BorderSide(color: Colors.grey.shade400),
          bottom: BorderSide(color: Colors.grey.shade400),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextField(
        key: key,
        controller: ctrl,
        textAlign: numeric ? TextAlign.center : TextAlign.start,
        keyboardType: numeric ? TextInputType.number : TextInputType.text,
        style: const TextStyle(fontSize: 11),
        decoration: const InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
        ),
        onChanged: (_) => _recalc(),
      ),
    );
  }

  // ======================= تبويبات أخرى =======================
  Widget _buildJournalTab(BuildContext context) {
    return _emptyTab(
      context,
      icon: Icons.account_balance,
      text: 'القيد المحاسبي الآلي سيُولّد بعد ربط مخطط المشتريات.',
    );
  }

  Widget _buildExtraTab(BuildContext context) {
    return _emptyTab(
      context,
      icon: Icons.tune,
      text:
          'تفاصيل إضافية (اختيارية) — تُربط ببيانات الموردين والأصناف لاحقًا.',
    );
  }

  Widget _emptyTab(
    BuildContext context, {
    required IconData icon,
    required String text,
  }) {
    return Center(
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          border: Border.all(color: Colors.grey.shade400),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: Colors.grey),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  // ======================= التذييل =======================
  Widget _buildTotalsBar(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Column(
        children: [
          Row(
            children: [
              _readonlyTotal(
                'الإجمالي',
                _subtotal.toStringAsFixed(2),
                valueKey: PurchaseInvoiceKeys.subtotalValue,
              ),
              _editableTotal(
                'الأعباء',
                _expensesCtrl,
                fieldKey: PurchaseInvoiceKeys.expensesField,
              ),
              _editableTotal(
                'التخفيض',
                _discountCtrl,
                fieldKey: PurchaseInvoiceKeys.discountField,
              ),
              _readonlyTotal(
                'صافي الفاتورة',
                _netTotal.toStringAsFixed(2),
                valueKey: PurchaseInvoiceKeys.netTotalValue,
                highlight: true,
              ),
            ],
          ),
          const SizedBox(height: 4),
          _row([
            _field('رقم المركز', _costCenterCtrl, flex: 2),
            _field('رقم المنطقة', _regionCtrl, flex: 2),
            _field('رمز العملية', _operationCodeCtrl, flex: 2),
            _field('عدد المرفقات', _attachmentsCtrl, flex: 2),
          ]),
          const SizedBox(height: 4),
          _row([_field('البيان الرئيسي', _statementCtrl, singleLine: false)]),
        ],
      ),
    );
  }

  Widget _readonlyTotal(
    String label,
    String value, {
    Key? valueKey,
    bool highlight = false,
  }) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Container(
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: highlight
                      ? Colors.green.shade50
                      : const Color(0xFFFFFFCC),
                  border: Border.all(color: Colors.grey.shade400),
                ),
                child: Text(
                  value,
                  key: valueKey,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: highlight ? Colors.green.shade800 : Colors.black,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _editableTotal(
    String label,
    TextEditingController ctrl, {
    Key? fieldKey,
  }) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: SizedBox(
                height: 26,
                child: TextField(
                  key: fieldKey,
                  controller: ctrl,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: Colors.white,
                  ),
                  onChanged: (_) => _recalc(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ======================= الخيارات =======================
  Widget _buildOptionsBar(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainer,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Wrap(
        spacing: 16,
        runSpacing: 2,
        children: [
          _option(
            'تأثير المخزون تلقائي',
            _autoStock,
            (v) => setState(() => _autoStock = v),
          ),
          _option(
            'مرتبط بكميات إضافية',
            _linkedExtra,
            (v) => setState(() => _linkedExtra = v),
          ),
          _option(
            'طباعة عند الحفظ',
            _printOnSave,
            (v) => setState(() => _printOnSave = v),
          ),
          _option(
            'تجميع الكمية تلقائي',
            _autoGroupQty,
            (v) => setState(() => _autoGroupQty = v),
          ),
          _option(
            'تقرير جدولي',
            _tabularReport,
            (v) => setState(() => _tabularReport = v),
          ),
        ],
      ),
    );
  }

  Widget _option(String label, bool value, ValueChanged<bool> onChanged) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(
          value: value,
          onChanged: (v) => onChanged(v ?? false),
          visualDensity: VisualDensity.compact,
        ),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }

  // ======================= شريط سفلي =======================
  Widget _buildBottomToolbar(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          _toolbarBtn(Icons.note_add, 'جديد', _resetNew),
          _toolbarBtn(Icons.save, 'حفظ', _save),
          _toolbarBtn(
            Icons.print,
            'معاينة طباعة',
            () => _notYetWired('معاينة طباعة'),
          ),
          _toolbarBtn(Icons.search, 'بحث', () => _notYetWired('بحث')),
          _toolbarBtn(Icons.cancel, 'إلغاء', _resetNew),
          const Spacer(),
          _toolbarBtn(Icons.first_page, '', () {}),
          _toolbarBtn(Icons.chevron_right, '', () {}),
          _toolbarBtn(Icons.chevron_left, '', () {}),
          _toolbarBtn(Icons.last_page, '', () {}),
          _toolbarBtn(
            Icons.close,
            'خروج',
            () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _toolbarBtn(IconData icon, String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Colors.grey.shade500),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 3),
                Text(label, style: const TextStyle(fontSize: 11)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ======================= سطر الفاتورة =======================
class PurchaseLine {
  PurchaseLine._()
    : id = UniqueKey(),
      itemCodeCtrl = TextEditingController(),
      itemNameCtrl = TextEditingController(),
      unitCtrl = TextEditingController(),
      expiryCtrl = TextEditingController(),
      specsCtrl = TextEditingController(),
      qtyCtrl = TextEditingController(text: '1'),
      freeQtyCtrl = TextEditingController(text: '0'),
      priceCtrl = TextEditingController(text: '0'),
      lineDiscountCtrl = TextEditingController(text: '0'),
      barcodeCtrl = TextEditingController(),
      newPriceCtrl = TextEditingController(),
      notesCtrl = TextEditingController(),
      statementCtrl = TextEditingController(),
      detailsCtrl = TextEditingController(),
      percentageCtrl = TextEditingController();

  factory PurchaseLine.empty() => PurchaseLine._();

  final Key id;
  final TextEditingController itemCodeCtrl;
  final TextEditingController itemNameCtrl;
  final TextEditingController unitCtrl;
  final TextEditingController expiryCtrl;
  final TextEditingController specsCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController freeQtyCtrl;
  final TextEditingController priceCtrl;
  final TextEditingController lineDiscountCtrl;
  final TextEditingController barcodeCtrl;
  final TextEditingController newPriceCtrl;
  final TextEditingController notesCtrl;
  final TextEditingController statementCtrl;
  final TextEditingController detailsCtrl;
  final TextEditingController percentageCtrl;

  double get qty => double.tryParse(qtyCtrl.text.trim()) ?? 0;
  double get price => double.tryParse(priceCtrl.text.trim()) ?? 0;
  double get lineDiscount => double.tryParse(lineDiscountCtrl.text.trim()) ?? 0;
  double get total => (qty * price) - lineDiscount;

  void clear() {
    for (final c in <TextEditingController>[
      itemCodeCtrl,
      itemNameCtrl,
      unitCtrl,
      expiryCtrl,
      specsCtrl,
      qtyCtrl,
      freeQtyCtrl,
      priceCtrl,
      lineDiscountCtrl,
      barcodeCtrl,
      newPriceCtrl,
      notesCtrl,
      statementCtrl,
      detailsCtrl,
      percentageCtrl,
    ]) {
      c.clear();
    }
    qtyCtrl.text = '1';
    freeQtyCtrl.text = '0';
    priceCtrl.text = '0';
    lineDiscountCtrl.text = '0';
  }

  void dispose() {
    for (final c in <TextEditingController>[
      itemCodeCtrl,
      itemNameCtrl,
      unitCtrl,
      expiryCtrl,
      specsCtrl,
      qtyCtrl,
      freeQtyCtrl,
      priceCtrl,
      lineDiscountCtrl,
      barcodeCtrl,
      newPriceCtrl,
      notesCtrl,
      statementCtrl,
      detailsCtrl,
      percentageCtrl,
    ]) {
      c.dispose();
    }
  }
}
