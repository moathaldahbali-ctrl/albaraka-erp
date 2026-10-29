// lib/services/sale_return_repository.dart
import 'dart:math' as math;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class SaleReturnLineInput {
  final String saleLineId;
  final String productId;
  final String? productUnitId;
  final String? unitCode;
  final double conversionFactor;
  final double quantity;
  final double? unitPrice;
  final double? subtotal;

  const SaleReturnLineInput({
    required this.saleLineId,
    required this.productId,
    required this.productUnitId,
    required this.unitCode,
    required this.conversionFactor,
    required this.quantity,
    required this.unitPrice,
    required this.subtotal,
  });
}

class SaleReturnDraft {
  final String originalSaleId;
  final String? branchId;
  final String? warehouseId;
  final String? customerId;
  final String? customerName;
  final String? userId;
  final String? paymentMethod;
  final double discount;
  final double tax;
  final double? paidAmount;
  final double? changeAmount;
  final double? expectedTotal;
  final String? notes;
  final String? clientTransactionId;
  final List<SaleReturnLineInput> items;

  const SaleReturnDraft({
    required this.originalSaleId,
    required this.items,
    this.branchId,
    this.warehouseId,
    this.customerId,
    this.customerName,
    this.userId,
    this.paymentMethod,
    this.discount = 0,
    this.tax = 0,
    this.paidAmount,
    this.changeAmount,
    this.expectedTotal,
    this.notes,
    this.clientTransactionId,
  });
}

class SaleReturnSaveResult {
  final String id;
  final String clientTransactionId;
  final double subtotal;
  final double discount;
  final double tax;
  final double total;

  const SaleReturnSaveResult({
    required this.id,
    required this.clientTransactionId,
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.total,
  });
}

class SaleReturnRepository {
  final Database db;

  SaleReturnRepository(this.db);

