import 'dart:async';
import 'dart:io';

import 'widgets/main_menu_bar.dart';
import 'screens/reports/pos_activity_screen.dart';
import 'screens/reports/cash_activity_screen.dart';
import 'screens/reports/customer_activity_screen.dart';
import 'screens/reports/stock_balance_screen.dart';
import 'screens/about_screen.dart';
import 'services/auth_service.dart';
import 'services/user_sync_service.dart';
import 'screens/reports/expired_products_screen.dart';
import 'screens/reports/alerts_screen.dart';
import 'screens/settings/customers_manage_screen.dart';
import 'screens/settings/suppliers_manage_screen.dart';
import 'screens/settings/users_screen.dart';
import 'screens/settings/categories_tree_screen.dart';
import 'screens/settings/product_import_screen.dart';
import 'screens/settings/product_card_screen.dart';

import 'package:flutter/material.dart';
import 'package:graphql/client.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'core/env.dart';
import 'services/graphql_client_service.dart';
import 'screens/operations/erp_sales_invoice_screen.dart';
import 'db/local_db.dart';
import 'screens/login_screen.dart';
import 'screens/sale_screen.dart';
import 'widgets/close_session_dialog.dart';
import 'widgets/opening_cash_dialog.dart';
import 'widgets/theme_picker_dialog.dart';
import 'sync/sync_manager.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';
import 'core/app_initializer.dart';
import 'core/app_constants.dart';
import 'core/bootstrap/bootstrap_result.dart';
import 'screens/splash_screen.dart';
import 'screens/operations/sale_return_screen.dart';
import 'screens/operations/purchase_invoice_screen.dart';

import 'core/bootstrap/health_check_bootstrapper.dart';
import 'core/bootstrap/sync_bootstrapper.dart';
import 'models/sidebar_item.dart';

class _AbortReferenceUpdate implements Exception {}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Env.load();
  await GraphQLClientService.instance.initialize();
  await LocalDatabase.instance.database;
  await ThemeProvider.instance.load();
  runApp(const AlbarakaApp());
}

GraphQLClient get gqlClient => GraphQLClientService.instance.client;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

class AlbarakaApp extends StatefulWidget {
  const AlbarakaApp({super.key});

  @override
  State<AlbarakaApp> createState() => _AlbarakaAppState();
}

class _AlbarakaAppState extends State<AlbarakaApp> {
  final navigatorKey = GlobalKey<NavigatorState>();
  bool _checking = true;
  bool _loggedIn = false;

  // v9.4.6: Bootstrap state
  BootstrapResult? _bootstrapResult;
  bool _bootstrapRunning = true;

  @override
  void initState() {
    super.initState();
    _runBootstrap();
    _checkSession();
  }

  /// v9.4.6: تشغيل AppInitializer (non-blocking)
  Future<void> _runBootstrap() async {
    final result = await AppInitializer.instance.run(client: gqlClient);
    if (!mounted) return;
    setState(() {
      _bootstrapResult = result;
      _bootstrapRunning = false;
    });
    debugPrint('[Main] Bootstrap result: $result');
  }

