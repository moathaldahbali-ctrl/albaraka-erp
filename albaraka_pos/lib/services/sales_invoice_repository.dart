import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// Header metadata not represented by the current legacy sales_local columns.
/// The invoice itself remains in sales_local and its lines in sale_lines_local.
class SalesInvoiceLineInput {
  const SalesInvoiceLineInput({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.productUnitId,
    required this.unitCode,
    required this.conversionFactor,
    this.itemCode,
    this.unit,
    this.expiryDate,
    this.specs,
    this.freeQuantity = 0,
    this.lineDiscount = 0,
    this.barcode,
    this.newPrice,
    this.percentage,
    this.notes,
    this.lineStatement,
    this.details,
  });

  final String productId;
  final String productName;
  final double quantity;
  final double unitPrice;
  final String? productUnitId;
  final String unitCode;
  final double conversionFactor;
  final String? itemCode;
  final String? unit;
  final String? expiryDate;
  final String? specs;
  final double freeQuantity;
  final double lineDiscount;
  final String? barcode;
  final double? newPrice;
  final double? percentage;
  final String? notes;
  final String? lineStatement;
  final String? details;

  double get grossTotal => SalesInvoiceDraft.roundMoney(quantity * unitPrice);
  double get netTotal => SalesInvoiceDraft.roundMoney(
    grossTotal - SalesInvoiceDraft.roundMoney(lineDiscount),
  );
}

class SalesInvoiceDraft {
  const SalesInvoiceDraft({
    required this.clientTransactionId,
    required this.occurredAt,
    required this.paymentMethod,
    required this.currencyCode,
    required this.lines,
    this.exchangeRate,
    this.referenceNumber,
    this.cashBox,
    this.customerName,
    this.customerId,
    this.customerAccount,
    this.branchId,
    this.warehouseId,
    this.warehouseName,
    this.classification,
    this.shipping,
    this.address,
    this.department,
    this.costCenter,
    this.region,
    this.operationCode,
    this.attachmentsCount = 0,
    this.collector,
    this.salesperson,
    this.statement,
    this.expenses = 0,
    this.discount = 0,
    this.paidAmount,
    this.changeAmount = 0,
  });

  final String clientTransactionId;
  final String occurredAt;
  final String paymentMethod;
  final String currencyCode;
  final double? exchangeRate;
  final String? referenceNumber;
  final String? cashBox;
  final String? customerName;
  final String? customerId;
  final String? customerAccount;
  final String? branchId;
  final String? warehouseId;
  final String? warehouseName;
  final String? classification;
  final String? shipping;
  final String? address;
  final String? department;
  final String? costCenter;
  final String? region;
  final String? operationCode;
  final int attachmentsCount;
  final String? collector;
  final String? salesperson;
  final String? statement;
  final double expenses;
  final double discount;
  final double? paidAmount;
  final double changeAmount;
  final List<SalesInvoiceLineInput> lines;

  /// Rounds amounts to two decimal places (half away from zero).
  /// Currency minor-unit precision is fixed at two decimals for S.2.
  static double roundMoney(double value) {
    if (!value.isFinite) return value;
    final scaled = value * 100;
    if (!scaled.isFinite) return value;
    // Compensate for common IEEE-754 cases such as 1.005.
    final adjusted = scaled + (scaled.isNegative ? -1e-9 : 1e-9);
    return adjusted.roundToDouble() / 100;
  }

  double get subtotal =>
      roundMoney(lines.fold(0.0, (sum, line) => sum + line.grossTotal));

  double get lineDiscountTotal => roundMoney(
    lines.fold(0.0, (sum, line) => sum + roundMoney(line.lineDiscount)),
  );

  /// Invoice discount is limited to net goods, excluding additional expenses.
  double get discountableSubtotal => roundMoney(subtotal - lineDiscountTotal);

  double get amountBeforeInvoiceDiscount =>
      roundMoney(discountableSubtotal + roundMoney(expenses));

  double get total =>
      roundMoney(amountBeforeInvoiceDiscount - roundMoney(discount));

