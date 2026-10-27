import 'package:flutter/material.dart';

import '../../services/auth_service.dart';
import 'suppliers_repository.dart';

class SuppliersManageScreen extends StatefulWidget {
  /// للاختبار: يسمح بحقن مستودع بديل.
  final SuppliersRepository? repository;

  /// للاختبار: يسمح بحقن فاحص صلاحيات بديل.
  final bool Function(String)? permissionChecker;

  const SuppliersManageScreen({
    super.key,
    this.repository,
    this.permissionChecker,
  });

  @override
  State<SuppliersManageScreen> createState() => _SuppliersManageScreenState();
}

class _SuppliersManageScreenState extends State<SuppliersManageScreen> {
  late final SuppliersRepository _repo;

  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  int _currentTab = 0; // 0: جدول, 1: تفاصيل
  String? _selectedId;
  bool _isDirty = false;
  bool _suppressDirtyTracking = false;
  final _formKey = GlobalKey<FormState>();

  final TextEditingController _searchCtrl = TextEditingController();
  String _search = '';
  String _statusFilter = 'all';

  // الحقول
  final _supplierNumberCtrl = TextEditingController();
  final _identificationCodeCtrl = TextEditingController();
  final _sequenceNumberCtrl = TextEditingController();
  final _nameArCtrl = TextEditingController();
  final _nameEnCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _faxCtrl = TextEditingController();
  final _poBoxCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _categoryCtrl = TextEditingController();
  final _activityTypeCtrl = TextEditingController();
  final _branchIdCtrl = TextEditingController();
  final _regionCtrl = TextEditingController();
  final _extraField1Ctrl = TextEditingController();
  final _extraField2Ctrl = TextEditingController();
  final _extraField3Ctrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _accountGroupCodeCtrl = TextEditingController();
  final _accountNumberCtrl = TextEditingController();
  final _accountOpenedAtCtrl = TextEditingController();
  final _openingBalanceCtrl = TextEditingController(text: '0');
  final _currencyCodeCtrl = TextEditingController();
  final _paymentMethodCtrl = TextEditingController();
  final _shippingMethodCtrl = TextEditingController();
  final _creditLimitCtrl = TextEditingController(text: '0');

  bool _isActive = true;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? LocalSuppliersRepository();

    if (_canView) {
      _load();
    } else {
      _loading = false;
    }