  Future<void> _checkSession() async {
    try {
      final db = await LocalDatabase.instance.database;
      final rows = await db.query(
        'drafts_local',
        where: 'key = ?',
        whereArgs: ['current_user_id'],
        limit: 1,
      );
      if (!mounted) return;

      final hasUser =
          rows.isNotEmpty &&
          (rows.first['value'] as String?)?.isNotEmpty == true;

      setState(() {
        _loggedIn = false;
        _checking = false;
      });

      if (hasUser) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await _onLoginSuccess();
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _checking = false);
    }
  }

  Future<void> _onLoginSuccess() async {
    final db = await LocalDatabase.instance.database;
    final rows = await db.query(
      'drafts_local',
      where: 'key = ?',
      whereArgs: ['current_user_id'],
      limit: 1,
    );
    if (rows.isEmpty) {
      if (!mounted) return;
      setState(() => _loggedIn = true);
      return;
    }
    final cashierId = rows.first['value'] as String;

    final active = await LocalDatabase.instance.getActiveSession();
    if (active != null && active['cashier_id'] == cashierId) {
      if (!mounted) return;
      setState(() => _loggedIn = true);
      return;
    }

    if (!mounted) return;
    final navCtx = navigatorKey.currentContext;
    if (navCtx == null) {
      debugPrint('[Login] navCtx is null');
      if (!mounted) return;
      setState(() => _loggedIn = true);
      return;
    }
    if (!navCtx.mounted) return;
    final openingCash = await showDialog<double>(
      context: navCtx,
      barrierDismissible: false,
      builder: (_) => const OpeningCashDialog(),
    );

    if (openingCash == null) return;

    try {
      await LocalDatabase.instance.openSession(
        cashierId: cashierId,
        openingCash: openingCash,
        cashRegisterId: LocalDatabase.kCashRegisterId,
        posDeviceId: LocalDatabase.kPosDeviceId,
        branchId: LocalDatabase.kBranchId,
        warehouseId: LocalDatabase.kWarehouseId,
      );
    } catch (e) {
      debugPrint('[Login] openSession failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(navigatorKey.currentContext ?? context)
          .showSnackBar(SnackBar(content: Text('openSession failed: $e')));
      return;
    }

    if (!mounted) return;
    setState(() => _loggedIn = true);
  }

  Future<void> _logout() async {
    try {
      final db = await LocalDatabase.instance.database;
      await db.delete(
        'drafts_local',
        where: 'key = ?',
        whereArgs: ['current_user_id'],
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() => _loggedIn = false);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ThemeProvider.instance.revision,
      builder: (context, themeId, _) {
        return ValueListenableBuilder<ThemeMode>(
          valueListenable: ThemeProvider.instance.themeMode,
          builder: (context, themeMode, _) {
            final preset = ThemeProvider.instance.current;
            return MaterialApp(
              navigatorKey: navigatorKey,
              title: 'Albaraka',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.build(preset, Brightness.light),
              darkTheme: AppTheme.build(preset, Brightness.dark),
              themeMode: themeMode,
              locale: const Locale('ar'),
              builder: (context, child) {
                return Directionality(
                  textDirection: TextDirection.rtl,
                  child: child ?? const SizedBox.shrink(),
                );
              },
              home: _buildHome(),
            );
          },
        );
      },
    );
  }

  Widget _buildHome() {
    // v9.4.6: عرض SplashScreen أثناء Bootstrap
    if (_bootstrapRunning) {
      return SplashScreen(result: _bootstrapResult);
    }

    // Bootstrap فشل — Splash مع زر إعادة
    if (_bootstrapResult != null &&
        _bootstrapResult!.status == BootstrapStatus.failed) {
      return SplashScreen(
        result: _bootstrapResult,
        onRetry: () {
          setState(() {
            _bootstrapRunning = true;
            _bootstrapResult = null;
          });
          _runBootstrap();
        },
      );
    }

    // Bootstrap تم — نتحقق من الجلسة
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_loggedIn) {
      return LoginScreen(onLoginSuccess: _onLoginSuccess);
    }
    return HomePage(onLogout: _logout);
  }
}

// =============================================================================
// HomePage — v8.1/6 (نمط البركة)
// =============================================================================
class HomePage extends StatefulWidget {
  final VoidCallback? onLogout;
  const HomePage({super.key, this.onLogout});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // هوية بصرية فقط (من الشعار) — الألوان التفاعلية من الثيم.
  static const Color kBrandGreen = Color(0xFF0D4722);
  static const Color kBrandGold = Color(0xFFD4AF37);
  static const String kBranchName = 'الفرع الرئيسي';
  static const String kVersion = AppConstants.kVersion;

  // ------------ State ------------
  String? _cashierName;
  List<Map<String, dynamic>> _currencies = [];
  bool _loading = true;
  String? _syncError;
  bool _syncing = false;
  bool _cloudInProgress = false;
  int? _runningSessionVersion;
  int? _pendingSessionVersion;
  int _pendingSales = 0;

  // v8.3.8.x-FIX8: مؤقت لفحص النت دورياً
  Timer? _netTimer;