  /// Rate convention: 1 invoice-currency unit equals [exchangeRate] base-currency units.
  /// The saved invoice total remains in invoice currency; currency + rate preserve derivability.
  double? get totalInBaseCurrency {
    final rate = exchangeRate;
    if (rate == null || !rate.isFinite || rate <= 0) return null;
    return roundMoney(total * rate);
  }
}

class SalesInvoiceSaveResult {
  const SalesInvoiceSaveResult({
    required this.id,
    required this.invoiceNumber,
    required this.total,
    required this.replayed,
  });

  final String id;
  final String invoiceNumber;
  final double total;
  final bool replayed;
}

class SalesInvoiceRepository {
  SalesInvoiceRepository(this._db);

  final Database _db;
  static const Uuid _uuid = Uuid();
  static const String _stockQtyWarehouseId =
      '33333333-3333-3333-3333-333333333333';

  /// Lazily adds supplemental ERP-only fields without duplicating sales headers
  /// or lines, and without altering the POS sync/auth configuration.
  Future<void> _ensureMetadataTables() async {
    await _db.execute('''
      CREATE TABLE IF NOT EXISTS sales_invoice_metadata_local (
        sale_id TEXT PRIMARY KEY,
        reference_number TEXT,
        currency_code TEXT NOT NULL DEFAULT '1',
        exchange_rate REAL,
        cash_box TEXT,
        customer_account TEXT,
        warehouse_name TEXT,
        classification TEXT,
        shipping TEXT,
        address TEXT,
        department TEXT,
        cost_center TEXT,
        region TEXT,
        operation_code TEXT,
        attachments_count INTEGER NOT NULL DEFAULT 0,
        collector TEXT,
        salesperson TEXT,
        statement TEXT,
        expenses REAL NOT NULL DEFAULT 0,
        discount REAL NOT NULL DEFAULT 0
      )
    ''');
    await _db.execute('''
      CREATE TABLE IF NOT EXISTS sales_invoice_line_metadata_local (
        sale_line_id TEXT PRIMARY KEY,
        item_code TEXT,
        unit TEXT,
        expiry_date TEXT,
        specs TEXT,
        free_quantity REAL NOT NULL DEFAULT 0,
        line_discount REAL NOT NULL DEFAULT 0,
        barcode TEXT,
        new_price REAL,
        percentage REAL,
        notes TEXT,
        line_statement TEXT,
        details TEXT
      )
    ''');
  }

  /// User-scoped local cache of warehouse master data for offline invoice entry.
  /// Rows are refreshed only through the existing authenticated GraphQL client.
  Future<void> _ensureWarehouseCacheTable() async {
    await _db.execute('''
      CREATE TABLE IF NOT EXISTS sales_invoice_warehouses_cache_local (
        scope_user_id TEXT NOT NULL,
        id TEXT NOT NULL,
        branch_id TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        cached_at TEXT NOT NULL,
        PRIMARY KEY (scope_user_id, id),
        UNIQUE (scope_user_id, code)
      )
    ''');
  }

  Future<List<Map<String, dynamic>>> getCachedWarehouses({
    required String scopeUserId,
  }) async {
    await _ensureWarehouseCacheTable();
    return _db.query(
      'sales_invoice_warehouses_cache_local',
      where: 'scope_user_id = ?',
      whereArgs: [scopeUserId],
      orderBy: 'code COLLATE NOCASE ASC',
    );
  }

