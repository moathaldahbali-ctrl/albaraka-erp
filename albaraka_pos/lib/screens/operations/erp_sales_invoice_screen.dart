import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:graphql_flutter/graphql_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../db/local_db.dart';
import '../../services/auth_service.dart';
import '../../services/graphql_client_service.dart';
import '../../services/sales_invoice_repository.dart';

/// Initial ERP sales invoice screen. Separate from POS; posting effects remain staged.
class ErpSalesInvoiceScreen extends StatefulWidget {
  const ErpSalesInvoiceScreen({super.key});

  @override
  State<ErpSalesInvoiceScreen> createState() => _ErpSalesInvoiceScreenState();
}

class _ErpSalesInvoiceScreenState extends State<ErpSalesInvoiceScreen> {
  final _uuid = const Uuid();
  late String _clientTransactionId;
  bool _saving = false;
  String? _customerId;
  List<Map<String, dynamic>> _customers = [];
  String? _warehouseId;
  String? _warehouseBranchId;
  List<Map<String, dynamic>> _warehouses = [];
  bool _loadingWarehouses = false;

  late final TextEditingController _date = TextEditingController(
    text: _today(),
  );
  final _reference = TextEditingController();
  final _currency = TextEditingController(text: '1');
  final _exchangeRate = TextEditingController(text: '1');
  final _cashBox = TextEditingController();
  final _customer = TextEditingController();
  final _customerAccount = TextEditingController();
  final _warehouse = TextEditingController();
  final _classification = TextEditingController();
  final _shipping = TextEditingController();
  final _address = TextEditingController();
  final _department = TextEditingController();
  final _costCenter = TextEditingController();
  final _region = TextEditingController();
  final _operationCode = TextEditingController();
  final _attachments = TextEditingController(text: '0');
  final _collector = TextEditingController();
  final _salesperson = TextEditingController();
  final _statement = TextEditingController();
  final _expenses = TextEditingController(text: '0');
  final _discount = TextEditingController(text: '0');
  final _paidAmount = TextEditingController(text: '0');

  String _paymentMethod = 'cash';
  final List<_SalesLineEditor> _lines = [_SalesLineEditor()];
  final List<_SalesLineEditor> _trash = [];
  int? _activeLineIndex;

  static String _today() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  double _number(TextEditingController c) =>
      double.tryParse(c.text.trim()) ?? 0;

  double get _grossSubtotal => SalesInvoiceDraft.roundMoney(
    _lines.fold(0.0, (sum, line) => sum + line.grossTotal),
  );
  double get _lineDiscounts => SalesInvoiceDraft.roundMoney(
    _lines.fold(
      0.0,
      (sum, line) => sum + SalesInvoiceDraft.roundMoney(line.lineDiscountValue),
    ),
  );
  double get _netTotal => SalesInvoiceDraft.roundMoney(
    _grossSubtotal -
        _lineDiscounts +
        SalesInvoiceDraft.roundMoney(_number(_expenses)) -
        SalesInvoiceDraft.roundMoney(_number(_discount)),
  );

  double? get _totalInBaseCurrency {
    final rate = double.tryParse(_exchangeRate.text.trim());
    if (rate == null || !rate.isFinite || rate <= 0) return null;
    return SalesInvoiceDraft.roundMoney(_netTotal * rate);
  }

  @override
  void initState() {
    super.initState();
    _clientTransactionId = _uuid.v4();
    _loadCustomers();
    _loadWarehouses();
  }

  Future<void> _loadCustomers() async {
    try {
      final customers = await LocalDatabase.instance.getCustomers();
      if (!mounted) return;
      setState(() => _customers = customers);
    } catch (error) {
      debugPrint('ERP sales invoice: customer load failed: $error');
    }
  }

