import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
import 'core/services/secure_id_service.dart';
import 'core/services/security_lock_service.dart';
import 'core/theme/app_colors.dart';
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

/// Hard per-step ceiling during cold boot so slow SQLite WAL recovery,
/// Android Keystore reads, or offline backends never stall the first frame.
const Duration kStartupStepTimeout = Duration(milliseconds: 2500);

/// Shared application bootstrap parameterized by [flavor] (`AppFlavor.main` vs `AppFlavor.beta`).
///
/// Cold-start critical path keeps only `WidgetsFlutterBinding.ensureInitialized()`,
/// overlay style, and bounded local storage hydration before `runApp()`.
/// Heavy SDKs, remote session validation, NotificationService, and sync flush run
/// asynchronously inside `addPostFrameCallback` so the first frame renders immediately.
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

  // Register top-level background FCM handler before runApp() so Android can
  // wake the background isolate even when the app is killed or swiped away.
  try {
    FcmService.registerBackgroundHandler();
  } catch (e) {
    debugPrint('[FCM] Pre-runApp background handler registration notice: $e');
  }

  final rootWidget = await buildKithAppRoot(flavor);
  runApp(rootWidget);
}

/// Builds the configured [KithApp] dependency tree with immediate local-first routing
/// and strict [startupTimeout] guards around local storage, secure token reads,
/// notifications, and post-frame remote sync.
@visibleForTesting
Future<Widget> buildKithAppRoot(
  AppFlavor flavor, {
  Future<LocalStorageService> Function()? storageInitializer,
  Future<String?> Function(String accountId)? secureTokenReader,
  Future<void> Function()? notificationInitOverride,
  Future<void> Function()? remoteSyncOverride,
  Future<void> Function()? firebaseInitOverride,
  ApiClient? apiClientOverride,
  ConnectivityService Function(ApiClient apiClient, SyncService syncService)?
      connectivityServiceFactory,
  GlobalKey<NavigatorState>? navigatorKeyOverride,
  bool enableExternalSdks = true,
  Duration startupTimeout = kStartupStepTimeout,
}) async {
  AppConfig.setFlavor(flavor);

  // 1. Initialize Local-First Storage with strict 2.5s ceiling & bare SharedPreferences fallback
  late LocalStorageService storageService;
  try {
    final future = storageInitializer != null
        ? storageInitializer()
        : LocalStorageService.init(stepTimeout: startupTimeout);
    storageService = await future.timeout(startupTimeout);
  } catch (e) {
    debugPrint('[Bootstrap] Storage init fallback after timeout/error: $e');
    final prefs = await SharedPreferences.getInstance().timeout(startupTimeout);
    storageService = LocalStorageService(prefs);
  }

  final migrationRunner = LocalMigrationRunner(storageService);
  if (storageService.databaseService?.isMigratedFromSharedPreferences() != true) {
    try {
      await migrationRunner.runPendingMigrations().timeout(startupTimeout);
    } catch (e) {
      debugPrint('[Bootstrap] Local migration notice: $e');
    }
  }

  try {
    final savedServerUrl = storageService.getSavedServerUrl();
    if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
      AppConfig.setCustomServerUrl(savedServerUrl);
    }
  } catch (_) {}

  // Initialize Feature Flags Engine (flavor defaults + locally cached remote overrides)
  final featureFlags = FeatureFlags(
    flavor: flavor,
    storage: storageService,
  );
  FeatureFlags.setInstance(featureFlags);

  // Initialize Networking & Realtime Clients (defer WebSocket connect until post-frame)
  final apiClient = apiClientOverride ?? ApiClient();
  final realtimeClient = kith_realtime.RealtimeClient();

  // Pre-warm persisted auth token without ever letting Keystore hang cold boot
  try {
    final savedUserMap = storageService.getSavedUser();
    if (savedUserMap != null) {
      var token =
          savedUserMap['anonymousToken']?.toString() ??
          savedUserMap['token']?.toString() ??
          '';
      final accountId =
          savedUserMap['accountId']?.toString() ??
          savedUserMap['id']?.toString() ??
          '';
      if (token.isEmpty && accountId.isNotEmpty) {
        token = await (secureTokenReader != null
                ? secureTokenReader(accountId)
                : SecureIdService().getPersistedSessionToken(accountId))
            .timeout(startupTimeout, onTimeout: () => null) ??
            '';
      }
      if (token.isNotEmpty) {
        apiClient.setAuthToken(token);
        realtimeClient.setAuthToken(token);
      }
    }
  } catch (e) {
    debugPrint('[Bootstrap] Token pre-warm notice: $e');
  }

  // Configure immediate local-first entry route directly from local storage
  final initialRoute = AppRouter.configureInitialRouteFromStorage(storageService);
  final GoRouter? isolatedRouter = navigatorKeyOverride != null
      ? AppRouter.createRouter(
          initialLocation: initialRoute,
          customNavigatorKey: navigatorKeyOverride,
        )
      : null;

  final syncService = SyncService(storageService);
  final connectivityService = connectivityServiceFactory != null
      ? connectivityServiceFactory(apiClient, syncService)
      : ConnectivityService(
          apiClient: apiClient,
          syncService: syncService,
        );
  ConnectivityService.setInstance(connectivityService);

  // Cross-ViewModel reactive event bus (wired into SyncService, cascade orchestrator, & repos)
  final appEventBus = AppEventBus();

  final p2pSyncService = P2PSyncService(
    storageService,
    syncService,
    autoStartEnabled: enableExternalSdks,
  );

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
    if (isOnline) {
      connectivityService.reportConnectivity(true);
      syncService.handleConnectivityChange(true);
      if (!realtimeClient.isConnected) {
        realtimeClient.connect();
      }
      return;
    }

    // Never allow a cold-starting / 502 / 504 / timeout backend error to falsely
    // mark an active 5G/4G/Wi-Fi device offline. Re-verify via lightweight 2s probe first.
    unawaited(() async {
      final hasInternet = await connectivityService.refreshConnectivity(
        forceProbe: true,
      );
      if (!hasInternet) {
        syncService.handleConnectivityChange(false);
        realtimeClient.disconnect();
      }
    }());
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
    AppRouter.goSafely(route, routerOverride: isolatedRouter);
  };

  final authViewModel = AuthViewModel(userRepo: userRepo);

  // Track BLE/P2P mesh runtime state against FeatureFlags.enableBleMeshSync
  bool wasBleEnabled = featureFlags.enableBleMeshSync;
  featureFlags.addListener(() {
    final nowEnabled = featureFlags.enableBleMeshSync;
    if (nowEnabled != wasBleEnabled) {
      wasBleEnabled = nowEnabled;
      if (nowEnabled) {
        if (enableExternalSdks) {
          unawaited(p2pSyncService.start());
        }
      } else {
        unawaited(p2pSyncService.stop());
      }
    }
  });

  // Defer session validation, NotificationService, SDK init & remote sync strictly
  // until after the first frame renders so cold start never blocks or goes black.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (enableExternalSdks || firebaseInitOverride != null) {
      unawaited(() async {
        try {
          if (firebaseInitOverride != null) {
            await firebaseInitOverride().timeout(startupTimeout);
          } else {
            await Firebase.initializeApp().timeout(startupTimeout);
            await fcmService.init().timeout(startupTimeout);
          }
        } catch (e) {
          debugPrint('[Firebase/FCM] Deferred init notice: $e');
        }
      }());
    }

    if (enableExternalSdks && SupabaseConfig.isConfigured) {
      unawaited(() async {
        try {
          await Supabase.initialize(
            url: SupabaseConfig.url,
            anonKey: SupabaseConfig.anonKey, // ignore: deprecated_member_use
          ).timeout(startupTimeout);
        } catch (e) {
          debugPrint('[Supabase] Deferred init notice: $e');
        }
      }());
    }

    unawaited(() async {
      try {
        await (notificationInitOverride != null
                ? notificationInitOverride()
                : notificationService.init())
            .timeout(startupTimeout);
      } catch (e) {
        debugPrint('[NotificationService] Deferred init notice: $e');
      }
    }());

    if (enableExternalSdks) {
      realtimeClient.connect();
      unawaited(() async {
        try {
          await BackgroundSyncWorker.initialize().timeout(startupTimeout);
          await BackgroundSyncWorker.registerPeriodicSync().timeout(startupTimeout);
        } catch (e) {
          debugPrint('[WorkManager] Registration notice: $e');
        }
      }());
    }

    // Background session restoration & cloud sync — bounded and fully exception-safe
    unawaited(() async {
      try {
        final hadLocalUserBeforeSync = authViewModel.isAuthenticated;
        await authViewModel.initSession().timeout(startupTimeout);
        if (!hadLocalUserBeforeSync && authViewModel.isAuthenticated) {
          AppRouter.goSafely('/home', routerOverride: isolatedRouter);
        }
      } catch (e) {
        debugPrint('[Bootstrap] Background session validation notice: $e');
      }
    }());

    if (remoteSyncOverride != null) {
      unawaited(() async {
        try {
          await remoteSyncOverride().timeout(startupTimeout);
        } catch (e) {
          debugPrint('[Bootstrap] Remote sync override notice: $e');
        }
      }());
    } else if (enableExternalSdks) {
      syncService.startPeriodicSync(apiClient);
      if (featureFlags.enableOfflineMutations) {
        unawaited(syncService.flushOutbox(
          apiClient: apiClient,
          force: false,
          retryQuarantined: true,
        ).timeout(startupTimeout).catchError((Object e) {
          debugPrint('[Bootstrap] Post-frame outbox flush notice: $e');
        }));
      }
      if (featureFlags.enableBleMeshSync) {
        unawaited(p2pSyncService.start().catchError((Object e) {
          debugPrint('[Bootstrap] BLE mesh start notice: $e');
        }));
      }
      unawaited(appVersionService.checkVersion().timeout(startupTimeout).catchError((Object e) {
        debugPrint('[Bootstrap] Version check notice: $e');
        return null;
      }));
      unawaited(featureFlags.refreshFromRemote(
        apiClient: apiClient,
        fetchVersionEndpoint: false,
      ).timeout(startupTimeout).catchError((Object e) {
        debugPrint('[Bootstrap] Feature flag refresh notice: $e');
      }));
      unawaited(() async {
        try {
          await widgetService.checkInitialDeepLink().timeout(startupTimeout);
        } catch (e) {
          debugPrint('[Bootstrap] Deep link check notice: $e');
        }
      }());
    }

    unawaited(() async {
      try {
        final currentUser = authService.getCurrentUser();
        if (currentUser != null) {
          if (!currentUser.hasKithId) {
            unawaited(authService.ensureCanonicalKithId().catchError((_) => null));
          }
          final cachedTrips = tripRepo.getCachedTrips();
          await widgetService.syncSnapshot(
            currentUser: currentUser,
            trips: cachedTrips,
          ).timeout(startupTimeout);
        } else {
          await widgetService.syncSnapshot(currentUser: null).timeout(startupTimeout);
        }
      } catch (e) {
        debugPrint('[Bootstrap] Widget snapshot notice: $e');
      }
    }());
  });

  // Initialize Administration Services
  final adminService = AdminService();
  final adminUserService = AdminUserService();
  final feedbackService = FeedbackService();
  final featureRequestService = FeatureRequestService();
  final announcementService = AnnouncementService();
  final adminAuditService = AdminAuditService();
  final analyticsService = AnalyticsService();

  return MultiProvider(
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
        ChangeNotifierProvider<AuthViewModel>.value(value: authViewModel),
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
      child: KithApp(routerConfig: isolatedRouter),
    );
}