  /// Replaces this user's cache atomically, after a successful remote query.
  /// Invalid rows abort the refresh so the previous cache remains intact.
  Future<void> cacheWarehouses({
    required String scopeUserId,
    required List<Map<String, dynamic>> warehouses,
  }) async {
    if (scopeUserId.trim().isEmpty) {
      throw StateError('Warehouse cache scope user is required.');
    }
    final rows = <Map<String, Object?>>[];
    for (final warehouse in warehouses) {
      final id = warehouse['id']?.toString().trim() ?? '';
      final branchId = warehouse['branch_id']?.toString().trim() ?? '';
      final code = warehouse['code']?.toString().trim() ?? '';
      final name = warehouse['name']?.toString().trim() ?? '';
      if (id.isEmpty || branchId.isEmpty || code.isEmpty || name.isEmpty) {
        throw FormatException(
          'Remote warehouse row is missing id, branch_id, code, or name.',
        );
      }
      rows.add({
        'scope_user_id': scopeUserId,
        'id': id,
        'branch_id': branchId,
        'code': code,
        'name': name,
        'cached_at': DateTime.now().toUtc().toIso8601String(),
      });
    }

    await _ensureWarehouseCacheTable();
    await _db.transaction((txn) async {
      await txn.delete(
        'sales_invoice_warehouses_cache_local',
        where: 'scope_user_id = ?',
        whereArgs: [scopeUserId],
      );
      for (final row in rows) {
        await txn.insert(
          'sales_invoice_warehouses_cache_local',
          row,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      }
    });
  }

  Future<SalesInvoiceSaveResult> saveSalesInvoice(
    SalesInvoiceDraft draft,
  ) async {
    _validate(draft);
    await _ensureMetadataTables();

    final txId = draft.clientTransactionId.trim();

    return _db.transaction((txn) async {
      // Idempotent replay returns the committed document before any new writes.
      final existing = await txn.query(
        'sales_local',
        columns: ['id', 'invoice_number', 'total'],
        where: 'client_transaction_id = ?',
        whereArgs: [txId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final row = existing.first;
        return SalesInvoiceSaveResult(
          id: row['id'] as String,
          invoiceNumber: row['invoice_number'] as String,
          total: (row['total'] as num).toDouble(),
          replayed: true,
        );
      }

      final date = DateTime.parse(draft.occurredAt);
      final datePart =
          '${date.year.toString().padLeft(4, '0')}'
          '${date.month.toString().padLeft(2, '0')}'
          '${date.day.toString().padLeft(2, '0')}';

      final prefix = 'GM-$datePart-';
      final maxInvoiceRows = await txn.rawQuery(
        'SELECT invoice_number FROM sales_local '
        'WHERE invoice_number LIKE ? '
        'ORDER BY invoice_number DESC LIMIT 1',
        ['$prefix%'],
      );

      int nextSeq = 1;
      if (maxInvoiceRows.isNotEmpty) {
        final lastInvoice = maxInvoiceRows.first['invoice_number'] as String?;
        if (lastInvoice != null && lastInvoice.startsWith(prefix)) {
          final suffixStr = lastInvoice.substring(prefix.length);
          final parsed = int.tryParse(suffixStr);
          if (parsed != null) {
            nextSeq = parsed + 1;
          }
        }
      }
      final invoiceNumber = '$prefix${nextSeq.toString().padLeft(4, '0')}';

      // الرصيد المحلي الحالي مرتبط بمخزن واحد فقط.
      // نرفض أي مخزن آخر بدل خصم رصيد مخزن مختلف.
      if ((draft.warehouseId ?? '').trim() != _stockQtyWarehouseId) {
        throw StateError(
          'لا يمكن التحقق من المخزون المحلي للمخزن المحدد. '
          'الرصيد المحلي الحالي متاح للمخزن الرئيسي فقط.',
        );
      }

      // جمع احتياجات كل صنف قبل فحص الرصيد، بما يشمل
      // الكمية المجانية ومعامل تحويل الوحدة إلى وحدات الأساس.
      final requiredByProduct = <String, double>{};

      for (final line in draft.lines) {
        final productId = line.productId.trim();
        final requestedBaseQuantity =
            (line.quantity + line.freeQuantity) * line.conversionFactor;

        if (productId.isEmpty ||
            !requestedBaseQuantity.isFinite ||
            requestedBaseQuantity <= 0) {
          throw StateError('كمية المخزون المطلوبة للصنف غير صالحة.');
        }

        final combined =
            (requiredByProduct[productId] ?? 0.0) + requestedBaseQuantity;

        if (!combined.isFinite || combined <= 0) {
          throw StateError('إجمالي الكمية المطلوبة للصنف غير صالح.');
        }

        requiredByProduct[productId] = combined;
      }

      // فحص وخصم كل صنف داخل معاملة الفاتورة نفسها.
      for (final entry in requiredByProduct.entries) {
        final productRows = await txn.query(
          'products_local',
          columns: ['stock_qty'],
          where: 'id = ?',
          whereArgs: [entry.key],
          limit: 1,
        );

        if (productRows.isEmpty) {
          throw StateError('الصنف غير موجود في المخزون المحلي: ${entry.key}');
        }

        final rawStock = productRows.single['stock_qty'];

        // في الوضع الصارم، الرصيد المجهول لا يُعامل على أنه غير محدود.
        if (rawStock == null) {
          throw StateError('رصيد المخزون غير معروف للصنف: ${entry.key}');
        }

        final available = (rawStock as num).toDouble();
        final requiredQuantity = entry.value;

        if (!available.isFinite || available < requiredQuantity) {
          throw StateError(
            'المخزون غير كافٍ للصنف ${entry.key}. '
            'المتاح: $available، المطلوب: $requiredQuantity.',
          );
        }

        // شرط SQL يحمي الرصيد عند لحظة الخصم نفسها.
        final changed = await txn.rawUpdate(
          'UPDATE products_local '
          'SET stock_qty = stock_qty - ? '
          'WHERE id = ? '
          'AND stock_qty IS NOT NULL '
          'AND stock_qty >= ?',
          [requiredQuantity, entry.key, requiredQuantity],
        );

        if (changed != 1) {
          throw StateError(
            'تعذر خصم المخزون للصنف ${entry.key}. '
            'تغير الرصيد أو لم يعد كافيًا؛ أُلغيت المعاملة.',
          );
        }
      }

      final now = DateTime.now();
      final saleId = _uuid.v4();
      await txn.insert('economic_event_registry_local', {
        'client_transaction_id': txId,
        'event_type': 'SALE',
        'created_at': now.toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.insert('sales_local', {
        'id': saleId,
        'invoice_number': invoiceNumber,
        'client_transaction_id': txId,
        'total': draft.total,
        'status': 'erp_local_only',
        // An ERP invoice is not a POS register transaction; no open session is required.
        'branch_id': draft.branchId,
        'warehouse_id': draft.warehouseId,
        'customer_id': draft.customerId,
        'register_session_id': null,
        'occurred_at': date.toUtc().toIso8601String(),
        'created_at': now.toIso8601String(),
        'synced_at': null,
        'payment_method': draft.paymentMethod,
        'customer_name': draft.customerName,
        'paid_amount': draft.paidAmount,
        'change_amount': draft.changeAmount,
        'cashier_id': null,
      });

      await txn.insert('sales_invoice_metadata_local', {
        'sale_id': saleId,
        'reference_number': draft.referenceNumber,
        'currency_code': draft.currencyCode,
        'exchange_rate': draft.exchangeRate,
        'cash_box': draft.cashBox,
        'customer_account': draft.customerAccount,
        'warehouse_name': draft.warehouseName,
        'classification': draft.classification,
        'shipping': draft.shipping,
        'address': draft.address,
        'department': draft.department,
        'cost_center': draft.costCenter,
        'region': draft.region,
        'operation_code': draft.operationCode,
        'attachments_count': draft.attachmentsCount,
        'collector': draft.collector,
        'salesperson': draft.salesperson,
        'statement': draft.statement,
        'expenses': draft.expenses,
        'discount': draft.discount,
      });

      for (final line in draft.lines) {
        final saleLineId = _uuid.v4();
        await txn.insert('sale_lines_local', {
          'id': saleLineId,
          'sale_id': saleId,
          'product_id': line.productId,
          'product_name': line.productName,
          'quantity': line.quantity,
          'unit_price': line.unitPrice,
          'subtotal': line.grossTotal,
          'product_unit_id': line.productUnitId,
          'unit_code': line.unitCode,
          'conversion_factor': line.conversionFactor,
        });
        await txn.insert('sales_invoice_line_metadata_local', {
          'sale_line_id': saleLineId,
          'item_code': line.itemCode,
          'unit': line.unit,
          'expiry_date': line.expiryDate,
          'specs': line.specs,
          'free_quantity': line.freeQuantity,
          'line_discount': line.lineDiscount,
          'barcode': line.barcode,
          'new_price': line.newPrice,
          'percentage': line.percentage,
          'notes': line.notes,
          'line_statement': line.lineStatement,
          'details': line.details,
        });
      }

      if (!{
        'cash',
        'credit',
        'check',
      }.contains(draft.paymentMethod.trim().toLowerCase())) {
        throw StateError('نوع البيع غير صالح.');
      }

      final parsedOccurredAt = DateTime.parse(draft.occurredAt).toLocal();
      final today = DateTime.now();
      final occurredDay = DateTime(
        parsedOccurredAt.year,
        parsedOccurredAt.month,
        parsedOccurredAt.day,
      );
      final currentDay = DateTime(today.year, today.month, today.day);
      if (occurredDay.isAfter(currentDay)) {
        throw StateError('لا يمكن أن يكون تاريخ الفاتورة في المستقبل.');
      }

      return SalesInvoiceSaveResult(
        id: saleId,
        invoiceNumber: invoiceNumber,
        total: draft.total,
        replayed: false,
      );
    });
  }

  void _validate(SalesInvoiceDraft draft) {
    if (draft.clientTransactionId.trim().isEmpty) {
      throw StateError('معرّف معاملة الفاتورة مطلوب.');
    }
    if (DateTime.tryParse(draft.occurredAt) == null) {
      throw StateError('تاريخ فاتورة المبيعات غير صالح.');
    }

    // ضع هذا الشرط أولاً:
    final paymentMethod = draft.paymentMethod.trim().toLowerCase();
    if (!const {'cash', 'credit', 'check'}.contains(paymentMethod)) {
      throw StateError('نوع البيع غير صالح.');
    }

    // ثم يليه شرط العميل:
    final customerId = draft.customerId?.trim();
    if (paymentMethod != 'cash' && (customerId == null || customerId.isEmpty)) {
      throw StateError('اختيار العميل مطلوب في البيع الآجل أو الشيك.');
    }

    if (draft.lines.isEmpty) {
      throw StateError('لا يمكن حفظ فاتورة مبيعات بدون أصناف.');
    }
    if (draft.currencyCode.trim().isEmpty) {
      throw StateError('رمز العملة مطلوب.');
    }
    if (draft.warehouseId == null ||
        draft.warehouseId!.trim().isEmpty ||
        draft.branchId == null ||
        draft.branchId!.trim().isEmpty) {
      throw StateError('اختيار مخزن مرتبط بفرع مطلوب.');
    }
    if (!draft.expenses.isFinite ||
        !draft.discount.isFinite ||
        !draft.total.isFinite ||
        draft.exchangeRate == null ||
        !draft.exchangeRate!.isFinite ||
        draft.exchangeRate! <= 0 ||
        (draft.paidAmount != null &&
            (!draft.paidAmount!.isFinite || draft.paidAmount! < 0)) ||
        !draft.changeAmount.isFinite ||
        draft.changeAmount < 0 ||
        draft.expenses < 0 ||
        draft.discount < 0 ||
        draft.total < 0) {
      throw StateError('تحقق من المصاريف والخصم والصافي وسعر الصرف.');
    }
    for (final line in draft.lines) {
      if (line.productId.trim().isEmpty || line.productName.trim().isEmpty) {
        throw StateError('كل بند يجب أن يرتبط بصنف محدد.');
      }
      if (!line.quantity.isFinite ||
          !line.unitPrice.isFinite ||
          !line.conversionFactor.isFinite ||
          !line.freeQuantity.isFinite ||
          !line.lineDiscount.isFinite ||
          line.quantity <= 0 ||
          line.unitPrice < 0 ||
          line.conversionFactor <= 0 ||
          line.freeQuantity < 0 ||
          line.lineDiscount < 0 ||
          line.lineDiscount > line.grossTotal) {
        throw StateError('كمية أو سعر أو خصم أحد البنود غير صالح.');
      }
      if (line.quantity <= 0 ||
          line.unitPrice < 0 ||
          line.conversionFactor <= 0 ||
          line.freeQuantity < 0 ||
          line.lineDiscount < 0 ||
          line.lineDiscount > line.grossTotal) {
        throw StateError('كمية أو سعر أو خصم أحد البنود غير صالح.');
      }
    }
    if (SalesInvoiceDraft.roundMoney(draft.discount) >
        draft.discountableSubtotal) {
      throw StateError('خصم الفاتورة يتجاوز إجمالي البنود بعد خصومات البنود.');
    }
  }
}