    for (final c in _allControllers()) {
      c.addListener(_onFieldChanged);
    }
  }

  @override
  void dispose() {
    for (final c in _allControllers()) {
      c
        ..removeListener(_onFieldChanged)
        ..dispose();
    }
    _searchCtrl.dispose();
    super.dispose();
  }

  List<TextEditingController> _allControllers() => [
    _supplierNumberCtrl,
    _identificationCodeCtrl,
    _sequenceNumberCtrl,
    _nameArCtrl,
    _nameEnCtrl,
    _phoneCtrl,
    _faxCtrl,
    _poBoxCtrl,
    _emailCtrl,
    _addressCtrl,
    _categoryCtrl,
    _activityTypeCtrl,
    _branchIdCtrl,
    _regionCtrl,
    _extraField1Ctrl,
    _extraField2Ctrl,
    _extraField3Ctrl,
    _notesCtrl,
    _accountGroupCodeCtrl,
    _accountNumberCtrl,
    _accountOpenedAtCtrl,
    _openingBalanceCtrl,
    _currencyCodeCtrl,
    _paymentMethodCtrl,
    _shippingMethodCtrl,
    _creditLimitCtrl,
  ];

  void _onFieldChanged() {
    if (_suppressDirtyTracking) return;
    if (!_isDirty) setState(() => _isDirty = true);
  }

  // ───────── الصلاحيات ─────────
  bool _can(String slug) =>
      widget.permissionChecker?.call(slug) ?? AuthService.instance.has(slug);

  bool get _canView => _can('settings.suppliers.view');
  bool get _canCreate => _can('settings.suppliers.create');
  bool get _canEdit => _can('settings.suppliers.edit');
  bool get _canDeactivate => _can('settings.suppliers.delete');
  bool get _canSetCreditLimit => _can('settings.suppliers.set_credit_limit');

  bool get _canEditForm => _selectedId == null ? _canCreate : _canEdit;

  // ───────── البيانات ─────────
  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      List<Map<String, dynamic>> rows;
      if (_search.trim().isEmpty) {
        rows = await _repo.getAllSuppliers(includeInactive: true);
      } else {
        rows = await _repo.searchSuppliers(_search, onlyActive: false);
      }

      if (_statusFilter == 'active') {
        rows = rows.where((r) => (r['is_active'] as num?) == 1).toList();
      } else if (_statusFilter == 'inactive') {
        rows = rows.where((r) => (r['is_active'] as num?) == 0).toList();
      }

      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack('فشل تحميل الموردين: $e', isError: true);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  // ───────── إدارة التعديلات ─────────
  Future<bool> _confirmDiscard() async {
    if (!_isDirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديلات غير محفوظة'),
        content: const Text('هل تريد تجاهل التعديلات والانتقال؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('تجاهل'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _restoreForm();
      if (mounted) setState(() => _isDirty = false);
      return true;
    }
    return false;
  }

  Future<void> _restoreForm() async {
    if (_selectedId != null) {
      final fresh = await _repo.getSupplierById(_selectedId!);
      if (fresh != null) {
        _fillForm(fresh);
      } else {
        _clearForm();
      }
    } else {
      _clearForm();
    }
  }

  Future<void> _switchTab(int tab) async {
    if (_currentTab == tab) return;
    if (!await _confirmDiscard()) return;
    setState(() => _currentTab = tab);
  }

  Future<void> _selectSupplier(Map<String, dynamic> s) async {
    if (!await _confirmDiscard()) return;
    _fillForm(s);
    setState(() {
      _currentTab = 1;
      _selectedId = s['id'] as String?;
      _isDirty = false;
    });
  }

  Future<void> _newSupplier() async {
    if (!_canCreate) {
      _snack('لا تملك صلاحية إضافة مورد', isError: true);
      return;
    }
    if (!await _confirmDiscard()) return;
    _clearForm();
    setState(() {
      _currentTab = 1;
      _selectedId = null;
      _isDirty = false;
    });
  }

  void _fillForm(Map<String, dynamic> s) {
    _suppressDirtyTracking = true;
    try {
      _supplierNumberCtrl.text = (s['supplier_number'] as String?) ?? '';
      _identificationCodeCtrl.text =
          (s['identification_code'] as String?) ?? '';
      _sequenceNumberCtrl.text = (s['sequence_number'] as String?) ?? '';
      _nameArCtrl.text = (s['name_ar'] as String?) ?? '';
      _nameEnCtrl.text = (s['name_en'] as String?) ?? '';
      _phoneCtrl.text = (s['phone'] as String?) ?? '';
      _faxCtrl.text = (s['fax'] as String?) ?? '';
      _poBoxCtrl.text = (s['po_box'] as String?) ?? '';
      _emailCtrl.text = (s['email'] as String?) ?? '';
      _addressCtrl.text = (s['address'] as String?) ?? '';
      _categoryCtrl.text = (s['category'] as String?) ?? '';
      _activityTypeCtrl.text = (s['activity_type'] as String?) ?? '';
      _branchIdCtrl.text = (s['branch_id'] as String?) ?? '';
      _regionCtrl.text = (s['region'] as String?) ?? '';
      _extraField1Ctrl.text = (s['extra_field_1'] as String?) ?? '';
      _extraField2Ctrl.text = (s['extra_field_2'] as String?) ?? '';
      _extraField3Ctrl.text = (s['extra_field_3'] as String?) ?? '';
      _notesCtrl.text = (s['notes'] as String?) ?? '';
      _accountGroupCodeCtrl.text = (s['account_group_code'] as String?) ?? '';
      _accountNumberCtrl.text = (s['account_number'] as String?) ?? '';
      _accountOpenedAtCtrl.text = (s['account_opened_at'] as String?) ?? '';
      _openingBalanceCtrl.text =
          (s['opening_balance'] as num?)?.toString() ?? '0';
      _currencyCodeCtrl.text = (s['currency_code'] as String?) ?? '';
      _paymentMethodCtrl.text = (s['payment_method'] as String?) ?? '';
      _shippingMethodCtrl.text = (s['shipping_method'] as String?) ?? '';
      _creditLimitCtrl.text = (s['credit_limit'] as num?)?.toString() ?? '0';
    } finally {
      _suppressDirtyTracking = false;
    }
    _isActive = (s['is_active'] as num?) == 1;
  }

  void _clearForm() {
    _suppressDirtyTracking = true;
    try {
      for (final c in _allControllers()) {
        c.clear();
      }
      _openingBalanceCtrl.text = '0';
      _creditLimitCtrl.text = '0';
    } finally {
      _suppressDirtyTracking = false;
    }
    _isActive = true;
    _selectedId = null;
  }

  // ───────── الحفظ ─────────
  Future<void> _save() async {
    if (!_canEditForm) {
      _snack('لا تملك صلاحية الحفظ', isError: true);
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    try {
      final payload = _buildPayload();
      if (_selectedId == null) {
        final newId = await _repo.insertSupplierLocal(payload);
        setState(() => _selectedId = newId);
      } else {
        await _repo.updateSupplierLocal(_selectedId!, payload);
      }
      _snack('تم الحفظ بنجاح');
      await _load();
      await _restoreForm();
      if (mounted) {
        setState(() => _isDirty = false);
      }
    } catch (e) {
      _snack('فشل الحفظ: $e', isError: true);
    }
  }

  Map<String, dynamic> _buildPayload() {
    return {
      'supplier_number': _supplierNumberCtrl.text.trim(),
      'identification_code': _identificationCodeCtrl.text.trim(),
      'sequence_number': _sequenceNumberCtrl.text.trim(),
      'name_ar': _nameArCtrl.text.trim(),
      'name_en': _nameEnCtrl.text.trim(),
      'phone': _phoneCtrl.text.trim(),
      'fax': _faxCtrl.text.trim(),
      'po_box': _poBoxCtrl.text.trim(),
      'email': _emailCtrl.text.trim(),
      'address': _addressCtrl.text.trim(),
      'category': _categoryCtrl.text.trim(),
      'activity_type': _activityTypeCtrl.text.trim(),
      'branch_id': _branchIdCtrl.text.trim(),
      'region': _regionCtrl.text.trim(),
      'extra_field_1': _extraField1Ctrl.text.trim(),
      'extra_field_2': _extraField2Ctrl.text.trim(),
      'extra_field_3': _extraField3Ctrl.text.trim(),
      'notes': _notesCtrl.text.trim(),
      'account_group_code': _accountGroupCodeCtrl.text.trim(),
      'account_number': _accountNumberCtrl.text.trim(),
      'account_opened_at': _accountOpenedAtCtrl.text.trim(),
      'opening_balance': double.parse(_openingBalanceCtrl.text.trim()),
      'currency_code': _currencyCodeCtrl.text.trim(),
      'payment_method': _paymentMethodCtrl.text.trim(),
      'shipping_method': _shippingMethodCtrl.text.trim(),
      'is_active': _isActive,
      if (_canSetCreditLimit)
        'credit_limit': double.parse(_creditLimitCtrl.text.trim()),
    };
  }

  // ───────── تغيير الحالة ─────────
  Future<void> _toggleActive() async {
    if (_selectedId == null) {
      if (!_canCreate) {
        _snack('لا تملك صلاحية تغيير حالة مورد جديد', isError: true);
        return;
      }
      setState(() {
        _isActive = !_isActive;
        _isDirty = true;
      });
      return;
    }

    if (!_canDeactivate) {
      _snack('لا تملك صلاحية تغيير الحالة', isError: true);
      return;
    }
    if (_isDirty) {
      _snack('يرجى حفظ التعديلات أو تجاهلها أولاً.', isError: true);
      return;
    }

    final currentlyActive = _isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(currentlyActive ? 'إيقاف التعامل؟' : 'إعادة التنشيط؟'),
        content: Text(
          '"${_nameArCtrl.text}" — ${currentlyActive ? 'سيُوقف' : 'سيُنشَّط'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: currentlyActive ? Colors.red : Colors.green,
            ),
            child: Text(currentlyActive ? 'إيقاف' : 'تنشيط'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      if (currentlyActive) {
        await _repo.deactivateSupplier(_selectedId!);
      } else {
        await _repo.reactivateSupplier(_selectedId!);
      }
      _snack(currentlyActive ? 'تم إيقاف المورد' : 'تم تنشيط المورد');
      await _load();
      await _restoreForm();
      if (mounted) {
        setState(() => _isDirty = false);
      }
    } catch (e) {
      _snack('فشل العملية: $e', isError: true);
    }
  }

  // ───────── البناء ─────────
  @override
  Widget build(BuildContext context) {
    if (!_canView) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('بيانات الموردين')),
          body: const Center(child: Text('لا تملك صلاحية عرض بيانات الموردين')),
        ),
      );
    }
    return Directionality(
      textDirection: TextDirection.rtl,
      child: PopScope(
        canPop: !_isDirty,
        onPopInvokedWithResult: (didPop, _) async {
          if (!didPop && _isDirty) {
            final leave = await _confirmDiscard();
            if (leave && context.mounted) Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('بيانات الموردين'),
            actions: [
              if (_canCreate && _currentTab == 0)
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'إضافة مورد',
                  onPressed: _newSupplier,
                ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'تحديث',
                onPressed: _load,
              ),
            ],
          ),
          body: Column(
            children: [
              _buildTabSelector(),
              const Divider(height: 1),
              Expanded(
                child: _currentTab == 0
                    ? _buildTableView()
                    : _buildDetailsView(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTabSelector() {
    return Row(
      children: [
        _tabButton(0, Icons.table_chart, 'جدول البيانات'),
        _tabButton(1, Icons.edit_note, 'التفاصيل'),
      ],
    );
  }

  Widget _tabButton(int index, IconData icon, String label) {
    final selected = _currentTab == index;
    final color = Theme.of(context).colorScheme.primary;
    return Expanded(
      child: InkWell(
        onTap: () => _switchTab(index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.08) : null,
            border: Border(
              bottom: BorderSide(
                color: selected ? color : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: selected ? color : Colors.grey),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: selected ? color : Colors.grey,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTableView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'all', label: Text('الكل')),
                  ButtonSegment(value: 'active', label: Text('نشط')),
                  ButtonSegment(value: 'inactive', label: Text('موقوف')),
                ],
                selected: {_statusFilter},
                onSelectionChanged: (s) {
                  setState(() => _statusFilter = s.first);
                  _load();
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'بحث بالاسم/الرقم/الهاتف/الرمز',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _search.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _search = '');
                              _load();
                            },
                          )
                        : null,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) {
                    setState(() => _search = v);
                    _load();
                  },
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _rows.isEmpty
              ? const Center(child: Text('لا يوجد موردون بهذا الفلتر'))
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SingleChildScrollView(
                    child: DataTable(
                      headingRowHeight: 36,
                      dataRowMinHeight: 32,
                      dataRowMaxHeight: 40,
                      horizontalMargin: 12,
                      columnSpacing: 12,
                      columns: const [
                        DataColumn(
                          label: Text(
                            'رقم المورد',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        DataColumn(
                          label: Text('الرمز', style: TextStyle(fontSize: 12)),
                        ),
                        DataColumn(
                          label: Text('الاسم', style: TextStyle(fontSize: 12)),
                        ),
                        DataColumn(
                          label: Text('الهاتف', style: TextStyle(fontSize: 12)),
                        ),
                        DataColumn(
                          label: Text('الحالة', style: TextStyle(fontSize: 12)),
                        ),
                        DataColumn(
                          label: Text('إجراء', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                      rows: _rows.map((s) {
                        final active = (s['is_active'] as num?) == 1;
                        return DataRow(
                          selected: s['id'] == _selectedId,
                          onSelectChanged: (_) => _selectSupplier(s),
                          cells: [
                            DataCell(
                              Text(
                                (s['supplier_number'] as String?) ?? '-',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            DataCell(
                              Text(
                                (s['identification_code'] as String?) ?? '-',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            DataCell(
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 200,
                                ),
                                child: Text(
                                  (s['name_ar'] as String?) ?? '-',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            DataCell(
                              Text(
                                (s['phone'] as String?) ?? '-',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            DataCell(
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: (active ? Colors.green : Colors.grey)
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  active ? 'نشط' : 'موقوف',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: active ? Colors.green : Colors.grey,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            DataCell(
                              IconButton(
                                icon: const Icon(
                                  Icons.edit,
                                  size: 18,
                                  color: Colors.blue,
                                ),
                                tooltip: 'تعديل',
                                onPressed: _canEdit
                                    ? () => _selectSupplier(s)
                                    : null,
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildDetailsView() {
    return Form(
      key: _formKey,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionHeader('البيانات الشخصية'),
                  Row(
                    children: [
                      _f('رقم المورد', _supplierNumberCtrl, required: true),
                      const SizedBox(width: 8),
                      _f('رمز التعريف', _identificationCodeCtrl),
                      const SizedBox(width: 8),
                      _f('رقم التسلسل', _sequenceNumberCtrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _fBlock('اسم المورد', _nameArCtrl, required: true),
                  const SizedBox(height: 8),
                  _fBlock('الإسم الأجنبي', _nameEnCtrl),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _f(
                        'رقم الهاتف',
                        _phoneCtrl,
                        keyboard: TextInputType.phone,
                      ),
                      const SizedBox(width: 8),
                      _f('رقم الفاكس', _faxCtrl),
                      const SizedBox(width: 8),
                      _f('ص.ب', _poBoxCtrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _fBlock(
                    'البريد الإلكتروني',
                    _emailCtrl,
                    keyboard: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 8),
                  _fBlock('العنوان', _addressCtrl, maxLines: 2),

                  const SizedBox(height: 16),
                  _sectionHeader('التصنيف'),
                  Row(
                    children: [
                      _f('التصنيف', _categoryCtrl),
                      const SizedBox(width: 8),
                      _f('نوع النشاط', _activityTypeCtrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _f('رقم الفرع', _branchIdCtrl),
                      const SizedBox(width: 8),
                      _f('اضافى 1', _extraField1Ctrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _f('اضافى 2', _extraField2Ctrl),
                      const SizedBox(width: 8),
                      _f('اضافى 3', _extraField3Ctrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _fBlock('المنطقة', _regionCtrl),
                  const SizedBox(height: 8),
                  _fBlock('ملاحظات', _notesCtrl, maxLines: 2),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'إيقاف التعامل',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    value: !_isActive,
                    onChanged:
                        ((_selectedId == null && _canCreate) ||
                            (_selectedId != null && _canDeactivate))
                        ? (_) => _toggleActive()
                        : null,
                    controlAffinity: ListTileControlAffinity.leading,
                  ),

                  const SizedBox(height: 16),
                  _sectionHeader('الحسابات'),
                  Row(
                    children: [
                      _f('المجموعة', _accountGroupCodeCtrl),
                      const SizedBox(width: 8),
                      _f('الحساب', _accountNumberCtrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _f('تاريخ فتح الحساب', _accountOpenedAtCtrl),
                      const SizedBox(width: 8),
                      _f(
                        'الرصيد الإفتتاحي',
                        _openingBalanceCtrl,
                        isNumber: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _f('العملة', _currencyCodeCtrl),
                      const SizedBox(width: 8),
                      _f('طريقة الشحن', _shippingMethodCtrl),
                      const SizedBox(width: 8),
                      _f('طريقة الدفع', _paymentMethodCtrl),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _f(
                        'حد الائتمان',
                        _creditLimitCtrl,
                        isNumber: true,
                        readOnly: !_canSetCreditLimit,
                      ),
                      const SizedBox(width: 8),
                      const Spacer(),
                    ],
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _snack('ميزة ربط الأصناف ستتوفر في المراحل القادمة'),
                    icon: const Icon(Icons.link),
                    label: const Text('ربط بالأصناف (قريباً)'),
                  ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => _switchTab(0),
                  child: const Text('رجوع'),
                ),
                Row(
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('تفريغ النموذج'),
                      onPressed: _canEditForm
                          ? () async {
                              if (!await _confirmDiscard()) return;
                              _clearForm();
                              setState(() => _isDirty = false);
                            }
                          : null,
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      icon: const Icon(Icons.save),
                      onPressed: _canEditForm ? _save : null,
                      label: Text(_selectedId == null ? 'حفظ' : 'تحديث'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 13,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _f(
    String label,
    TextEditingController c, {
    bool required = false,
    TextInputType? keyboard,
    bool isNumber = false,
    bool readOnly = false,
  }) {
    return Expanded(
      child: TextFormField(
        controller: c,
        readOnly: !_canEditForm || readOnly,
        decoration: InputDecoration(
          labelText: label + (required ? ' *' : ''),
          border: const OutlineInputBorder(),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 12,
          ),
          filled: (!_canEditForm || readOnly),
          fillColor: (!_canEditForm || readOnly) ? Colors.grey.shade100 : null,
        ),
        keyboardType: keyboard,
        validator: (v) {
          if (required && (v == null || v.trim().isEmpty)) return 'مطلوب';
          if (isNumber) {
            if (v == null || v.trim().isEmpty) return 'مطلوب';
            final parsed = double.tryParse(v.trim());
            if (parsed == null || parsed.isNaN || parsed.isInfinite) {
              return 'رقم غير صالح';
            }
          }
          return null;
        },
      ),
    );
  }

  Widget _fBlock(
    String label,
    TextEditingController c, {
    bool required = false,
    int maxLines = 1,
    TextInputType? keyboard,
  }) {
    return TextFormField(
      controller: c,
      readOnly: !_canEditForm,
      decoration: InputDecoration(
        labelText: label + (required ? ' *' : ''),
        border: const OutlineInputBorder(),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        filled: !_canEditForm,
        fillColor: !_canEditForm ? Colors.grey.shade100 : null,
      ),
      maxLines: maxLines,
      keyboardType: keyboard,
      validator: required
          ? (v) => (v == null || v.trim().isEmpty) ? 'مطلوب' : null
          : null,
    );
  }
}
