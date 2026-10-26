// lib/services/purchase_invoice_repository.dart
import 'dart:math' as math;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// بند فاتورة مشتريات كما تدخله الشاشة حاليًا (نصوص، لا معرّفات مخترعة).
class PurchaseLineInput {
  final String? itemCode;
  final String? itemName;
  final String? unit;
  final String? expiryDate;
  final String? specs;
  final double quantity;
  final double freeQuantity;
  final double unitPrice;
  final double lineDiscount;
  final String? barcode;
  final double? newPrice;
  final double? percentage;
  final String? notes;
  final String? statement;
  final String? details;

  const PurchaseLineInput({
    this.itemCode,
    this.itemName,
    this.unit,
    this.expiryDate,
    this.specs,
    required this.quantity,
    this.freeQuantity = 0,
    required this.unitPrice,
    this.lineDiscount = 0,
    this.barcode,
    this.newPrice,
    this.percentage,
    this.notes,
    this.statement,
    this.details,
  });
}

/// مسودة رأس فاتورة المشتريات كما تجمعها الشاشة.
/// لا يُخترع هنا أي نظام ترقيم: [invoiceNumber] اختياري حتى يُربط
/// بآلية الترقيم الفعلية (TODO(numbering)).
class PurchaseDraft {
  final String? clientTransactionId;
  final String? invoiceNumber;
  final String occurredAt; // ISO-8601
  final String paymentMethod; // cash | credit | check
  final String currencyCode;
  final double? exchangeRate;
  final String? cashBox;
  final String? supplierName;
  final String? warehouse;
  final String? account;
  final String? classification;
  final String? shipping;
  final String? address;
  final String? department;
  final String? costCenter;
  final String? region;
  final String? operationCode;
  final String? attachments;
  final String? statement;
  final double expenses;
  final double discount;
  final double? expectedNetTotal;
  final List<PurchaseLineInput> lines;

  const PurchaseDraft({
    required this.occurredAt,
    required this.paymentMethod,
    required this.lines,
    this.clientTransactionId,
    this.invoiceNumber,
    this.currencyCode = '1',
    this.exchangeRate,
    this.cashBox,
    this.supplierName,
    this.warehouse,
    this.account,
    this.classification,
    this.shipping,
    this.address,
    this.department,
    this.costCenter,
    this.region,
    this.operationCode,
    this.attachments,
    this.statement,
    this.expenses = 0,
    this.discount = 0,
    this.expectedNetTotal,
  });
}

class PurchaseSaveResult {
  final String id;
  final String clientTransactionId;
  final String? invoiceNumber;
  final double subtotal;
  final double expenses;
  final double discount;
  final double total;

  const PurchaseSaveResult({
    required this.id,
    required this.clientTransactionId,
    required this.invoiceNumber,
    required this.subtotal,
    required this.expenses,
    required this.discount,
    required this.total,
  });
}

class PurchaseInvoiceRepository {
  final Database db;

  PurchaseInvoiceRepository(this.db);