  @override
  void initState() {
    super.initState();
    _loadCashierName();
    _refreshPendingCount();
    _startNetTimer();
    AuthService.instance.sessionVersion.addListener(_onSessionChanged);

    if (AuthService.instance.hasActiveSession) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runCloudPipeline();
      });
    } else {
      _loadLocalInitial();
    }
  }

  /// v8.3.8.x-FIX8: يبدأ مؤقتاً لفحص النت كل 5 ثوان
  void _startNetTimer() {
    _netTimer?.cancel();
    _netTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!mounted || !AuthService.instance.hasActiveSession) return;
      final online = await _checkNetwork();
      if (!mounted) return;
      final newError = online
          ? null
          : "لا يوجد إنترنت — نعرض البيانات المحفوظة";
      if (_syncError != newError) {
        setState(() => _syncError = newError);
        debugPrint("[NET_TIMER] online=" + online.toString());
      }
    });
  }

  @override
  void dispose() {
    AuthService.instance.sessionVersion.removeListener(_onSessionChanged);
    _netTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadLocalInitial() async {
    final local = await LocalDatabase.instance.getAllCurrencies();
    if (!mounted) return;
    setState(() {
      _currencies = local;
      _loading = false;
    });
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (AuthService.instance.hasActiveSession) {
      _runCloudPipeline();
    }
  }

  bool _isCurrentFor(int v) =>
      AuthService.instance.sessionVersion.value == v &&
      AuthService.instance.hasActiveSession;

  Future<void> _runCloudPipeline() async {
    if (!AuthService.instance.hasActiveSession) return;
    final myVersion = AuthService.instance.sessionVersion.value;

    if (_cloudInProgress) {
      if (_runningSessionVersion == myVersion) {
        debugPrint('[CloudPipeline] dedupe v=' + myVersion.toString());
        return;
      }
      _pendingSessionVersion = myVersion;
      debugPrint('[CloudPipeline] queued v=' + myVersion.toString());
      return;
    }

    _cloudInProgress = true;
    _runningSessionVersion = myVersion;
    try {
      await _loadPermissions();
      if (!_isCurrentFor(myVersion)) return;

      await _loadLocalThenSync();
      if (!_isCurrentFor(myVersion)) return;
      try {
        final db = await LocalDatabase.instance.database;
        if (!_isCurrentFor(myVersion)) return;
        final health = await HealthCheckBootstrapper(
          client: gqlClient,
          db: db,
        ).run();
        if (!_isCurrentFor(myVersion)) return;
        if (!health.isOnline) return;
        await SyncBootstrapper(client: gqlClient, db: db).run(enabled: true);
      } catch (e) {
        debugPrint('[CloudPipeline] health/sync error: ' + e.toString());
      }
    } finally {
      _cloudInProgress = false;
      final finishedVersion = _runningSessionVersion;
      _runningSessionVersion = null;
      final queued = _pendingSessionVersion;
      _pendingSessionVersion = null;
      if (queued != null && queued != finishedVersion) {
        if (AuthService.instance.sessionVersion.value == queued &&
            AuthService.instance.hasActiveSession) {
          Future.microtask(() => _runCloudPipeline());
        }
      }
    }
  }

  Future<void> _loadPermissions() async {
    if (!AuthService.instance.hasActiveSession) {
      debugPrint('[PERMS] Skipped (no session)');
      return;
    }

    final myVersion = AuthService.instance.sessionVersion.value;

    try {
      await AuthService.instance.loadForCurrentUser(gqlClient);

      if (!_isCurrentFor(myVersion)) {
        debugPrint(
          '[PERMS] Discarded result (session changed '
          'v=$myVersion -> ${AuthService.instance.sessionVersion.value})',
        );
        return;
      }

      final a = AuthService.instance;

      debugPrint(
        '[PERMS] role=${a.roleName} count=${a.permissions.length} '
        'legacySalesCreate=${a.has("sales.create")} '
        'opsSalesInvoiceCreate=${a.has("ops.sales_invoice.create")} '
        'legacySalesReturn=${a.has("sales.return")} '
        'opsSalesReturnCreate=${a.has("ops.sales_return.create")} '
        'hasUsers=${a.has("settings.users")} '
        'hasSec=${a.has("sec.user_permissions")}',
      );
    } catch (e) {
      debugPrint('Auth load error: $e');
    }

    if (!mounted) return;
    if (!_isCurrentFor(myVersion)) return;

    setState(() {});
  }

  // ------------ Data ------------
  Future<void> _loadCashierName() async {
    final n = await LocalDatabase.instance.getCurrentUserName();
    if (mounted) setState(() => _cashierName = n);
  }

  Future<void> _refreshPendingCount() async {
    final count = await LocalDatabase.instance.countPendingSales();
    if (!mounted) return;
    setState(() => _pendingSales = count);
  }

  /// v8.3.8.x-FIX4: فحص شبكة صريح — لا يعتمد على Hasura
  Future<bool> _checkNetwork() async {
    try {
      final sock = await Socket.connect(
        Env.hasuraHost,
        443,
        timeout: const Duration(seconds: 3),
      );
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadLocalThenSync() async {
    if (!AuthService.instance.hasActiveSession) {
      debugPrint('[CLOUD_SKIP] no session at entry');
      await _refreshPendingCount();
      return;
    }
    final v0 = AuthService.instance.sessionVersion.value;

    final local = await LocalDatabase.instance.getAllCurrencies();
    if (!_isCurrentFor(v0)) return;
    final online = await _checkNetwork();
    if (!_isCurrentFor(v0)) return;
    debugPrint("[NET_CHECK] online=" + online.toString());
    if (mounted) {
      setState(() {
        _syncError = online ? null : "لا يوجد إنترنت — نعرض البيانات المحفوظة";
      });
    }

    if (!mounted) return;
    setState(() {
      _currencies = local;
      _loading = false;
    });

    if (!_isCurrentFor(v0)) return;

    setState(() => _syncing = true);
    try {
      try {
        await SyncManager.instance.syncPendingSessions(gqlClient);
        if (!_isCurrentFor(v0)) return;
        await SyncManager.instance.syncPendingCustomers(gqlClient);
        if (!_isCurrentFor(v0)) return;
        final syncEarly = await SyncManager.instance.syncPendingSales(
          gqlClient,
        );
        if (!_isCurrentFor(v0)) return;
        await _refreshPendingCount();
        debugPrint(
          "[SYNC_EARLY] synced=" +
              syncEarly.synced.toString() +
              " failed=" +
              syncEarly.failed.toString(),
        );
        if (syncEarly.synced > 0 && mounted) {
          ScaffoldMessenger.of(navigatorKey.currentContext ?? context)
              .showSnackBar(
                SnackBar(
                  content: Text(
                    "تمت مزامنة " + syncEarly.synced.toString() + " فاتورة",
                  ),
                  backgroundColor: Colors.green.shade700,
                ),
              );
        }
      } catch (e2, st2) {
        debugPrint("[SYNC_EARLY_ERROR] " + e2.toString());
        debugPrint("[SYNC_EARLY_STACK] " + st2.toString());
        final earlyIsNet =
            e2.toString().contains("SocketException") ||
            e2.toString().contains("Failed host lookup") ||
            e2.toString().contains("ClientException") ||
            e2.toString().contains("TimeoutException");
        if (mounted) {
          setState(() {
            _syncError = earlyIsNet
                ? "لا يوجد إنترنت — نعرض البيانات المحفوظة"
                : null;
          });
        }
      }

      if (!_isCurrentFor(v0)) return;

      try {
        final result = await gqlClient.query(
          QueryOptions(
            document: gql('''
              query {
                currencies { id code name exchange_rate }
                categories { slug name }
                customers { id code name account_number phone credit_limit notes is_active }
                products {
                  id name sku standard_cost sale_price
                  category { slug }
                  product_units { id unit_code conversion_factor is_default }
                  stock_balances(where: {warehouse_id: {_eq: "33333333-3333-3333-3333-333333333333"}}) { quantity }
                }
              }
            '''),
            fetchPolicy: FetchPolicy.networkOnly,
          ),
        );
        if (!_isCurrentFor(v0)) return;
        if (result.hasException) throw Exception(result.exception.toString());

        final currenciesList =
            (result.data?["currencies"] as List<dynamic>? ?? [])
                .cast<Map<String, dynamic>>();
        final categoriesList =
            (result.data?["categories"] as List<dynamic>? ?? [])
                .cast<Map<String, dynamic>>();
        final customersList =
            (result.data?["customers"] as List<dynamic>? ?? [])
                .cast<Map<String, dynamic>>();
        final productsRaw = result.data?["products"] as List<dynamic>? ?? [];

        final productsList = <Map<String, dynamic>>[];
        final unitsList = <Map<String, dynamic>>[];
        for (final p in productsRaw) {
          final cat = p["category"];
          final categorySlug = (cat is Map) ? cat["slug"] : null;
          final stocks = (p["stock_balances"] as List<dynamic>? ?? []);
          final stockQty = stocks.isNotEmpty ? stocks.first["quantity"] : null;
          final units = (p["product_units"] as List<dynamic>? ?? []);
          final defaultUnit = units.firstWhere(
            (u) => u["is_default"] == true,
            orElse: () => units.isNotEmpty ? units.first : null,
          );
          productsList.add({
            "id": p["id"],
            "name": p["name"],
            "sku": p["sku"],
            "standard_cost": p["standard_cost"],
            "sale_price": p["sale_price"],
            "unit_id": defaultUnit != null ? defaultUnit["unit_code"] : null,
            "category_slug": categorySlug,
            "stock_qty": stockQty,
          });
          for (final u in units) {
            unitsList.add({
              "id": u["id"],
              "product_id": p["id"],
              "unit_code": u["unit_code"],
              "conversion_factor": u["conversion_factor"],
              "is_default": u["is_default"] == true ? 1 : 0,
            });
          }
        }

        if (!_isCurrentFor(v0)) return;

        final db = await LocalDatabase.instance.database;
        try {
          await db.transaction((txn) async {
            if (!_isCurrentFor(v0)) throw _AbortReferenceUpdate();
            await LocalDatabase.instance.upsertCurrencies(
              currenciesList,
              txn: txn,
            );
            if (!_isCurrentFor(v0)) throw _AbortReferenceUpdate();
            await LocalDatabase.instance.upsertCategories(
              categoriesList,
              txn: txn,
            );
            if (!_isCurrentFor(v0)) throw _AbortReferenceUpdate();
            await LocalDatabase.instance.upsertCustomers(
              customersList,
              txn: txn,
            );
            if (!_isCurrentFor(v0)) throw _AbortReferenceUpdate();
            await LocalDatabase.instance.upsertProducts(productsList, txn: txn);
            if (!_isCurrentFor(v0)) throw _AbortReferenceUpdate();
            await LocalDatabase.instance.upsertProductUnits(
              unitsList,
              txn: txn,
            );
            if (!_isCurrentFor(v0)) throw _AbortReferenceUpdate();
          });

          if (!_isCurrentFor(v0)) return;

          final refreshed = await LocalDatabase.instance.getAllCurrencies();

          if (!_isCurrentFor(v0)) return;

          if (mounted) {
            setState(() {
              _currencies = refreshed;
              _syncError = null;
            });
          }
        } on _AbortReferenceUpdate {
          debugPrint('[CloudSync] Aborted reference update (session changed)');
          return;
        }
      } catch (e) {
        final msg = e.toString();
        debugPrint('[BIG_QUERY_ERROR] ' + msg);
        if (mounted) {
          setState(
            () =>
                _syncError = msg.contains("SocketException") ? "offline" : null,
          );
        }
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _manualSync() async {
    if (!AuthService.instance.hasActiveSession) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تسجيل الدخول مطلوب للمزامنة')),
        );
      }
      return;
    }
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncError = null;
    });

    // 1. Sync sales and sessions (existing logic)
    await _loadLocalThenSync();
    await _refreshPendingCount();

    // 2. Sync user permissions (new)
    try {
      final result = await UserSyncService.syncUserPermissions(gqlClient);
      debugPrint('User permissions sync: ${result.message}');
      if (!result.success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.message), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      debugPrint('User permissions sync error: $e');
    }

    if (mounted) setState(() => _syncing = false);
  }

  Future<void> _closeSession() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const CloseSessionDialog(),
    );
    if (confirmed != true) return;
    if (!mounted) return;
    widget.onLogout?.call();
  }

  Future<void> _onLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسجيل خروج'),
        content: const Text('هل تريد تسجيل الخروج؟\n(الوردية ستبقى مفتوحة)'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('خروج'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      widget.onLogout?.call();
    }
  }

  Future<void> _openSaleScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SaleScreen()),
    );
    await _refreshPendingCount();
  }

  void _comingSoon(String label) {
    ScaffoldMessenger.of(navigatorKey.currentContext ?? context).showSnackBar(
      SnackBar(
        content: Text('«$label» قريباً في المرحلة القادمة'),
        backgroundColor: Colors.blueGrey,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ------------ Build ------------

  Future<void> _openErpSalesInvoice() async {
    final auth = AuthService.instance;
    final role = (auth.roleName ?? '').trim().toLowerCase().replaceAll(
      RegExp(r'[\s-]+'),
      '_',
    );
    final isGeneralManager = <String>{
      'general_manager',
      'generalmanager',
      'gm',
    }.contains(role);

    if (!auth.has('ops.sales_invoice.create') || !isGeneralManager) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u063A\u064A\u0631 \u0645\u0635\u0631\u062D \u0644\u0641\u0627\u062A\u0648\u0631\u0629 \u0645\u0628\u064A\u0639\u0627\u062A \u0627\u0644\u0645\u062F\u064A\u0631 \u0627\u0644\u0639\u0627\u0645',
          ),
        ),
      );
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ErpSalesInvoiceScreen()),
    );
    await _refreshPendingCount();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Column(
        children: [
          MainMenuBar(
            onNewSale: _openSaleScreen,
            onOpenSaleReturn: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SaleReturnScreen()),
              );
            },
            onOpenPurchaseInvoice: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const PurchaseInvoiceScreen(),
                ),
              );
            },
            onSync: _manualSync,
            onCloseSession: _closeSession,
            onLogout: _onLogout,
            onOpenPosReport: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PosActivityScreen()),
            ),
            onOpenCashReport: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CashActivityScreen()),
            ),
            onOpenCustomerReport: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CustomerActivityScreen()),
            ),
            onOpenProductCard: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProductCardScreen()),
            ),
            onOpenStockBalance: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StockBalanceScreen()),
            ),
            onOpenProductsManage: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StockBalanceScreen()),
            ),
            onOpenAbout: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const AboutScreen())),
            onOpenExpired: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ExpiredProductsScreen()),
            ),
            onOpenAlerts: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const AlertsScreen())),
            onOpenCategoriesTree: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CategoriesTreeScreen()),
            ),
            onOpenProductImport: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProductImportScreen()),
            ),
            // [REMOVED v8.3.8.x] onOpenProductList — duplicate of onOpenProductsManage
            onOpenCustomersManage: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const CustomersManageScreen()),
            ),
            onOpenSuppliersManage: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SuppliersManageScreen()),
            ),
            onOpenThemes: () => ThemePickerDialog.show(context),
            onOpenUsersManage: () {
              final allowed =
                  AuthService.instance.has('sec.user_permissions') ||
                  AuthService.instance.has('settings.users');
              if (!allowed) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      '\u063A\u064A\u0631 \u0645\u0635\u0631\u062D',
                    ),
                  ),
                );
                return;
              }
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UsersScreen()),
              );
            },
              onOpenErpSalesInvoice: _openErpSalesInvoice,
          ),
          Container(height: 2, color: kBrandGold),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: _buildCenter(theme)),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  child: _buildSidebar(theme),
                ),
              ],
            ),
          ),
          _buildStatusBar(theme),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 50),
        child: FloatingActionButton.extended(
          onPressed: _openSaleScreen,
          backgroundColor: kBrandGreen,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('فاتورة جديدة'),
        ),
      ),
    );
  }

  // ---------- 2) Sidebar (right) - v9.3 permission-filtered ----------
  bool _can(String slug) => AuthService.instance.has(slug);

  Widget _buildSidebar(ThemeData theme) {
    final allItems = <SidebarItem>[
      SidebarItem(
        '\u0641\u0627\u062a\u0648\u0631\u0629 \u062c\u062f\u064a\u062f\u0629',
        Icons.add_shopping_cart,
        _openSaleScreen,
        enabled: true,
        permission: 'ops.sales_invoice.create',
      ),
      SidebarItem(
        '\u0645\u0631\u062a\u062c\u0639 \u0645\u0628\u064a\u0639\u0627\u062a',
        Icons.remove_shopping_cart,
        () => _comingSoon('\u0627\u0644\u0645\u0631\u062a\u062c\u0639'),
        permission: 'ops.sales_return.create',
      ),
      SidebarItem(
        '\u0642\u0628\u0636 \u0646\u0642\u062f\u064a\u0629',
        Icons.monetization_on,
        () => _comingSoon('\u0627\u0644\u0642\u0628\u0636'),
        permission: 'sales.create',
      ),
      SidebarItem(
        '\u0635\u0631\u0641 \u0646\u0642\u062f\u064a\u0629',
        Icons.money_off,
        () => _comingSoon('\u0627\u0644\u0635\u0631\u0641'),
        permission: 'accounting.entry',
      ),
      SidebarItem(
        '\u0625\u0634\u0639\u0627\u0631 \u0628\u0646\u0643\u064a',
        Icons.account_balance,
        () => _comingSoon('\u0627\u0644\u0625\u0634\u0639\u0627\u0631'),
        permission: 'accounting.entry',
      ),
      SidebarItem(
        '\u0641\u0627\u062a\u0648\u0631\u0629 \u0645\u0634\u062a\u0631\u064a\u0627\u062a',
        Icons.shopping_bag,
        () => _comingSoon(
          '\u0627\u0644\u0645\u0634\u062a\u0631\u064a\u0627\u062a',
        ),
        permission: 'products.edit',
      ),
      SidebarItem(
        '\u0645\u0631\u062f\u0648\u062f \u0645\u0634\u062a\u0631\u064a\u0627\u062a',
        Icons.assignment_return,
        () => _comingSoon(
          '\u0645\u0631\u062f\u0648\u062f \u0627\u0644\u0645\u0634\u062a\u0631\u064a\u0627\u062a',
        ),
        permission: 'products.edit',
      ),
      SidebarItem(
        '\u062a\u0648\u0631\u064a\u062f \u0645\u062e\u0632\u0646\u064a',
        Icons.archive,
        () => _comingSoon('\u0627\u0644\u062a\u0648\u0631\u064a\u062f'),
        permission: 'products.edit',
      ),
      SidebarItem(
        '\u0635\u0631\u0641 \u0645\u062e\u0632\u0646\u064a',
        Icons.unarchive,
        () => _comingSoon(
          '\u0627\u0644\u0635\u0631\u0641 \u0627\u0644\u0645\u062e\u0632\u0646\u064a',
        ),
        permission: 'products.edit',
      ),
    ];

    final visible = filterSidebarItems(allItems, _can);

    if (visible.isEmpty) return const SizedBox.shrink();

    return Container(
      width: 112,
      color: theme.colorScheme.surface,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: visible.length,
        itemBuilder: (_, i) => _sidebarItem(theme, visible[i]),
      ),
    );
  }

  Widget _sidebarItem(ThemeData theme, SidebarItem it) {
    final enabled = it.enabled;
    return InkWell(
      onTap: enabled ? it.onTap : null,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Icon(
              it.icon,
              size: 28,
              color: enabled ? kBrandGold : theme.disabledColor,
            ),
            const SizedBox(height: 6),
            Text(
              it.label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: enabled
                    ? theme.colorScheme.primary
                    : theme.disabledColor,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 3) Center Area ----------
  Widget _buildCenter(ThemeData theme) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // دوائر زخرفية
        Positioned(
          top: -120,
          left: -120,
          child: Container(
            width: 360,
            height: 360,
            decoration: BoxDecoration(
              color: kBrandGreen.withValues(alpha: 0.05),
              shape: BoxShape.circle,
            ),
          ),
        ),
        Positioned(
          bottom: -150,
          right: -80,
          child: Container(
            width: 420,
            height: 420,
            decoration: BoxDecoration(
              color: kBrandGold.withValues(alpha: 0.06),
              shape: BoxShape.circle,
            ),
          ),
        ),

        // المحتوى
        SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(height: 8),
              _logoCircle(150, ring: true),
              const SizedBox(height: 16),
              Text(
                'بقالة وبهارات البركة',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 8),
              Container(width: 220, height: 3, color: kBrandGold),
              const SizedBox(height: 10),
              Text(
                'نظام نقاط البيع وإدارة المخزون',
                style: TextStyle(fontSize: 16, color: theme.hintColor),
              ),
              const SizedBox(height: 28),

              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                )
              else ...[
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  alignment: WrapAlignment.center,
                  children: [
                    _infoCard(theme, 'العملات', '${_currencies.length}'),
                    _infoCard(
                      theme,
                      'فواتير معلّقة',
                      '$_pendingSales',
                      color: _pendingSales > 0 ? Colors.orange : null,
                    ),
                    _infoCard(
                      theme,
                      'حالة الاتصال',
                      _syncError == null ? 'متصل' : 'أوفلاين',
                      color: _syncError == null ? Colors.green : Colors.orange,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                if (_currencies.isNotEmpty) _currenciesCard(theme),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ],
    );
  }

  Widget _infoCard(
    ThemeData theme,
    String label,
    String value, {
    Color? color,
  }) {
    return Container(
      width: 160,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: theme.hintColor)),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: color ?? theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _currenciesCard(ThemeData theme) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 640),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.monetization_on, color: kBrandGold),
              const SizedBox(width: 8),
              Text(
                'العملات المتاحة',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          ..._currencies.map((c) {
            final code = c['code']?.toString() ?? '';
            final name = c['name']?.toString() ?? '';
            final rate = c['exchange_rate']?.toString() ?? '';
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: kBrandGreen.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      code,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: kBrandGreen,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(name)),
                  Text(
                    rate,
                    style: TextStyle(color: theme.hintColor, fontSize: 12),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // توقيت اليمن (UTC+3) — مستقل عن توقيت الجهاز
  DateTime _yemenNow() => DateTime.now().toUtc().add(const Duration(hours: 3));

  // ---------- 4) Status Bar ----------
  Widget _buildStatusBar(ThemeData theme) {
    final now = DateFormat('yyyy-MM-dd  HH:mm').format(_yemenNow());
    final offline = _syncError != null;
    return Container(
      height: 34,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Icon(Icons.person, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Text(_cashierName ?? '—', style: const TextStyle(fontSize: 12)),
          const SizedBox(width: 16),
          Icon(Icons.store, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          const Text(kBranchName, style: TextStyle(fontSize: 12)),
          const SizedBox(width: 16),
          Icon(
            Icons.circle,
            size: 10,
            color: offline ? Colors.orange : Colors.green,
          ),
          const SizedBox(width: 4),
          Text(
            offline ? 'أوفلاين' : 'متصل',
            style: const TextStyle(fontSize: 12),
          ),
          const Spacer(),
          Text(now, style: const TextStyle(fontSize: 12)),
          const SizedBox(width: 16),
          const Text(kVersion, style: TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  // ---------- Helpers ----------
  Widget _logoCircle(double size, {bool ring = false}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: ring ? Border.all(color: kBrandGold, width: 3) : null,
        boxShadow: ring
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: ClipOval(
        child: Image.asset(
          'assets/logo_color.png',
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) =>
              Icon(Icons.storefront, size: size * 0.5, color: kBrandGreen),
        ),
      ),
    );
  }
}
