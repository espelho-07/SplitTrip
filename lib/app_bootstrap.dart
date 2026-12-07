import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config/app_config.dart';
import 'core/config/feature_flags.dart';
import 'core/config/supabase_config.dart';
import 'core/events/app_event_bus.dart';
import 'core/localization/app_language.dart';
import 'core/localization/app_localizations.dart';
import 'core/logging/diagnostic_logger.dart';
import 'core/network/api_client.dart';
import 'core/network/realtime_client.dart' as kith_realtime;
import 'core/payment/payment_service.dart';
import 'core/services/app_version_service.dart';
import 'core/services/background_sync_worker.dart';
import 'core/services/connectivity_service.dart';
import 'core/services/fcm_service.dart';
import 'core/services/kith_widget_service.dart';
import 'core/services/play_in_app_update_service.dart';
import 'core/services/security_lock_service.dart';
import 'core/theme/app_theme.dart';
import 'data/repositories/expense_repository.dart';
import 'data/repositories/trip_repository.dart';
import 'data/repositories/user_repository.dart';
import 'data/services/admin/admin_audit_service.dart';
import 'data/services/admin/admin_service.dart';
import 'data/services/admin/admin_user_service.dart';
import 'data/services/admin/analytics_service.dart';
import 'data/services/admin/announcement_service.dart';
import 'data/services/admin/feature_request_service.dart';
import 'data/services/admin/feedback_service.dart';
import 'data/services/auth_service.dart';
import 'data/services/local_migration_runner.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/p2p_sync_service.dart';
import 'data/services/sync_service.dart';
import 'data/sync/ble_gatt_sync_layer.dart';
import 'data/sync/cascade_offline_sync_orchestrator.dart';
import 'data/sync/nearby_lan_auto_layer.dart';
import 'domain/services/notification_service.dart';
import 'presentation/router/app_router.dart';
import 'presentation/viewmodels/add_expense_viewmodel.dart';
import 'presentation/viewmodels/admin/admin_announcements_viewmodel.dart';
import 'presentation/viewmodels/admin/admin_audit_logs_viewmodel.dart';
import 'presentation/viewmodels/admin/admin_dashboard_viewmodel.dart';
import 'presentation/viewmodels/admin/admin_feedback_viewmodel.dart';
import 'presentation/viewmodels/admin/admin_users_viewmodel.dart';
import 'presentation/viewmodels/auth_viewmodel.dart';
import 'presentation/viewmodels/create_trip_viewmodel.dart';
import 'presentation/viewmodels/currency_viewmodel.dart';
import 'presentation/viewmodels/home_viewmodel.dart';
import 'presentation/viewmodels/join_trip_viewmodel.dart';
import 'presentation/viewmodels/locale_viewmodel.dart';
import 'presentation/viewmodels/theme_viewmodel.dart';
import 'presentation/viewmodels/trip_detail_viewmodel.dart';
import 'presentation/viewmodels/version_viewmodel.dart';
import 'presentation/views/security/app_lock_screen.dart';