class KithApp extends StatefulWidget {
  final GoRouter? routerConfig;

  const KithApp({super.key, this.routerConfig});

  @override
  State<KithApp> createState() => _KithAppState();
}

class _KithAppState extends State<KithApp> with WidgetsBindingObserver {
  DateTime? _lastResumeRefreshAt;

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
    if (!mounted) return;
    if (state == AppLifecycleState.paused) {
      try {
        context.read<SecurityLockService>().lock();
      } catch (_) {}
      try {
        final flags = context.read<FeatureFlags>();
        final syncService = context.read<SyncService>();
        final apiClient = context.read<ApiClient>();
        if (flags.enableOfflineMutations || syncService.pendingCount > 0) {
          unawaited(syncService.flushOutbox(
            apiClient: apiClient,
            force: false,
            retryQuarantined: false,
          ).catchError((_) {}));
        }
      } catch (_) {}
    } else if (state == AppLifecycleState.resumed) {
      // Immediately clear false offline banners on resume if 5G/Wi-Fi is active
      try {
        final connectivity = context.read<ConnectivityService>();
        unawaited(
          connectivity
              .refreshConnectivity(forceProbe: true)
              .catchError((_) => connectivity.isOnline),
        );
      } catch (_) {}

      final now = DateTime.now();
      if (_lastResumeRefreshAt != null &&
          now.difference(_lastResumeRefreshAt!) < const Duration(seconds: 2)) {
        return;
      }
      _lastResumeRefreshAt = now;

      try {
        final versionVm = context.read<VersionViewModel>();
        unawaited(
          versionVm
              .checkForUpdates()
              .timeout(kStartupStepTimeout)
              .catchError((_) {}),
        );
      } catch (_) {}
      try {
        final flags = context.read<FeatureFlags>();
        final apiClient = context.read<ApiClient>();
        unawaited(
          flags
              .refreshFromRemote(
                apiClient: apiClient,
                fetchVersionEndpoint: false,
              )
              .timeout(kStartupStepTimeout)
              .catchError((_) {}),
        );
      } catch (_) {}
      try {
        final authVm = context.read<AuthViewModel>();
        unawaited(
          authVm
              .validateActiveSession()
              .timeout(kStartupStepTimeout)
              .catchError((_) {}),
        );
      } catch (_) {}
      try {
        final syncService = context.read<SyncService>();
        final apiClient = context.read<ApiClient>();
        final tripRepo = Provider.of<TripRepository?>(context, listen: false);
        final homeVm = Provider.of<HomeViewModel?>(context, listen: false);
        final authVm = Provider.of<AuthViewModel?>(context, listen: false);
        syncService.onDeltaPullRequested ??= (_) async {
          if (tripRepo != null) {
            await tripRepo.getTrips();
          }
          final uid = authVm?.currentUser?.id;
          if (homeVm != null && uid != null && uid.isNotEmpty) {
            await homeVm.refresh(uid);
          }
        };
        unawaited(
          syncService
              .onAppResumed(apiClient: apiClient)
              .timeout(const Duration(seconds: 40))
              .catchError((_) {}),
        );
      } catch (_) {}
      try {
        final fcmService = context.read<FcmService>();
        unawaited(fcmService.registerToken().catchError((_) {}));
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = context.select<ThemeViewModel, ThemeMode>((vm) => vm.themeMode);
    final locale = context.select<LocaleViewModel, Locale>((vm) => vm.locale);
    final isLocked = context.select<SecurityLockService, bool>((s) => s.isLocked);
    final activeRouter = widget.routerConfig ?? AppRouter.router;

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
      routerConfig: activeRouter,
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final fallbackSurface = Scaffold(
          backgroundColor: isDark ? const Color(0xFF080C0E) : const Color(0xFFF8FAFC),
          body: const Center(
            child: CircularProgressIndicator(color: AppColors.emeraldPrimary),
          ),
        );
        return Stack(
          children: [
            child ?? fallbackSurface,
            if (isLocked) const AppLockScreen(),
          ],
        );
      },
    );
  }
}