  Future<Map<String, dynamic>?> findOriginalSaleByReference(
    String reference,
  ) async {
    final ref = reference.trim();
    if (ref.isEmpty) return null;
    final rows = await db.query(
      'sales_local',
      where: "(invoice_number = ? OR id = ?) AND COALESCE(status, '') <> ?",
      whereArgs: [ref, ref, 'erp_local_only'],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, dynamic>>> loadReturnableLines(
    String originalSaleId,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT
        sl.id AS sale_line_id,
        sl.product_id,
        sl.product_unit_id,
        sl.unit_code,
        COALESCE(sl.conversion_factor, 1) AS conversion_factor,
        sl.quantity AS sold_qty,
        sl.unit_price,
        sl.subtotal AS sold_subtotal,
        COALESCE(SUM(
          CASE
            WHEN sr.status IS NULL OR sr.status <> 'cancelled'
            THEN srl.quantity
            ELSE 0
          END
        ), 0) AS returned_qty,
        (
          sl.quantity - COALESCE(SUM(
            CASE
              WHEN sr.status IS NULL OR sr.status <> 'cancelled'
              THEN srl.quantity
              ELSE 0
            END
          ), 0)
        ) AS available_qty,
        p.name AS product_name
      FROM sale_lines_local sl
      LEFT JOIN sale_return_lines_local srl ON srl.sale_line_id = sl.id
      LEFT JOIN sale_returns_local sr ON sr.id = srl.sale_return_id
      LEFT JOIN products_local p ON p.id = sl.product_id
      WHERE sl.sale_id = ?
      GROUP BY sl.id
      ORDER BY sl.rowid ASC
      ''',
      [originalSaleId],
    );
    return rows;
  }

  Future<SaleReturnSaveResult> saveReturn(SaleReturnDraft draft) async {
    if (draft.items.isEmpty) {
      throw StateError('لا يمكن حفظ مرتجع بدون بنود.');
    }

    final txId = draft.clientTransactionId ?? _uuid();

    return db.transaction((txn) async {
      final existing = await txn.query(
        'sale_returns_local',
        where: 'client_transaction_id = ?',
        whereArgs: [txId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final row = existing.first;
        return SaleReturnSaveResult(
          id: row['id'] as String,
          clientTransactionId: txId,
          subtotal: _num(row['subtotal']),
          discount: _num(row['discount']),
          tax: _num(row['tax']),
          total: _num(row['total']),
        );
      }

      final saleRows = await txn.query(
        'sales_local',
        where: 'id = ?',
        whereArgs: [draft.originalSaleId],
        limit: 1,
      );
      if (saleRows.isEmpty) {
        throw StateError('فاتورة البيع الأصلية غير موجودة محلياً.');
      }
      final sale = saleRows.first;
      if (sale['status']?.toString() == 'erp_local_only') {
        throw StateError(
          'لا يمكن إنشاء مرتجع POS لفاتورة المدير العام غير المرحلة.',
        );
      }

      final returnable = await _loadReturnableLinesTx(
        txn,
        draft.originalSaleId,
      );
      final byLineId = <String, Map<String, dynamic>>{
        for (final r in returnable) (r['sale_line_id'] as String): r,
      };
      // Validate aggregate quantity when a draft contains the same sale line
      // more than once. Each entry alone can be below availableQty while
      // the combined quantity exceeds it.
      final requestedBySaleLine = <String, double>{};

      for (final item in draft.items) {
        requestedBySaleLine.update(
          item.saleLineId,
          (requested) => requested + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }

      for (final entry in requestedBySaleLine.entries) {
        final original = byLineId[entry.key];

        if (original == null) {
          throw StateError('بند البيع الأصلي غير موجود: ${entry.key}');
        }

        final availableQty =
            _num(original['sold_qty']) - _num(original['returned_qty']);

        if (entry.value > availableQty + 1e-9) {
          throw StateError(
            'إجمالي الكمية المرتجعة يتجاوز المتاح للبند ${entry.key}. '
            'المتاح: $availableQty، المطلوب: ${entry.value}',
          );
        }
      }

      double subtotal = 0;
      for (final item in draft.items) {
        if (item.quantity <= 0) {
          throw StateError('كمية الإرجاع يجب أن تكون أكبر من صفر.');
        }
        if (item.conversionFactor <= 0) {
          throw StateError('معامل التحويل غير صالح للصنف ${item.productId}.');
        }

        final original = byLineId[item.saleLineId];
        if (original == null) {
          throw StateError('بند البيع الأصلي غير موجود: ${item.saleLineId}');
        }

        final soldQty = _num(original['sold_qty']);
        final returnedQty = _num(original['returned_qty']);
        final availableQty = soldQty - returnedQty;

        if (item.quantity > availableQty + 1e-9) {
          throw StateError(
            'الكمية المرتجعة تتجاوز المتاح للبند ${item.saleLineId}. '
            'المتاح: $availableQty، المطلوب: ${item.quantity}',
          );
        }

        final unitPrice = item.unitPrice ?? _num(original['unit_price']);
        final lineSubtotal = unitPrice * item.quantity;

        if (item.subtotal != null &&
            (item.subtotal! - lineSubtotal).abs() > 0.01) {
          throw StateError(
            'إجمالي البند لا يطابق الكمية × السعر للبند ${item.saleLineId}.',
          );
        }

        subtotal += lineSubtotal;
      }

      final discount = draft.discount;
      final tax = draft.tax;
      final total = subtotal - discount + tax;

      if (draft.expectedTotal != null &&
          (draft.expectedTotal! - total).abs() > 0.01) {
        throw StateError('إجمالي المرتجع لا يطابق الحساب المعاد التحقق منه.');
      }

      final now = DateTime.now().toUtc().toIso8601String();
      final returnId = _uuid();

      await txn.insert('economic_event_registry_local', {
        'client_transaction_id': txId,
        'event_type': 'SALE_RETURN',
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);

      await txn.insert('sale_returns_local', {
        'id': returnId,
        'client_transaction_id': txId,
        'branch_id': draft.branchId ?? sale['branch_id'],
        'warehouse_id': draft.warehouseId ?? sale['warehouse_id'],
        'original_sale_id': draft.originalSaleId,
        'original_invoice_number': sale['invoice_number'],
        'customer_id': draft.customerId ?? sale['customer_id'],
        'customer_name': draft.customerName ?? sale['customer_name'],
        'user_id': draft.userId,
        'occurred_at': now,
        'payment_method':
            draft.paymentMethod ?? sale['payment_method'] ?? 'cash',
        'subtotal': subtotal,
        'discount': discount,
        'tax': tax,
        'total': total,
        'paid_amount': draft.paidAmount ?? 0,
        'change_amount': draft.changeAmount ?? 0,
        'notes': draft.notes,
        'status': 'pending',
        'created_at': now,
      });

      final warehouseId = (draft.warehouseId ?? sale['warehouse_id'] ?? '')
          .toString();

      if (warehouseId.isEmpty) {
        throw StateError('المخزن مطلوب لحفظ مرتجع البيع.');
      }

      for (final item in draft.items) {
        final original = byLineId[item.saleLineId]!;
        final unitPrice = item.unitPrice ?? _num(original['unit_price']);
        final lineSubtotal = unitPrice * item.quantity;
        final baseDelta = item.quantity * item.conversionFactor;

        await txn.insert('sale_return_lines_local', {
          'id': _uuid(),
          'sale_return_id': returnId,
          'sale_line_id': item.saleLineId,
          'product_id': item.productId,
          'product_unit_id': item.productUnitId ?? original['product_unit_id'],
          'unit_code': item.unitCode ?? original['unit_code'],
          'conversion_factor': item.conversionFactor,
          'quantity': item.quantity,
          'unit_price': unitPrice,
          'subtotal': lineSubtotal,
          'returned_base_qty': baseDelta,
          'created_at': now,
        });

        await _increaseStock(
          txn,
          warehouseId: warehouseId,
          productId: item.productId,
          delta: baseDelta,
          occurredAt: now,
          referenceId: returnId,
        );
      }

      return SaleReturnSaveResult(
        id: returnId,
        clientTransactionId: txId,
        subtotal: subtotal,
        discount: discount,
        tax: tax,
        total: total,
      );
    });
  }

  Future<List<Map<String, dynamic>>> _loadReturnableLinesTx(
    Transaction txn,
    String originalSaleId,
  ) async {
    return txn.rawQuery(
      '''
      SELECT
        sl.id AS sale_line_id,
        sl.product_id,
        sl.product_unit_id,
        sl.unit_code,
        COALESCE(sl.conversion_factor, 1) AS conversion_factor,
        sl.quantity AS sold_qty,
        sl.unit_price,
        sl.subtotal AS sold_subtotal,
        COALESCE(SUM(
          CASE
            WHEN sr.status IS NULL OR sr.status <> 'cancelled'
            THEN srl.quantity
            ELSE 0
          END
        ), 0) AS returned_qty,
        (
          sl.quantity - COALESCE(SUM(
            CASE
              WHEN sr.status IS NULL OR sr.status <> 'cancelled'
              THEN srl.quantity
              ELSE 0
            END
          ), 0)
        ) AS available_qty,
        p.name AS product_name
      FROM sale_lines_local sl
      LEFT JOIN sale_return_lines_local srl ON srl.sale_line_id = sl.id
      LEFT JOIN sale_returns_local sr ON sr.id = srl.sale_return_id
      LEFT JOIN products_local p ON p.id = sl.product_id
      WHERE sl.sale_id = ?
      GROUP BY sl.id
      ORDER BY sl.rowid ASC
      ''',
      [originalSaleId],
    );
  }

  Future<void> _increaseStock(
    Transaction txn, {
    required String warehouseId,
    required String productId,
    required double delta,
    required String occurredAt,
    required String referenceId,
  }) async {
    if (await _tableExists(txn, 'stock_balances_local')) {
      final cols = await _tableColumns(txn, 'stock_balances_local');
      final hasBalanceCols =
          cols.contains('warehouse_id') &&
          cols.contains('product_id') &&
          cols.contains('quantity');

      if (hasBalanceCols) {
        final updated = await txn.rawUpdate(
          '''
          UPDATE stock_balances_local
          SET quantity = quantity + ?
          WHERE warehouse_id = ? AND product_id = ?
          ''',
          [delta, warehouseId, productId],
        );

        if (updated == 0) {
          final insertMap = <String, Object?>{
            'warehouse_id': warehouseId,
            'product_id': productId,
            'quantity': delta,
          };
          if (cols.contains('id')) {
            insertMap['id'] = _uuid();
          }
          await txn.insert('stock_balances_local', insertMap);
        }

        if (await _tableExists(txn, 'stock_ledger_local')) {
          final ledgerCols = await _tableColumns(txn, 'stock_ledger_local');
          if (ledgerCols.contains('warehouse_id') &&
              ledgerCols.contains('product_id') &&
              ledgerCols.contains('quantity')) {
            final ledgerMap = <String, Object?>{
              'warehouse_id': warehouseId,
              'product_id': productId,
              'quantity': delta,
            };
            if (ledgerCols.contains('id')) {
              ledgerMap['id'] = _uuid();
            }
            if (ledgerCols.contains('timestamp')) {
              ledgerMap['timestamp'] = occurredAt;
            }
            if (ledgerCols.contains('occurred_at')) {
              ledgerMap['occurred_at'] = occurredAt;
            }
            if (ledgerCols.contains('reference_id')) {
              ledgerMap['reference_id'] = referenceId;
            }
            if (ledgerCols.contains('event_type')) {
              ledgerMap['event_type'] = 'SALE_RETURN';
            }
            await txn.insert('stock_ledger_local', ledgerMap);
          }
        }
        return;
      }
    }

    if (await _tableExists(txn, 'products_local')) {
      final cols = await _tableColumns(txn, 'products_local');
      if (cols.contains('stock_qty')) {
        final updated = await txn.rawUpdate(
          'UPDATE products_local SET stock_qty = stock_qty + ? WHERE id = ?',
          [delta, productId],
        );
        if (updated > 0) return;
      }
    }

    throw StateError(
      'لا توجد آلية مخزون محلية قابلة للتحديث. '
      'تأكد من stock_balances_local أو products_local.stock_qty.',
    );
  }

  Future<bool> _tableExists(DatabaseExecutor db, String table) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
      [table],
    );
    return rows.isNotEmpty;
  }

  Future<Set<String>> _tableColumns(DatabaseExecutor db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows
        .map((r) => (r['name'] as String?) ?? '')
        .where((s) => s.isNotEmpty)
        .toSet();
  }

  static double _num(Object? value) {
    if (value == null) return 0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0;
  }

  static final math.Random _random = math.Random.secure();

  static String _uuid() {
    final List<int> bytes = List<int>.generate(
      16,
      (int _) => _random.nextInt(256),
    );
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final String h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
} // lib/services/sale_return_repository.dart