  /// يحفظ رأس الفاتورة وبنودها في معاملة SQLite واحدة.
  /// أي فشل أثناء الكتابة يرمي استثناءً فيتراجع SQLite عن المعاملة كاملة.
  Future<PurchaseSaveResult> savePurchase(PurchaseDraft draft) async {
    // ── تحقق قبل أي كتابة ──
    if (DateTime.tryParse(draft.occurredAt) == null) {
      throw StateError('تاريخ الفاتورة غير صالح.');
    }
    if (draft.lines.isEmpty) {
      throw StateError('لا يمكن حفظ فاتورة مشتريات بدون بنود.');
    }
    for (final line in draft.lines) {
      final hasCode = (line.itemCode ?? '').trim().isNotEmpty;
      final hasName = (line.itemName ?? '').trim().isNotEmpty;
      if (!hasCode && !hasName) {
        throw StateError('كل بند يجب أن يحمل رقم صنف أو اسم صنف.');
      }
      if (line.quantity <= 0) {
        throw StateError('كمية البند يجب أن تكون أكبر من صفر.');
      }
      if (line.unitPrice < 0) {
        throw StateError('سعر البند لا يمكن أن يكون سالبًا.');
      }
      final lineTotal = line.quantity * line.unitPrice - line.lineDiscount;
      if (lineTotal < 0) {
        throw StateError('إجمالي البند لا يمكن أن يكون سالبًا.');
      }
    }
    if (draft.expenses < 0) {
      throw StateError('الأعباء لا يمكن أن تكون سالبة.');
    }
    if (draft.discount < 0) {
      throw StateError('الخصم لا يمكن أن يكون سالبًا.');
    }

    double subtotal = 0;
    for (final line in draft.lines) {
      subtotal += line.quantity * line.unitPrice - line.lineDiscount;
    }
    final total = subtotal + draft.expenses - draft.discount;

    if (draft.expectedNetTotal != null &&
        (draft.expectedNetTotal! - total).abs() > 0.01) {
      throw StateError('صافي الفاتورة لا يطابق الحساب المعاد التحقق منه.');
    }

    final txId = draft.clientTransactionId ?? _uuid();

    return db.transaction((txn) async {
      // إعادة المحاولة بنفس معرّف المعاملة تعيد النتيجة المحفوظة (idempotent).
      final existing = await txn.query(
        'purchases_local',
        where: 'client_transaction_id = ?',
        whereArgs: [txId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final row = existing.first;
        return PurchaseSaveResult(
          id: row['id'] as String,
          clientTransactionId: txId,
          invoiceNumber: row['invoice_number'] as String?,
          subtotal: _num(row['subtotal']),
          expenses: _num(row['expenses']),
          discount: _num(row['discount']),
          total: _num(row['total']),
        );
      }

      final now = DateTime.now().toUtc().toIso8601String();
      final purchaseId = _uuid();

      await txn.insert('economic_event_registry_local', {
        'client_transaction_id': txId,
        'event_type': 'PURCHASE',
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);

      await txn.insert('purchases_local', {
        'id': purchaseId,
        'client_transaction_id': txId,
        'invoice_number': draft.invoiceNumber,
        'occurred_at': draft.occurredAt,
        'payment_method': draft.paymentMethod,
        'currency_code': draft.currencyCode,
        'exchange_rate': draft.exchangeRate,
        'cash_box': draft.cashBox,
        'supplier_name': draft.supplierName,
        'warehouse': draft.warehouse,
        'account': draft.account,
        'classification': draft.classification,
        'shipping': draft.shipping,
        'address': draft.address,
        'department': draft.department,
        'cost_center': draft.costCenter,
        'region': draft.region,
        'operation_code': draft.operationCode,
        'attachments': draft.attachments,
        'statement': draft.statement,
        'subtotal': subtotal,
        'expenses': draft.expenses,
        'discount': draft.discount,
        'total': total,
        'status': 'pending',
        'created_at': now,
      });

      for (final line in draft.lines) {
        await txn.insert('purchase_lines_local', {
          'id': _uuid(),
          'purchase_id': purchaseId,
          'item_code': line.itemCode,
          'item_name': line.itemName,
          'unit': line.unit,
          'expiry_date': line.expiryDate,
          'specs': line.specs,
          'quantity': line.quantity,
          'free_quantity': line.freeQuantity,
          'unit_price': line.unitPrice,
          'line_discount': line.lineDiscount,
          'line_total': line.quantity * line.unitPrice - line.lineDiscount,
          'barcode': line.barcode,
          'new_price': line.newPrice,
          'percentage': line.percentage,
          'notes': line.notes,
          'statement': line.statement,
          'details': line.details,
          'created_at': now,
        });
      }

      return PurchaseSaveResult(
        id: purchaseId,
        clientTransactionId: txId,
        invoiceNumber: draft.invoiceNumber,
        subtotal: subtotal,
        expenses: draft.expenses,
        discount: draft.discount,
        total: total,
      );
    });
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
}