/// Shared application bootstrap parameterized by [flavor] (`AppFlavor.main` vs `AppFlavor.beta`).
///
/// Cold-start critical path keeps only `WidgetsFlutterBinding.ensureInitialized()`,
/// overlay style, and local SQLite/SharedPreferences hydration before `runApp()`.
/// Heavy SDKs (Firebase/FCM, Supabase, Workmanager, BLE/P2P, version checks) are
/// deferred into `addPostFrameCallback` so the first frame renders immediately.
Future<void> bootstrapAndRunKithApp(AppFlavor flavor) async {
  WidgetsFlutterBinding.ensureInitialized();
  AppConfig.setFlavor(flavor);

  // Bound decoded image cache to 64 MB for low-RAM Android devices.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;

  // Capture unhandled Flutter & platform errors into DiagnosticLogger.
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    DiagnosticLogger.instance.logUnhandledError(
      source: 'FLUTTER_ERROR',
      error: details.exception,
      stackTrace: details.stack,
    );
    if (previousOnError != null) {
      previousOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    DiagnosticLogger.instance.logUnhandledError(
      source: 'PLATFORM_DISPATCHER',
      error: error,
      stackTrace: stack,
    );
    return kReleaseMode;
  };

  // Set immersive system overlays
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );

  // Initialize Local-First Persistent Storage & Services (WAL SQLite + SharedPreferences)
  final storageService = await LocalStorageService.init();
  final migrationRunner = LocalMigrationRunner(storageService);
  if (storageService.databaseService?.isMigratedFromSharedPreferences() != true) {
    await migrationRunner.runPendingMigrations();
  }

  final savedServerUrl = storageService.getSavedServerUrl();
  if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
    AppConfig.setCustomServerUrl(savedServerUrl);
  }

  // Initialize Feature Flags Engine (flavor defaults + locally cached remote overrides)
  final featureFlags = FeatureFlags(
    flavor: flavor,
    storage: storageService,
  );
  FeatureFlags.setInstance(featureFlags);

  // Initialize Networking & Realtime Clients (defer WebSocket connect until post-frame)
  final apiClient = ApiClient();
  final realtimeClient = kith_realtime.RealtimeClient();

  final syncService = SyncService(storageService);
  final connectivityService = ConnectivityService(
    apiClient: apiClient,
    syncService: syncService,
  );
  ConnectivityService.setInstance(connectivityService);

  // Cross-ViewModel reactive event bus (wired into SyncService, cascade orchestrator, & repos)
  final appEventBus = AppEventBus();

  final p2pSyncService = P2PSyncService(storageService, syncService);

  // ── 4-Layer Cascade Offline Sync Engine ────────────────────────────────────
  final bleGattSyncLayer = BleGattSyncLayer(
    bleService: p2pSyncService.bleService,
    syncService: syncService,
    storage: storageService,
  );
  final nearbyLanAutoLayer = NearbyLanAutoLayer(
    p2pService: p2pSyncService,
    syncService: syncService,
    storage: storageService,
  );
  final cascadeOrchestrator = CascadeOfflineSyncOrchestrator(
    bleLayer: bleGattSyncLayer,
    lanLayer: nearbyLanAutoLayer,
    syncService: syncService,
    connectivity: connectivityService,
    storage: storageService,
    eventBus: appEventBus,
  );

  final authService = AuthService(
    storage: storageService,
    apiClient: apiClient,
    realtimeClient: realtimeClient,
  );

  // Initialize App Version Service & Version Management (wired with FeatureFlags)
  final appVersionService = AppVersionService(
    apiClient: apiClient,
    storage: storageService,
    syncService: syncService,
    featureFlags: featureFlags,
  );
  final playInAppUpdateService = PlayInAppUpdateService();

  // Initialize Production Security Lock Service
  final securityLockService = SecurityLockService(storageService);

  // Wire autonomous SyncService triggers (1: post-write, 2: connectivity restore + backoff,
  // 3: nearby BLE/P2P peer discovery, 4: app resume, 5: WorkManager / periodic sweep)
  syncService.attachEventBus(appEventBus);
  syncService.attachConnectivityService(connectivityService, apiClient: apiClient);
  syncService.attachAuthService(authService, apiClient: apiClient);
  syncService.attachNearbyPeerSyncTrigger(() => p2pSyncService.syncAllNearbyPeers());

  // Repositories
  final userRepo = UserRepository(authService: authService);
  final tripRepo = TripRepository(
    storage: storageService,
    syncService: syncService,
    apiClient: apiClient,
    realtimeClient: realtimeClient,
    eventBus: appEventBus,
    featureFlags: featureFlags,
    connectivityService: connectivityService,
    authService: authService,
  );
  final expenseRepo = ExpenseRepository(
    storage: storageService,
    syncService: syncService,
    apiClient: apiClient,
    realtimeClient: realtimeClient,
    eventBus: appEventBus,
    featureFlags: featureFlags,
    connectivityService: connectivityService,
  );

  apiClient.onConnectivityChanged = (isOnline) {
    connectivityService.reportConnectivity(isOnline);
    syncService.handleConnectivityChange(isOnline);
    if (!isOnline) {
      realtimeClient.disconnect();
    } else {
      if (!realtimeClient.isConnected) {
        realtimeClient.connect();
      }
    }
  };

  final widgetService = KithWidgetService(storage: storageService);
  widgetService.onDeepLinkReceived = (deepLinkUri) {
    AppRouter.handleDeepLink(deepLinkUri);
  };

  // Initialize Notification Service (local wiring deferred until post-frame)
  final notificationService = NotificationService(storageService, realtimeClient);

  // Initialize Firebase Cloud Messaging service for background/terminated push delivery
  final fcmService = FcmService(
    apiClient: apiClient,
    storage: storageService,
    notificationService: notificationService,
  );
  fcmService.onNavigate = (route) {
    AppRouter.router.go(route);
  };

  // Track BLE/P2P mesh runtime state against FeatureFlags.enableBleMeshSync
  bool wasBleEnabled = featureFlags.enableBleMeshSync;
  featureFlags.addListener(() {
    final nowEnabled = featureFlags.enableBleMeshSync;
    if (nowEnabled != wasBleEnabled) {
      wasBleEnabled = nowEnabled;
      if (nowEnabled) {
        unawaited(p2pSyncService.start());
      } else {
        unawaited(p2pSyncService.stop());
      }
    }
  });

  // Defer non-critical SDK & background services until after first frame renders to maximize cold-start speed
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(() async {
      try {
        await Firebase.initializeApp();
        FcmService.registerBackgroundHandler();
        await fcmService.init();
      } catch (e) {
        debugPrint('[Firebase/FCM] Deferred init notice: $e');
      }
    }());
    if (SupabaseConfig.isConfigured) {
      unawaited(() async {
        try {
          await Supabase.initialize(
            url: SupabaseConfig.url,
            anonKey: SupabaseConfig.anonKey, // ignore: deprecated_member_use
          );
        } catch (e) {
          debugPrint('[Supabase] Deferred init notice: $e');
        }
      }());
    }
    realtimeClient.connect();
    unawaited(notificationService.init());
    unawaited(() async {
      try {
        await BackgroundSyncWorker.initialize();
        await BackgroundSyncWorker.registerPeriodicSync();
      } catch (e) {
        debugPrint('[WorkManager] Registration notice: $e');
      }
    }());
    syncService.startPeriodicSync(apiClient);
    if (featureFlags.enableOfflineMutations) {
      unawaited(syncService.flushOutbox(
        apiClient: apiClient,
        force: false,
        retryQuarantined: true,
      ));
    }
    if (featureFlags.enableBleMeshSync) {
      unawaited(p2pSyncService.start());
    }
    unawaited(appVersionService.checkVersion());
    unawaited(featureFlags.refreshFromRemote(
      apiClient: apiClient,
      fetchVersionEndpoint: false,
    ));
    unawaited(widgetService.checkInitialDeepLink());

    final currentUser = authService.getCurrentUser();
    if (currentUser != null) {
      if (!currentUser.hasKithId) {
        unawaited(authService.ensureCanonicalKithId());
      }
      final cachedTrips = tripRepo.getCachedTrips();
      unawaited(widgetService.syncSnapshot(
        currentUser: currentUser,
        trips: cachedTrips,
      ));
    } else {
      unawaited(widgetService.syncSnapshot(currentUser: null));
    }
  });

  // Initialize Administration Services
  final adminService = AdminService();
  final adminUserService = AdminUserService();
  final feedbackService = FeedbackService();
  final featureRequestService = FeatureRequestService();
  final announcementService = AnnouncementService();
  final adminAuditService = AdminAuditService();
  final analyticsService = AnalyticsService();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<FeatureFlags>.value(value: featureFlags),
        ChangeNotifierProvider<ConnectivityService>.value(value: connectivityService),
        Provider<AppEventBus>.value(value: appEventBus),
        Provider<LocalStorageService>.value(value: storageService),
        Provider<NotificationService>.value(value: notificationService),
        Provider<FcmService>.value(value: fcmService),
        Provider<kith_realtime.RealtimeClient>.value(value: realtimeClient),
        Provider<ApiClient>.value(value: apiClient),
        Provider<SyncService>.value(value: syncService),
        Provider<P2PSyncService>.value(value: p2pSyncService),
        ChangeNotifierProvider<CascadeOfflineSyncOrchestrator>.value(
          value: cascadeOrchestrator,
        ),
        Provider<LocalMigrationRunner>.value(value: migrationRunner),
        Provider<AppVersionService>.value(value: appVersionService),
        Provider<UserRepository>.value(value: userRepo),
        Provider<TripRepository>.value(value: tripRepo),
        Provider<ExpenseRepository>.value(value: expenseRepo),
        ChangeNotifierProvider<SecurityLockService>.value(value: securityLockService),
        ChangeNotifierProvider<KithWidgetService>.value(value: widgetService),
        ChangeNotifierProvider(create: (_) => PaymentService()),
        ChangeNotifierProvider(create: (_) => CurrencyViewModel(storage: storageService)),
        ChangeNotifierProvider(create: (_) => ThemeViewModel(storage: storageService)),
        ChangeNotifierProvider(create: (_) => LocaleViewModel(storage: storageService)),
        ChangeNotifierProvider(create: (_) => AuthViewModel(userRepo: userRepo)),
        ChangeNotifierProvider<PlayInAppUpdateService>.value(value: playInAppUpdateService),
        ChangeNotifierProvider(
          create: (_) => VersionViewModel(
            versionService: appVersionService,
            inAppUpdateService: playInAppUpdateService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => HomeViewModel(
            tripRepo: tripRepo,
            expenseRepo: expenseRepo,
            storage: storageService,
            realtimeClient: realtimeClient,
            eventBus: appEventBus,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => TripDetailViewModel(
            tripRepo: tripRepo,
            expenseRepo: expenseRepo,
            storage: storageService,
            realtimeClient: realtimeClient,
            eventBus: appEventBus,
            featureFlags: featureFlags,
            connectivityService: connectivityService,
          ),
        ),
        ChangeNotifierProvider(create: (_) => CreateTripViewModel(tripRepo: tripRepo)),
        ChangeNotifierProvider(create: (_) => JoinTripViewModel(tripRepo: tripRepo)),
        ChangeNotifierProvider(
          create: (_) => AddExpenseViewModel(
            expenseRepo: expenseRepo,
            featureFlags: featureFlags,
            connectivityService: connectivityService,
          ),
        ),
        Provider<AdminService>.value(value: adminService),
        Provider<AdminUserService>.value(value: adminUserService),
        Provider<FeedbackService>.value(value: feedbackService),
        Provider<FeatureRequestService>.value(value: featureRequestService),
        Provider<AnnouncementService>.value(value: announcementService),
        Provider<AdminAuditService>.value(value: adminAuditService),
        Provider<AnalyticsService>.value(value: analyticsService),
        ChangeNotifierProvider(
          create: (_) => AdminDashboardViewModel(
            adminService: adminService,
            analyticsService: analyticsService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => AdminUsersViewModel(
            userService: adminUserService,
            auditService: adminAuditService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => AdminFeedbackViewModel(
            feedbackService: feedbackService,
            auditService: adminAuditService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => AdminAnnouncementsViewModel(
            announcementService: announcementService,
            auditService: adminAuditService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => AdminAuditLogsViewModel(
            auditService: adminAuditService,
          ),
        ),
      ],
      child: const KithApp(),
    ),
  );
}

class KithApp extends StatefulWidget {
  const KithApp({super.key});

  @override
  State<KithApp> createState() => _KithAppState();
}

class _KithAppState extends State<KithApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    try {
      context.read<SyncService>().stopPeriodicSync();
    } catch (_) {}
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final security = context.read<SecurityLockService>();
      security.lock();
      try {
        final flags = context.read<FeatureFlags>();
        final syncService = context.read<SyncService>();
        final apiClient = context.read<ApiClient>();
        if (flags.enableOfflineMutations || syncService.pendingCount > 0) {
          unawaited(syncService.flushOutbox(
            apiClient: apiClient,
            force: false,
            retryQuarantined: false,
          ));
        }
      } catch (_) {}
    } else if (state == AppLifecycleState.resumed) {
      final versionVm = context.read<VersionViewModel>();
      versionVm.checkForUpdates();
      try {
        final flags = context.read<FeatureFlags>();
        final apiClient = context.read<ApiClient>();
        unawaited(flags.refreshFromRemote(
          apiClient: apiClient,
          fetchVersionEndpoint: false,
        ));
      } catch (_) {}
      try {
        final authVm = context.read<AuthViewModel>();
        unawaited(authVm.validateActiveSession());
      } catch (_) {}
      try {
        final syncService = context.read<SyncService>();
        final apiClient = context.read<ApiClient>();
        unawaited(syncService.onAppResumed(apiClient: apiClient));
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = context.select<ThemeViewModel, ThemeMode>((vm) => vm.themeMode);
    final locale = context.select<LocaleViewModel, Locale>((vm) => vm.locale);
    final isLocked = context.select<SecurityLockService, bool>((s) => s.isLocked);

    return MaterialApp.router(
      title: AppConfig.displayAppName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      locale: locale,
      supportedLocales: AppLanguage.values.map((l) => l.locale).toList(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: AppRouter.router,
      builder: (context, child) {
        return Stack(
          children: [
            ?child,
            if (isLocked) const AppLockScreen(),
          ],
        );
      },
    );
  }
}