  Future<void> _loadWarehouses() async {
    if (mounted) setState(() => _loadingWarehouses = true);
    try {
      final db = await LocalDatabase.instance.database;
      final repository = SalesInvoiceRepository(db);
      final auth = AuthService.instance;
      final sessionUserId = auth.currentSession?.userId ?? auth.username;
      final cachedUserId =
          sessionUserId ?? await LocalDatabase.instance.getCurrentUserId();
      final scopeUserId = cachedUserId?.trim();

      if (scopeUserId != null && scopeUserId.isNotEmpty) {
        final cached = await repository.getCachedWarehouses(
          scopeUserId: scopeUserId,
        );
        if (!mounted) return;
        setState(() => _warehouses = cached);
      }

      // Never issue a warehouse query without a valid current session.
      if (!auth.hasActiveSession ||
          scopeUserId == null ||
          scopeUserId.isEmpty) {
        return;
      }
      final sessionVersion = auth.sessionVersion.value;
      final result = await GraphQLClientService.instance.client.query(
        QueryOptions(
          document: gql(r'''
            query ERPInvoiceWarehouses {
              warehouses { id branch_id code name }
            }
          '''),
          fetchPolicy: FetchPolicy.networkOnly,
        ),
      );

      if (!mounted ||
          !auth.hasActiveSession ||
          auth.sessionVersion.value != sessionVersion) {
        return;
      }
      if (result.hasException) {
        debugPrint('ERP invoice warehouses query failed: ${result.exception}');
        return; // Preserve the previous user-scoped cache for offline use.
      }
      final rawWarehouses = result.data?['warehouses'];
      if (rawWarehouses is! List) {
        debugPrint('ERP invoice warehouses query returned no list.');
        return;
      }
      final rows = rawWarehouses
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);
      await repository.cacheWarehouses(
        scopeUserId: scopeUserId,
        warehouses: rows,
      );

      if (!mounted || auth.sessionVersion.value != sessionVersion) return;
      final refreshed = await repository.getCachedWarehouses(
        scopeUserId: scopeUserId,
      );
      if (!mounted || auth.sessionVersion.value != sessionVersion) return;
      setState(() {
        _warehouses = refreshed;
        if (_warehouseId != null) {
          final matches = refreshed.where((w) => w['id'] == _warehouseId);
          if (matches.isEmpty) {
            _warehouseId = null;
            _warehouseBranchId = null;
            _warehouse.clear();
          } else {
            final selected = matches.first;
            _warehouseBranchId = selected['branch_id']?.toString();
            _warehouse.text = (selected['name'] ?? '').toString();
          }
        }
      });
    } catch (error) {
      debugPrint('ERP invoice warehouse load failed: $error');
    } finally {
      if (mounted) setState(() => _loadingWarehouses = false);
    }
  }

  Future<void> _chooseWarehouse() async {
    if (_warehouses.isEmpty) {
      _showMessage(
        'لا توجد مخازن متاحة محفوظة لهذا المستخدم. اتصل بالنظام بحساب مخوّل ثم أعد فتح الفاتورة.',
      );
      return;
    }

    final searchController = TextEditingController();
    Map<String, dynamic>? selected;
    try {
      selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final query = searchController.text.trim().toLowerCase();
            final filtered = _warehouses
                .where((warehouse) {
                  final name = (warehouse['name'] ?? '')
                      .toString()
                      .toLowerCase();
                  final code = (warehouse['code'] ?? '')
                      .toString()
                      .toLowerCase();
                  return query.isEmpty ||
                      name.contains(query) ||
                      code.contains(query);
                })
                .toList(growable: false);
            final colors = Theme.of(dialogContext).colorScheme;

            return AlertDialog(
              title: const Text('اختيار المخزن'),
              content: SizedBox(
                width: 500,
                height: 400,
                child: Column(
                  children: [
                    TextField(
                      controller: searchController,
                      autofocus: true,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'بحث باسم المخزن أو رمزه',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(child: Text('لا توجد نتائج'))
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                color: colors.outlineVariant,
                              ),
                              itemBuilder: (_, index) {
                                final warehouse = filtered[index];
                                return ListTile(
                                  selectedTileColor: colors.primaryContainer,
                                  leading: Icon(
                                    Icons.warehouse_outlined,
                                    color: colors.primary,
                                  ),
                                  title: Text(
                                    (warehouse['name'] ?? '').toString(),
                                  ),
                                  subtitle: Text(
                                    (warehouse['code'] ?? '').toString(),
                                  ),
                                  onTap: () =>
                                      Navigator.of(dialogContext)
                                          .pop(warehouse),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('إلغاء'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      searchController.dispose();
    }

    if (selected == null || !mounted) return;
    final id = selected['id']?.toString().trim() ?? '';
    final branchId = selected['branch_id']?.toString().trim() ?? '';
    if (id.isEmpty || branchId.isEmpty) {
      _showMessage('بيانات المخزن المحدد غير مكتملة؛ لم يتم اختياره.');
      return;
    }
    setState(() {
      _warehouseId = id;
      _warehouseBranchId = branchId;
      _warehouse.text = (selected!['name'] ?? '').toString();
    });
  }

  Future<void> _chooseCustomer() async {
    if (_customers.isEmpty) {
      _showMessage(
        '\u0644\u0627 \u064a\u0648\u062c\u062f \u0639\u0645\u0644\u0627\u0621 \u0646\u0634\u0637\u0648\u0646 \u0645\u062d\u0645\u0651\u0644\u0648\u0646.',
      );
      return;
    }

    final searchController = TextEditingController();
    Map<String, dynamic>? selected;
    try {
      selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final query = searchController.text.trim().toLowerCase();
            final filtered = _customers
                .where((customer) {
                  final name = (customer['name'] ?? '')
                      .toString()
                      .toLowerCase();
                  final code = (customer['code'] ?? '')
                      .toString()
                      .toLowerCase();
                  final phone = (customer['phone'] ?? '')
                      .toString()
                      .toLowerCase();
                  final account = (customer['account_number'] ?? '')
                      .toString()
                      .toLowerCase();
                  return query.isEmpty ||
                      name.contains(query) ||
                      code.contains(query) ||
                      phone.contains(query) ||
                      account.contains(query);
                })
                .toList(growable: false);
            final colors = Theme.of(dialogContext).colorScheme;

            return AlertDialog(
              title: const Text(
                '\u0627\u062e\u062a\u064a\u0627\u0631 \u0639\u0645\u064a\u0644',
              ),
              content: SizedBox(
                width: 520,
                height: 420,
                child: Column(
                  children: [
                    TextField(
                      controller: searchController,
                      autofocus: true,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: InputDecoration(
                        labelText: '\u0627\u0628\u062d\u062b \u0628\u0627\u0644\u0627\u0633\u0645 \u0623\u0648 \u0627\u0644\u0643\u0648\u062f \u0623\u0648 \u0627\u0644\u0647\u0627\u062a\u0641',
                        prefixIcon: const Icon(Icons.search),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                '\u0644\u0627 \u062a\u0648\u062c\u062f \u0646\u062a\u0627\u0626\u062c',
                                style: Theme.of(dialogContext)
                                    .textTheme
                                    .bodyMedium,
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                color: colors.outlineVariant,
                              ),
                              itemBuilder: (_, index) {
                                final customer = filtered[index];
                                final name = (customer['name'] ?? '')
                                    .toString();
                                final code = (customer['code'] ?? '')
                                    .toString();
                                final phone = (customer['phone'] ?? '')
                                    .toString();
                                final subtitle = [
                                  code,
                                  phone,
                                ].where((part) => part.isNotEmpty).join(' - ');
                                return ListTile(
                                  selectedTileColor: colors.primaryContainer,
                                  leading: CircleAvatar(
                                    backgroundColor: colors.secondaryContainer,
                                    child: Icon(
                                      Icons.person_outline,
                                      color: colors.onSecondaryContainer,
                                    ),
                                  ),
                                  title: Text(name),
                                  subtitle: subtitle.isEmpty
                                      ? null
                                      : Text(subtitle),
                                  onTap: () =>
                                      Navigator.of(dialogContext).pop(customer),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('\u0625\u0644\u063a\u0627\u0621'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      searchController.dispose();
    }

    final customer = selected;
    if (customer == null || !mounted) return;
    final rawId = customer['id']?.toString().trim();
    setState(() {
      _customerId = rawId == null || rawId.isEmpty ? null : rawId;
      _customer.text = (customer['name'] ?? '').toString();
      _customerAccount.text = (customer['account_number'] ?? '').toString();
    });
  }

  @override
  void dispose() {
    for (final controller in <TextEditingController>[
      _date,
      _reference,
      _currency,
      _exchangeRate,
      _cashBox,
      _customer,
      _customerAccount,
      _warehouse,
      _classification,
      _shipping,
      _address,
      _department,
      _costCenter,
      _region,
      _operationCode,
      _attachments,
      _collector,
      _salesperson,
      _statement,
      _expenses,
      _discount,
      _paidAmount,
    ]) {
      controller.dispose();
    }
    for (final line in _lines) {
      line.dispose();
    }
    for (final line in _trash) {
      line.dispose();
    }
    super.dispose();
  }

  String? _nullable(TextEditingController c) {
    final value = c.text.trim();
    return value.isEmpty ? null : value;
  }

  Future<void> _addProduct({int? targetIndex}) async {
    final db = await LocalDatabase.instance.database;
    final canShowCostPrice = AuthService.instance.has(
      'grants.060_show_cost_price',
    );
    final products = await db.query(
      'products_local',
      columns: [
        'id',
        'name',
        'sku',
        'sale_price',
        'stock_qty',
        if (canShowCostPrice) 'standard_cost',
      ],
      orderBy: 'name COLLATE NOCASE',
      limit: 500,
    );

    if (!mounted) return;
    final searchController = TextEditingController();
    final product = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final query = searchController.text.trim().toLowerCase();
          final filtered = products
              .where((candidate) {
                final name = (candidate['name'] ?? '').toString().toLowerCase();
                final sku = (candidate['sku'] ?? '').toString().toLowerCase();
                return query.isEmpty ||
                    name.contains(query) ||
                    sku.contains(query);
              })
              .toList(growable: false);
          return AlertDialog(
            title: const Text('اختيار صنف'),
            content: SizedBox(
              width: 620,
              height: 480,
              child: Column(
                children: [
                  TextField(
                    controller: searchController,
                    decoration: const InputDecoration(
                      labelText: 'بحث بالاسم أو الرمز',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final candidate = filtered[index];
                        return ListTile(
                          title: Text((candidate['name'] ?? '').toString()),
                          subtitle: Text(
                            '${candidate['sku'] ?? ''}  •  ${candidate['sale_price'] ?? 0}',
                          ),
                          onTap: () => Navigator.pop(dialogContext, candidate),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
            ],
          );
        },
      ),
    );
    searchController.dispose();
    if (product == null || !mounted) return;

    final productId = product['id'].toString();
    final units = await LocalDatabase.instance.getProductUnits(productId);
    final unit = units.isEmpty ? <String, dynamic>{} : units.first;
    final unitId = (unit['id'] ?? unit['product_unit_id'])?.toString();
    final factor = _asDouble(unit['conversion_factor'], fallback: 1);
    final unitCode = (unit['unit_code'] ?? unit['code'] ?? 'EA').toString();
    final basePrice = _asDouble(product['sale_price']);
    final barcodeRows = await db.query(
      'product_barcodes_local',
      where: 'product_id = ?',
      whereArgs: [productId],
      orderBy: 'barcode ASC',
    );

    String? selectedBarcode;
    String? productLevelBarcode;

    for (final row in barcodeRows) {
      final barcode = row['barcode']?.toString().trim() ?? '';
      if (barcode.isEmpty) continue;

      final barcodeUnitId = row['product_unit_id']?.toString();

      if (unitId != null && barcodeUnitId == unitId) {
        selectedBarcode = barcode;
        break;
      }

      if ((barcodeUnitId == null || barcodeUnitId.isEmpty) &&
          productLevelBarcode == null) {
        productLevelBarcode = barcode;
      }
    }

    selectedBarcode ??= productLevelBarcode;

    setState(() {
      if (targetIndex != null &&
          (targetIndex < 0 || targetIndex >= _lines.length)) {
        return;
      }

      final _SalesLineEditor target;

      if (targetIndex != null) {
        target = _lines[targetIndex];
      } else if (_lines.isNotEmpty && _lines.last.productId == null) {
        target = _lines.last;
      } else {
        target = _SalesLineEditor();
        _lines.add(target);
      }

      if (targetIndex != null && target.productId != null) {
        target
          ..freeQuantity.text = '0'
          ..lineDiscount.text = '0'
          ..expiryDate.clear()
          ..specs.clear()
          ..newPrice.clear()
          ..percentage.clear()
          ..notes.clear()
          ..lineStatement.clear()
          ..details.clear();
      }

      _activeLineIndex = _lines.indexOf(target);

      target
        ..productId = productId
        ..productUnitId = unitId
        ..conversionFactor = factor
        ..itemCode.text = (product['sku'] ?? '').toString()
        ..productName = (product['name'] ?? '').toString()
        ..unit.text = unitCode
        ..quantity.text = '1'
        ..unitPrice.text = (basePrice * factor).toStringAsFixed(2)
        ..stockQty.text = (product['stock_qty'] ?? '').toString()
        ..barcode.text = selectedBarcode ?? ''
        ..costPrice.text = canShowCostPrice && product['standard_cost'] != null
            ? _asDouble(product['standard_cost']).toStringAsFixed(2)
            : '';
    });
  }

  Future<void> _searchActiveLineProduct() async {
    final index = _activeLineIndex;

    if (index == null || index < 0 || index >= _lines.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('ضع مؤشر الكتابة داخل سطر الصنف أولًا، ثم اضغط F3.'),
        ),
      );
      return;
    }

    await _addProduct(targetIndex: index);
  }

  void _insertLineAfterActive() {
    if (!mounted) return;

    final newLine = _SalesLineEditor();

    setState(() {
      final activeIndex = _activeLineIndex;

      if (activeIndex != null &&
          activeIndex >= 0 &&
          activeIndex < _lines.length) {
        _lines.insert(activeIndex + 1, newLine);
        _activeLineIndex = activeIndex + 1;
      } else {
        _lines.add(newLine);
        _activeLineIndex = _lines.length - 1;
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_lines.contains(newLine)) return;

      newLine.rowFocusNode.requestFocus();
    });
  }

  static double _asDouble(dynamic value, {double fallback = 0}) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? fallback;
  }

  void _removeLine(int index) {
    setState(() {
      _trash.add(_lines.removeAt(index));
      if (_activeLineIndex != null) {
        if (_activeLineIndex == index) {
          _activeLineIndex = null;
        } else if (_activeLineIndex! > index) {
          _activeLineIndex = _activeLineIndex! - 1;
        }
      }
      if (_lines.isEmpty) _lines.add(_SalesLineEditor());
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _drainLineTrash();
    });
  }

  void _drainLineTrash() {
    if (_trash.isEmpty) return;
    final pending = List<_SalesLineEditor>.from(_trash);
    _trash.clear();
    for (final line in pending) {
      line.dispose();
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final exchangeRate = double.tryParse(_exchangeRate.text.trim());
    if (exchangeRate == null || !exchangeRate.isFinite || exchangeRate <= 0) {
      _showMessage('سعر الصرف يجب أن يكون رقمًا موجبًا.');
      return;
    }

    if (_paymentMethod.trim().toLowerCase() != 'cash' &&
        (_customerId == null || _customerId!.trim().isEmpty)) {
      _showMessage('اختيار العميل مطلوب في البيع الآجل أو الشيك.');
      return;
    }
    if (!{
      'cash',
      'credit',
      'check',
    }.contains(_paymentMethod.trim().toLowerCase())) {
      _showMessage('نوع البيع المحدد غير صالح.');
      return;
    }

    final date = DateTime.tryParse(_date.text.trim());
    if (date == null) {
      _showMessage('تاريخ الفاتورة غير صالح.');
      return;
    }
    final today = DateTime.now();
    final invoiceDay = DateTime(date.year, date.month, date.day);
    final currentDay = DateTime(today.year, today.month, today.day);
    if (invoiceDay.isAfter(currentDay)) {
      _showMessage('لا يمكن أن يكون تاريخ الفاتورة في المستقبل.');
      return;
    }
    if (_warehouseId == null ||
        _warehouseId!.trim().isEmpty ||
        _warehouseBranchId == null ||
        _warehouseBranchId!.trim().isEmpty) {
      _showMessage('اختر مخزنًا معتمدًا قبل حفظ الفاتورة.');
      return;
    }
    final validLines = _lines.where((line) => line.productId != null).toList();
    if (validLines.isEmpty) {
      _showMessage('أضف صنفًا واحدًا على الأقل قبل الحفظ.');
      return;
    }

    final expenses = _number(_expenses);
    final discount = _number(_discount);
    final paid = double.tryParse(_paidAmount.text.trim()) ?? 0;
    final lines = <SalesInvoiceLineInput>[];
    for (final line in validLines) {
      lines.add(
        SalesInvoiceLineInput(
          productId: line.productId!,
          productName: line.productName,
          itemCode: _nullable(line.itemCode),
          quantity: _number(line.quantity),
          freeQuantity: _number(line.freeQuantity),
          unitPrice: _number(line.unitPrice),
          lineDiscount: _number(line.lineDiscount),
          productUnitId: line.productUnitId,
          unitCode: line.unit.text.trim().isEmpty
              ? 'EA'
              : line.unit.text.trim(),
          conversionFactor: line.conversionFactor,
          unit: _nullable(line.unit),
          expiryDate: _nullable(line.expiryDate),
          specs: _nullable(line.specs),
          barcode: _nullable(line.barcode),
          newPrice: double.tryParse(line.newPrice.text.trim()),
          percentage: double.tryParse(line.percentage.text.trim()),
          notes: _nullable(line.notes),
          lineStatement: _nullable(line.lineStatement),
          details: _nullable(line.details),
        ),
      );
    }

    setState(() => _saving = true);
    try {
      final db = await LocalDatabase.instance.database;
      final result = await SalesInvoiceRepository(db).saveSalesInvoice(
        SalesInvoiceDraft(
          clientTransactionId: _clientTransactionId,
          occurredAt: date.toIso8601String(),
          paymentMethod: _paymentMethod,
          currencyCode: _currency.text.trim().isEmpty
              ? '1'
              : _currency.text.trim(),
          exchangeRate: exchangeRate,
          referenceNumber: _nullable(_reference),
          cashBox: _nullable(_cashBox),
          customerName: _nullable(_customer),
          customerId: _customerId,
          customerAccount: _nullable(_customerAccount),
          branchId: _warehouseBranchId,
          warehouseId: _warehouseId,
          warehouseName: _nullable(_warehouse),
          classification: _nullable(_classification),
          shipping: _nullable(_shipping),
          address: _nullable(_address),
          department: _nullable(_department),
          costCenter: _nullable(_costCenter),
          region: _nullable(_region),
          operationCode: _nullable(_operationCode),
          attachmentsCount: int.tryParse(_attachments.text.trim()) ?? 0,
          collector: _nullable(_collector),
          salesperson: _nullable(_salesperson),
          statement: _nullable(_statement),
          expenses: expenses,
          discount: discount,
          paidAmount: paid,
          changeAmount: paid > _netTotal ? paid - _netTotal : 0,
          lines: lines,
        ),
      );
      if (!mounted) return;
      _showMessage(
        result.replayed
            ? 'الفاتورة محفوظة مسبقًا: ${result.invoiceNumber}'
            : 'تم حفظ فاتورة المبيعات محليًا: ${result.invoiceNumber}',
      );
      _resetNewInvoice();
    } catch (error) {
      if (mounted) _showMessage('تعذر حفظ الفاتورة: $error');
      // Keep the same client transaction ID to make a retry idempotent.
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _resetNewInvoice() {
    setState(() {
      _activeLineIndex = null;
      _clientTransactionId = _uuid.v4();
      _customerId = null;
      _warehouseId = null;
      _warehouseBranchId = null;
      _date.text = _today();
      for (final controller in <TextEditingController>[
        _reference,
        _cashBox,
        _customer,
        _customerAccount,
        _warehouse,
        _classification,
        _shipping,
        _address,
        _department,
        _costCenter,
        _region,
        _operationCode,
        _collector,
        _salesperson,
        _statement,
      ]) {
        controller.clear();
      }
      _currency.text = '1';
      _exchangeRate.text = '1';
      _attachments.text = '0';
      _expenses.text = '0';
      _discount.text = '0';
      _paidAmount.text = '0';
      _paymentMethod = 'cash';
      _trash.addAll(_lines);
      _lines
        ..clear()
        ..add(_SalesLineEditor());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _drainLineTrash();
    });
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _input(
    String label,
    TextEditingController controller, {
    double width = 180,
    bool numeric = false,
    bool readOnly = false,
  }) {
    return SizedBox(
      width: width,
      child: TextField(
        controller: controller,
        readOnly: readOnly || identical(controller, _warehouse),
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(
                decimal: true,
                signed: false,
              )
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onChanged: (_) {
          if (identical(controller, _customer)) {
            _customerId = null;
            _customerAccount.clear();
          }
          setState(() {});
        },
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            width: 180,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Text('رقم الفاتورة: يُولّد عند الحفظ'),
          ),
          _input('التاريخ (YYYY-MM-DD)', _date, width: 160),
          _input('المرجع', _reference),
          SizedBox(
            width: 150,
            child: DropdownButtonFormField<String>(
              initialValue: _paymentMethod,
              decoration: const InputDecoration(
                labelText: 'نوع البيع',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'cash', child: Text('نقدي')),
                DropdownMenuItem(value: 'credit', child: Text('آجل')),
                DropdownMenuItem(value: 'check', child: Text('شيك')),
              ],
              onChanged: (value) =>
                  setState(() => _paymentMethod = value ?? 'cash'),
            ),
          ),
          _input('رمز العملة', _currency, width: 110),
          _input('سعر التحويل', _exchangeRate, width: 120, numeric: true),
          _input('العميل / الجهة', _customer, width: 220),
          IconButton(
            tooltip: '\u0627\u062e\u062a\u064a\u0627\u0631 \u0639\u0645\u064a\u0644 \u0645\u0633\u062c\u0644',
            onPressed: _chooseCustomer,
            icon: const Icon(Icons.person_search),
          ),
          _input(
            'حساب العميل',
            _customerAccount,
            readOnly: _customerId != null,
          ),
          _input('المخزن', _warehouse),
          IconButton(
            tooltip: 'اختيار مخزن معتمد',
            onPressed: _loadingWarehouses ? null : _chooseWarehouse,
            icon: _loadingWarehouses
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.warehouse_outlined),
          ),
          _input('الصندوق', _cashBox),
          _input('التصنيف', _classification),
        ],
      ),
    );
  }

  Widget _buildLinesTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Text(
                'تفاصيل الأصناف',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _addProduct,
                icon: const Icon(Icons.add),
                label: const Text('إضافة صنف'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            itemCount: _lines.length,
            itemBuilder: (context, index) {
              final line = _lines[index];
              return Focus(
                key: ObjectKey(line),
                focusNode: line.rowFocusNode,
                onFocusChange: (hasFocus) {
                  if (hasFocus) {
                    _activeLineIndex = index;
                  } else if (_activeLineIndex == index) {
                    _activeLineIndex = null;
                  }
                },
                child: Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                line.productName.isEmpty
                                    ? 'بند ${index + 1} — اختر صنفًا'
                                    : '${line.productName}  (${line.itemCode.text})',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            IconButton(
                              tooltip: 'حذف البند',
                              onPressed: () => _removeLine(index),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _input(
                              'رمز الصنف',
                              line.itemCode,
                              width: 140,
                              readOnly: true,
                            ),
                            _input(
                              'الوحدة',
                              line.unit,
                              width: 100,
                              readOnly: true,
                            ),
                            _input(
                              'الكمية',
                              line.quantity,
                              width: 100,
                              numeric: true,
                            ),
                            _input(
                              'الرصيد',
                              line.stockQty,
                              width: 100,
                              readOnly: true,
                            ),
                            _input(
                              'الكمية المجانية',
                              line.freeQuantity,
                              width: 115,
                              numeric: true,
                            ),
                            if (AuthService.instance.has(
                              'grants.060_show_cost_price',
                            ))
                              _input(
                                'التكلفة',
                                line.costPrice,
                                width: 100,
                                readOnly: true,
                              ),
                            _input(
                              'السعر',
                              line.unitPrice,
                              width: 115,
                              numeric: true,
                            ),
                            _input(
                              'خصم السطر',
                              line.lineDiscount,
                              width: 115,
                              numeric: true,
                            ),
                            _input(
                              'تاريخ الانتهاء',
                              line.expiryDate,
                              width: 150,
                            ),
                            _input('المواصفات', line.specs, width: 170),
                            _input('الباركود', line.barcode, width: 150),
                            _input(
                              'السعر الجديد',
                              line.newPrice,
                              width: 120,
                              numeric: true,
                            ),
                            _input(
                              'النسبة',
                              line.percentage,
                              width: 90,
                              numeric: true,
                            ),
                            _input('الملاحظات', line.notes, width: 180),
                            _input(
                              'البيان السطري',
                              line.lineStatement,
                              width: 180,
                            ),
                            _input('التفاصيل', line.details, width: 180),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(
                            'صافي البند: ${line.netTotal.toStringAsFixed(2)}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildExtraTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 10,
        children: [
          _input('المصاريف الإضافية', _expenses, width: 160, numeric: true),
          _input('خصم الفاتورة', _discount, width: 150, numeric: true),
          _input('المبلغ المدفوع', _paidAmount, width: 150, numeric: true),
          _input('الشحن / الأعباء', _shipping),
          _input('العنوان', _address, width: 250),
          _input('القسم', _department),
          _input('مركز التكلفة', _costCenter),
          _input('المنطقة', _region),
          _input('رمز العملية', _operationCode),
          _input('المحصل', _collector),
          _input('المندوب', _salesperson),
          _input('عدد المرفقات', _attachments, width: 125, numeric: true),
          _input('البيان العام', _statement, width: 360),
        ],
      ),
    );
  }

  Widget _buildJournalTab() {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'لم تُنشأ قيود محاسبية تلقائيًا في هذه الخطوة. ستُربط المعاينة لاحقًا بشجرة الحسابات والسياسات المعتمدة، دون اختراع حسابات.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _buildTotals() {
    final colors = Theme.of(context).colorScheme;
    Widget item(String label, double value) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          Text(
            value.toStringAsFixed(2),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      ),
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      color: colors.surfaceContainerHighest,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            item('الإجمالي', _grossSubtotal),
            item('خصم البنود', _lineDiscounts),
            item('المصاريف', _number(_expenses)),
            item('خصم الفاتورة', _number(_discount)),
            item('صافي الفاتورة', _netTotal),
            if (_totalInBaseCurrency != null && _number(_exchangeRate) != 1)
              item('المعادل بالعملة الأساسية', _totalInBaseCurrency!),
            item(
              'الباقي للرد',
              (_number(_paidAmount) - _netTotal)
                  .clamp(0, double.infinity)
                  .toDouble(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f3): () =>
            _searchActiveLineProduct(),
        const SingleActivator(LogicalKeyboardKey.f9): () => _addProduct(),
        const SingleActivator(LogicalKeyboardKey.space, shift: true): () =>
            _insertLineAfterActive(),
      },
      child: Focus(
        autofocus: true,
        child: DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('فاتورة مبيعات — المدير العام'),
              actions: [
                IconButton(
                  tooltip: 'فاتورة جديدة',
                  onPressed: _saving ? null : _resetNewInvoice,
                  icon: const Icon(Icons.note_add_outlined),
                ),
              ],
            ),
            body: Column(
              children: [
                _buildHeader(),
                const TabBar(
                  tabs: [
                    Tab(text: 'تفاصيل الأصناف'),
                    Tab(text: 'القيد المحاسبي'),
                    Tab(text: 'تفاصيل إضافية'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _buildLinesTab(),
                      _buildJournalTab(),
                      _buildExtraTab(),
                    ],
                  ),
                ),
                _buildTotals(),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _saving ? null : _resetNewInvoice,
                        icon: const Icon(Icons.refresh),
                        label: const Text('جديد'),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ الفاتورة'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SalesLineEditor {
  final FocusNode rowFocusNode = FocusNode(debugLabel: 'erp-sales-invoice-row');
  String? productId;
  String? productUnitId;
  String productName = '';
  double conversionFactor = 1;
  final itemCode = TextEditingController();
  final unit = TextEditingController(text: 'EA');
  final stockQty = TextEditingController(text: '—');
  final quantity = TextEditingController(text: '1');
  final freeQuantity = TextEditingController(text: '0');
  final unitPrice = TextEditingController(text: '0');
  final lineDiscount = TextEditingController(text: '0');
  final expiryDate = TextEditingController();
  final specs = TextEditingController();
  final barcode = TextEditingController();
  final costPrice = TextEditingController();
  final newPrice = TextEditingController();
  final percentage = TextEditingController();
  final notes = TextEditingController();
  final lineStatement = TextEditingController();
  final details = TextEditingController();

  double _number(TextEditingController controller) =>
      double.tryParse(controller.text.trim()) ?? 0;
  double get grossTotal =>
      SalesInvoiceDraft.roundMoney(_number(quantity) * _number(unitPrice));
  double get lineDiscountValue => _number(lineDiscount);
  double get netTotal => SalesInvoiceDraft.roundMoney(
    grossTotal - SalesInvoiceDraft.roundMoney(lineDiscountValue),
  );

  void dispose() {
    for (final controller in <TextEditingController>[
      itemCode,
      unit,
      stockQty,
      quantity,
      freeQuantity,
      unitPrice,
      lineDiscount,
      expiryDate,
      specs,
      barcode,
      costPrice,
      newPrice,
      percentage,
      notes,
      lineStatement,
      details,
    ]) {
      rowFocusNode.dispose();
      controller.dispose();
    }
  }
}
