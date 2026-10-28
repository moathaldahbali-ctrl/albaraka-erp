import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../db/local_db.dart';
import '../../services/sale_return_repository.dart';
import '../../widgets/common/albaraka_excel_grid.dart';

class SaleReturnScreen extends StatefulWidget {
  const SaleReturnScreen({super.key});

  @override
  State<SaleReturnScreen> createState() => _SaleReturnScreenState();
}

class _SaleReturnScreenState extends State<SaleReturnScreen> {
  final TextEditingController _refCtrl = TextEditingController();
  final List<AlBarakaRow> _rows = [];
  Map<String, dynamic>? _selectedSale;
  SaleReturnRepository? _repo;
  bool _isLoading = false;
  double _total = 0.0;

  @override
  void initState() {
    super.initState();
    _initRepo();
  }

  @override
  void dispose() {
    _refCtrl.dispose();
    super.dispose();
  }

  Future<void> _initRepo() async {
    final db = await LocalDatabase.instance.database;
    _repo = SaleReturnRepository(db);
  }

  Future<void> _fetchSale(String reference) async {
    if (_repo == null || reference.isEmpty) return;
    setState(() => _isLoading = true);
    try {
      final sale = await _repo!.findOriginalSaleByReference(reference);
      if (sale == null) throw Exception('الفاتورة غير موجودة');

      final lines = await _repo!.loadReturnableLines(sale['id']);
      setState(() {
        _selectedSale = sale;
        _rows.clear();
        _total = 0.0;
        for (var line in lines) {
          _rows.add(
            AlBarakaRow(
              data: {
                'sale_line_id': line['sale_line_id'],
                'product_id': line['product_id'],
                'product_name': line['product_name'] ?? 'غير معروف',
                'unit_code': line['unit_code'] ?? '',
                'conversion_factor': (line['conversion_factor'] ?? 1.0)
                    .toString(),
                'sold_qty': line['sold_qty'].toString(),
                'available_qty': line['available_qty'].toString(),
                'return_qty': '0',
                'unit_price': line['unit_price'].toString(),
                'subtotal': '0',
              },
            ),
          );
        }
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onCellChanged(AlBarakaRow row, AlBarakaColumn col, String value) {
    if (col.key == 'return_qty') {
      final qty = double.tryParse(value) ?? 0.0;
      final price = double.tryParse(row.data['unit_price']) ?? 0.0;
      final subtotal = qty * price;
      row.data['subtotal'] = subtotal.toStringAsFixed(2);
      setState(() {
        _total = _rows.fold(
          0.0,
          (sum, r) => sum + (double.tryParse(r.data['subtotal']) ?? 0.0),
        );
      });
    }
  }

  Future<void> _saveReturn() async {
    if (_selectedSale == null || _repo == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الرجاء استدعاء فاتورة أولاً')),
      );
      return;
    }

    final items = _rows
        .where((r) => (double.tryParse(r.data['return_qty']) ?? 0) > 0)
        .map((r) {
          return SaleReturnLineInput(
            saleLineId: r.data['sale_line_id'],
            productId: r.data['product_id'],
            productUnitId: null,
            unitCode: r.data['unit_code'],
            conversionFactor: double.parse(
              r.data['conversion_factor'].toString(),
            ),
            quantity: double.parse(r.data['return_qty']),
            unitPrice: double.parse(r.data['unit_price']),
            subtotal: double.parse(r.data['subtotal']),
          );
        })
        .toList();

    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لم يتم إدخال كميات للإرجاع')),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      await _repo!.saveReturn(
        SaleReturnDraft(
          originalSaleId: _selectedSale!['id'],
          expectedTotal: _total,
          items: items,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم الحفظ بنجاح'),
            backgroundColor: Colors.green,
          ),
        );
        setState(() {
          _rows.clear();
          _selectedSale = null;
          _refCtrl.clear();
          _total = 0.0;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f9): () =>
            _fetchSale(_refCtrl.text),
        const SingleActivator(LogicalKeyboardKey.f10): _saveReturn,
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مردود فاتورة بيع (Sale Return)'),
          backgroundColor: const Color(0xFFFF0066),
          foregroundColor: Colors.white,
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                children: [
                  ElevatedButton.icon(
                    onPressed: () => _fetchSale(_refCtrl.text),
                    icon: const Icon(Icons.search),
                    label: const Text('استدعاء الفاتورة'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFF0066),
                      foregroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _refCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'رقم المرجع / الفاتورة الأصلية (اضغط F9 أو بحث)',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: _fetchSale,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: AlBarakaExcelGrid(
                headerColor: const Color(0xFFFF0066),
                columns: [
                  AlBarakaColumn(
                    key: 'product_name',
                    title: 'اسم الصنف',
                    width: 150,
                    editable: false,
                  ),
                  AlBarakaColumn(
                    key: 'unit_code',
                    title: 'الوحدة',
                    width: 60,
                    editable: false,
                  ),
                  AlBarakaColumn(
                    key: 'sold_qty',
                    title: 'كمية البيع',
                    width: 80,
                    editable: false,
                  ),
                  AlBarakaColumn(
                    key: 'available_qty',
                    title: 'المتاح للإرجاع',
                    width: 90,
                    editable: false,
                  ),
                  AlBarakaColumn(
                    key: 'return_qty',
                    title: 'كمية المرتجع',
                    width: 100,
                    editable: true,
                    numeric: true,
                  ),
                  AlBarakaColumn(
                    key: 'unit_price',
                    title: 'السعر',
                    width: 80,
                    editable: false,
                  ),
                  AlBarakaColumn(
                    key: 'subtotal',
                    title: 'الإجمالي',
                    width: 100,
                    editable: false,
                  ),
                ],
                rows: _rows,
                onCellChanged: _onCellChanged,
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'إجمالي المرتجع: ',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isLoading ? null : _saveReturn,
                    icon: _isLoading
                        ? const CircularProgressIndicator()
                        : const Icon(Icons.save),
                    label: const Text('حفظ المرتجع وتحديث المخزون'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
