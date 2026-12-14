import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/config/app_config.dart';
import '../../core/design_system/kith_motion.dart';
import '../../core/widgets/morphing_accordion_sheet.dart';
import '../../data/services/local_storage_service.dart';
import '../../domain/enums/expense_category.dart';
import '../../domain/models/trip.dart';
import '../viewmodels/auth_viewmodel.dart';
import '../viewmodels/home_viewmodel.dart';
import '../views/add_expense/add_expense_view.dart';
import '../views/cloud/cloud_settings_view.dart';
import '../views/guide/setup_guide_view.dart';
import '../views/help/help_faq_view.dart';
import '../views/home/home_view.dart';
import '../views/language/language_select_view.dart';
import '../views/legal/privacy_policy_view.dart';
import '../views/onboarding/onboarding_view.dart';
import '../views/onboarding/onboarding_welcome_view.dart';
import '../views/onboarding/walkthrough_view.dart';
import '../views/profile/account_deleted_farewell_view.dart';
import '../views/splash/splash_view.dart';
import '../views/trip/create_trip_view.dart';
import '../views/trip/deleted_trips_view.dart';
import '../views/trip/join_trip_view.dart';
import '../views/trip/qr_scanner_view.dart';
import '../views/trip/trip_detail_view.dart';
import '../views/trip/trip_members_view.dart';
import '../views/trip/manage_members_view.dart';
import '../views/trip/trip_memories_view.dart';
import '../views/widgets/widget_gallery_view.dart';
import '../views/settings/master_settings_view.dart';
import '../views/profile/nirniq_profile_view.dart';
import '../views/notifications/notifications_view.dart';
import '../views/payment/payment_methods_view.dart';
import '../views/trip/trip_preview_view.dart';
import '../views/version/update_required_view.dart';
import '../views/admin/admin_shell_view.dart';
import '../viewmodels/admin/admin_dashboard_viewmodel.dart';

class KithPredictiveSlidePage<T> extends Page<T> {
  final Widget child;
  final bool isModal;

  const KithPredictiveSlidePage({
    required this.child,
    this.isModal = false,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  /// Creates an imperative [PageRoute] with the same horizontal slide and
  /// left-edge predictive swipe-back transition used by declarative GoRouter routes.
  static Route<T> route<T>({
    required WidgetBuilder builder,
    bool isModal = false,
  }) {
    return _KithPredictiveSlidePageRoute<T>(
      page: KithPredictiveSlidePage<T>(
        child: Builder(builder: builder),
        isModal: isModal,
      ),
    );
  }

  @override
  Route<T> createRoute(BuildContext context) =>
      _KithPredictiveSlidePageRoute<T>(page: this);
}

class _KithPredictiveSlidePageRoute<T> extends PageRoute<T> {
  bool _isDraggingBack = false;

  _KithPredictiveSlidePageRoute({required KithPredictiveSlidePage<T> page})
      : super(settings: page);

  KithPredictiveSlidePage<T> get _kithPage =>
      settings as KithPredictiveSlidePage<T>;

  @override
  Duration get transitionDuration => KithMotionDurations.routeTransition;

  @override
  Duration get reverseTransitionDuration => KithMotionDurations.routeTransition;

  @override
  bool get maintainState => true;

  @override
  bool get opaque => !_kithPage.isModal;

  @override
  Color? get barrierColor => _kithPage.isModal ? const Color(0x3D000000) : null;

  @override
  String? get barrierLabel => null;

  @override
  bool get fullscreenDialog => _kithPage.isModal;

  bool get _popGestureEnabled {
    if (_kithPage.isModal || isFirst) return false;
    final nav = navigator;
    if (nav == null || !nav.canPop()) return false;
    if (nav.userGestureInProgress && !_isDraggingBack) return false;
    return true;
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: _kithPage.child,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeOf(context)?.disableAnimations == true) {
      return child;
    }

    const flagshipCurve = kithEaseOut;
    final primary = _isDraggingBack
        ? animation
        : animation.drive(CurveTween(curve: flagshipCurve));
    final secondary = secondaryAnimation.drive(CurveTween(curve: flagshipCurve));

    // Underlying screen shifts left (-0.20) with subtle 12% black scrim
    final Widget coveredChild = AnimatedBuilder(
      animation: secondary,
      builder: (_, inner) {
        final progress = secondary.value;
        return Stack(
          fit: StackFit.passthrough,
          children: [
            FractionalTranslation(
              translation: Offset(-0.20 * progress, 0.0),
              child: inner,
            ),
            if (progress > 0.0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.12 * progress),
                  ),
                ),
              ),
          ],
        );
      },
      child: RepaintBoundary(child: child),
    );

    if (_kithPage.isModal) {
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.0, 0.12),
          end: Offset.zero,
        ).animate(primary),
        child: FadeTransition(
          opacity: animation.drive(
            CurveTween(curve: const Interval(0.0, 0.72, curve: Curves.easeOut)),
          ),
          child: coveredChild,
        ),
      );
    }

    // Incoming screen slides from Offset(1.0, 0.0) -> Offset.zero with left drop shadow
    final Widget incoming = SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1.0, 0.0),
        end: Offset.zero,
      ).animate(primary),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Color(0x1E000000),
              blurRadius: 24,
              offset: Offset(-8, 0),
            ),
          ],
        ),
        child: coveredChild,
      ),
    );

    if (!_popGestureEnabled) {
      return incoming;
    }

    return Stack(
      fit: StackFit.passthrough,
      children: [
        incoming,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 28,
          child: _PredictiveBackEdgeDetector(
            onDragStart: () {
              _isDraggingBack = true;
              navigator?.didStartUserGesture();
            },
            onDragUpdate: (delta, width) {
              if (width <= 0 || controller == null) return;
              controller!.value =
                  (controller!.value - (delta / width)).clamp(0.0, 1.0);
            },
            onDragEnd: (velocity, width) {
              final ctrl = controller;
              final normalizedVel = width > 0 ? velocity / width : 0.0;
              if (ctrl != null &&
                  (normalizedVel > 1.0 ||
                      (normalizedVel.abs() < 1.0 && ctrl.value < 0.5))) {
                navigator?.pop();
              } else {
                ctrl?.animateTo(
                  1.0,
                  duration: const Duration(milliseconds: 300),
                  curve: flagshipCurve,
                );
              }
              _isDraggingBack = false;
              navigator?.didStopUserGesture();
            },
            onDragCancel: () {
              controller?.animateTo(
                1.0,
                duration: const Duration(milliseconds: 300),
                curve: flagshipCurve,
              );
              _isDraggingBack = false;
              navigator?.didStopUserGesture();
            },
          ),
        ),
      ],
    );
  }
}

class _PredictiveBackEdgeDetector extends StatelessWidget {
  final VoidCallback onDragStart;
  final void Function(double delta, double width) onDragUpdate;
  final void Function(double velocity, double width) onDragEnd;
  final VoidCallback onDragCancel;

  const _PredictiveBackEdgeDetector({
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        HorizontalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
          () => HorizontalDragGestureRecognizer(debugOwner: this),
          (instance) {
            instance.onStart = (_) => onDragStart();
            instance.onUpdate = (details) =>
                onDragUpdate(details.primaryDelta ?? 0.0, screenWidth);
            instance.onEnd = (details) =>
                onDragEnd(details.primaryVelocity ?? 0.0, screenWidth);
            instance.onCancel = onDragCancel;
          },
        ),
      },
      child: const SizedBox.expand(),
    );
  }
}

class AppRouter {
  AppRouter._();

  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  static String _initialLocation = '/splash';
  static GoRouter? _router;
  static String? _lastDispatchedGoLocation;
  static DateTime? _lastDispatchedGoAt;
  static bool _isNavigating = false;

  /// Resolves the canonical initial route purely from cached local storage so
  /// cold boot never waits on remote endpoints or blocks on splash.
  static String computeLocalFirstRoute(LocalStorageService? storage) {
    if (storage == null) return '/onboarding';
    final savedUser = storage.getSavedUser();
    if (savedUser != null && savedUser.isNotEmpty) {
      return '/home';
    }
    return storage.hasCompletedOnboarding() ? '/onboarding' : '/walkthrough';
  }

  /// Configures [AppRouter.router] initial route synchronously from local storage.
  static String configureInitialRouteFromStorage(LocalStorageService? storage) {
    final target = computeLocalFirstRoute(storage);
    configureInitialLocation(target);
    return target;
  }

  /// Sets the initial route for the singleton [router] instance and resets
  /// transition deduplication state.
  static void configureInitialLocation(String location) {
    _initialLocation = location.isEmpty ? '/home' : location;
    _router = null;
    _lastDispatchedGoLocation = null;
    _lastDispatchedGoAt = null;
    _isNavigating = false;
  }

  /// Navigates via [GoRouter.go] while deduplicating rapid repeated redirects
  /// (e.g., concurrent auth-expired listeners and widget rebuilds) so the root
  /// navigator stack can never be popped down to zero routes.
  static void goSafely(
    String targetLocation, {
    GoRouter? routerOverride,
    Object? extra,
    Duration dedupeWindow = const Duration(milliseconds: 350),
  }) {
    final cleanTarget = targetLocation.trim().isEmpty ? '/home' : targetLocation.trim();
    if (_isNavigating) return;

    final activeRouter = routerOverride ?? router;
    String currentUri = '';
    try {
      currentUri = activeRouter.routerDelegate.currentConfiguration.uri.toString();
    } catch (_) {}

    if (currentUri == cleanTarget && extra == null) {
      return;
    }

    final now = DateTime.now();
    if (extra == null &&
        _lastDispatchedGoLocation == cleanTarget &&
        _lastDispatchedGoAt != null &&
        now.difference(_lastDispatchedGoAt!) < dedupeWindow) {
      return;
    }

    _isNavigating = true;
    _lastDispatchedGoLocation = cleanTarget;
    _lastDispatchedGoAt = now;
    try {
      activeRouter.go(cleanTarget, extra: extra);
    } catch (e) {
      debugPrint('[AppRouter] goSafely($cleanTarget) notice: $e');
    } finally {
      _isNavigating = false;
    }
  }

  static Page<dynamic> _smoothPage({
    required GoRouterState state,
    required Widget child,
    bool isModal = false,
  }) {
    return KithPredictiveSlidePage<void>(
      key: state.pageKey,
      child: child,
      isModal: isModal,
    );
  }

  static GoRouter get router => _router ??= createRouter(initialLocation: _initialLocation);

  static GoRouter createRouter({
    String initialLocation = '/splash',
    GlobalKey<NavigatorState>? customNavigatorKey,
  }) => GoRouter(
    navigatorKey: customNavigatorKey ?? navigatorKey,
    initialLocation: initialLocation,
    errorBuilder: (context, state) {
      debugPrint(
        '[AppRouter] Route error for ${redactDeepLink(state.uri.toString())}: ${state.error}',
      );
      return const HomeView();
    },
    redirect: (context, state) {
      final uri = state.uri;
      final uriString = uri.toString();

      // Handle 'kith://' custom scheme deep links sent directly to GoRouter by platform
      if (uri.scheme == 'kith' || uriString.startsWith('kith://')) {
        return parseDeepLinkToRoute(uriString) ?? '/home';
      }

      // Lock AppFlavor.main strictly to Trip & Expense routes — never allow /ipo paths
      if (!AppConfig.enableIpoModule) {
        final lowerPath = uri.path.toLowerCase();
        if (lowerPath == '/ipo' ||
            lowerPath.startsWith('/ipo/') ||
            lowerPath == '/ipos' ||
            lowerPath.startsWith('/ipos/')) {
          return '/home';
        }
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const SplashView(),
        ),
      ),
      GoRoute(
        path: '/splash',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const SplashView(),
        ),
      ),
      GoRoute(
        path: '/update-required',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const UpdateRequiredView(),
        ),
      ),
      GoRoute(
        path: '/language-select',
        pageBuilder: (context, state) {
          final isSettings = state.uri.queryParameters['isSettings'] == 'true';
          return _smoothPage(
            state: state,
            child: LanguageSelectView(isFromSettings: isSettings),
          );
        },
      ),
      GoRoute(
        path: '/walkthrough',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const WalkthroughView(),
        ),
      ),
      GoRoute(
        path: '/onboarding',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const OnboardingView(),
        ),
      ),
      GoRoute(
        path: '/onboarding-welcome',
        pageBuilder: (context, state) {
          final extra = state.extra;
          String userName = 'Traveler';
          String kithId = '';
          if (extra is Map) {
            userName = extra['userName']?.toString() ?? 'Traveler';
            kithId = extra['kithId']?.toString() ?? '';
          }
          if (kithId.isEmpty) {
            final authVm = Provider.of<AuthViewModel?>(context, listen: false);
            userName = authVm?.currentUser?.displayName ?? userName;
            kithId = authVm?.currentUser?.kithId ?? '';
          }
          return _smoothPage(
            state: state,
            child: OnboardingWelcomeView(
              userName: userName,
              kithId: kithId,
            ),
          );
        },
      ),
      GoRoute(
        path: '/account-deleted',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const AccountDeletedFarewellView(),
        ),
      ),
      GoRoute(
        path: '/home',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const HomeView(),
        ),
      ),
      GoRoute(
        path: '/notifications',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const NotificationsView(),
        ),
      ),
      GoRoute(
        path: '/search-accordion',
        pageBuilder: (context, state) {
          final mode = MorphingFlowMode.fromString(
            state.uri.queryParameters['mode'],
          );
          final heroTag = state.uri.queryParameters['heroTag'] ?? 'kith_search_pill_hero';
          final homeVm = Provider.of<HomeViewModel?>(context, listen: false);
          final trips = homeVm?.trips ?? const <Trip>[];
          return _smoothPage(
            state: state,
            child: MorphingAccordionSheet(
              initialMode: mode,
              heroTag: heroTag,
              trips: trips,
              tripBalances: homeVm?.tripBalances ?? const {},
              onSubmitted: (result) async {
                final targetTrip = result.selectedTrip ??
                    (trips.isNotEmpty ? trips.first : null);
                if (result.mode == MorphingFlowMode.expenses) {
                  if (targetTrip != null) {
                    final query = <String, String>{};
                    if (result.query.isNotEmpty) query['title'] = result.query;
                    if (result.category != null) {
                      query['category'] = result.category!.name;
                    }
                    if (result.startDate != null) {
                      query['date'] = result.startDate!.toIso8601String();
                    }
                    final qStr = query.isNotEmpty
                        ? '?${Uri(queryParameters: query).query}'
                        : '';
                    context.pushReplacement('/trip/${targetTrip.id}/add-expense$qStr');
                  } else {
                    context.pushReplacement('/create-trip');
                  }
                  return;
                }
                if (targetTrip != null) {
                  context.pushReplacement('/trip/${targetTrip.id}');
                  return;
                }
                context.pushReplacement('/create-trip');
              },
            ),
            isModal: true,
          );
        },
      ),
      GoRoute(
        path: '/qr-scanner',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const QrScannerView(),
          isModal: true,
        ),
      ),
      GoRoute(
        path: '/profile/edit',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const NirniqProfileView(),
        ),
      ),
      GoRoute(
        path: '/deleted-trips',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const DeletedTripsView(),
        ),
      ),
      GoRoute(
        path: '/payment-methods',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const PaymentMethodsView(),
        ),
      ),
      GoRoute(
        path: '/trip-preview',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: TripPreviewView(code: state.uri.queryParameters['code']),
        ),
      ),
      GoRoute(
        path: '/settings',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const MasterSettingsView(),
        ),
      ),
      GoRoute(
        path: '/widgets',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const WidgetGalleryView(),
        ),
      ),
      GoRoute(
        path: '/guide',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const SetupGuideView(),
        ),
      ),
      GoRoute(
        path: '/help',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const HelpFaqView(),
        ),
      ),
      GoRoute(
        path: '/privacy-policy',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const PrivacyPolicyView(),
        ),
      ),
      GoRoute(
        path: '/cloud-settings',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const CloudSettingsView(),
        ),
      ),
      GoRoute(
        path: '/admin',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const AdminShellView(initialSection: AdminSection.overview),
        ),
      ),
      GoRoute(
        path: '/admin/:section',
        pageBuilder: (context, state) {
          final sectionParam = state.pathParameters['section'];
          final section = AdminSection.fromRoute(sectionParam);
          return _smoothPage(
            state: state,
            child: AdminShellView(initialSection: section),
          );
        },
      ),
      GoRoute(
        path: '/create-trip',
        pageBuilder: (context, state) => _smoothPage(
          state: state,
          child: const CreateTripView(),
          isModal: true,
        ),
      ),
      GoRoute(
        path: '/join-trip',
        pageBuilder: (context, state) {
          final code = state.uri.queryParameters['code'];
          final memberId = state.uri.queryParameters['memberId'] ?? state.uri.queryParameters['claimMemberId'];
          final token = state.uri.queryParameters['token'] ?? state.uri.queryParameters['claimToken'];
          return _smoothPage(
            state: state,
            child: JoinTripView(
              initialCode: code,
              claimMemberId: memberId,
              claimToken: token,
            ),
            isModal: true,
          );
        },
      ),
      GoRoute(
        path: '/join',
        pageBuilder: (context, state) {
          final code = state.uri.queryParameters['code'];
          final memberId = state.uri.queryParameters['memberId'] ?? state.uri.queryParameters['claimMemberId'];
          final token = state.uri.queryParameters['token'] ?? state.uri.queryParameters['claimToken'];
          return _smoothPage(
            state: state,
            child: JoinTripView(
              initialCode: code,
              claimMemberId: memberId,
              claimToken: token,
            ),
            isModal: true,
          );
        },
      ),
      GoRoute(
        path: '/trip/:tripId',
        pageBuilder: (context, state) {
          final rawTripId = state.pathParameters['tripId']!;
          final tripId = _resolveTripId(context, rawTripId);
          if (tripId == null) {
            return _smoothPage(state: state, child: const HomeView());
          }
          final settlementId = state.uri.queryParameters['settlementId'];
          final expenseId = state.uri.queryParameters['expenseId'];
          final focusPayments = state.uri.queryParameters['tab'] == 'payments';
          return _smoothPage(
            state: state,
            child: TripDetailView(
              tripId: tripId,
              settlementId: settlementId,
              expenseId: expenseId,
              initialFocusPayments: focusPayments,
            ),
          );
        },
        routes: [
          GoRoute(
            path: 'add-expense',
            pageBuilder: (context, state) {
              final rawTripId = state.pathParameters['tripId']!;
              final tripId = _resolveTripId(context, rawTripId);
              if (tripId == null) {
                return _smoothPage(state: state, child: const HomeView());
              }
              final tabStr = state.uri.queryParameters['tab'];
              final initialTab = tabStr != null ? (int.tryParse(tabStr) ?? 2) : 2;
              final personName = state.uri.queryParameters['person'] ?? state.uri.queryParameters['personName'];
              final memberId = state.uri.queryParameters['memberId'];
              final title = state.uri.queryParameters['title'];
              final amountStr = state.uri.queryParameters['amount'];
              final amountInPaise = amountStr != null ? int.tryParse(amountStr) : null;
              final catStr = state.uri.queryParameters['category'];
              final initialCategory = catStr != null
                  ? ExpenseCategory.values.where((c) => c.name == catStr).firstOrNull
                  : null;
              final dateStr = state.uri.queryParameters['date'];
              final initialDate = dateStr != null ? DateTime.tryParse(dateStr) : null;
              return _smoothPage(
                state: state,
                child: AddExpenseView(
                  tripId: tripId,
                  initialTab: initialTab,
                  initialPersonName: personName,
                  initialMemberId: memberId,
                  initialTitle: title,
                  initialAmountInPaise: amountInPaise,
                  initialCategory: initialCategory,
                  initialDate: initialDate,
                ),
                isModal: true,
              );
            },
          ),
          GoRoute(
            path: 'members',
            pageBuilder: (context, state) {
              final rawTripId = state.pathParameters['tripId']!;
              final tripId = _resolveTripId(context, rawTripId);
              if (tripId == null) {
                return _smoothPage(state: state, child: const HomeView());
              }
              return _smoothPage(
                state: state,
                child: TripMembersView(tripId: tripId),
              );
            },
            routes: [
              GoRoute(
                path: 'manage',
                pageBuilder: (context, state) {
                  final rawTripId = state.pathParameters['tripId']!;
                  final tripId = _resolveTripId(context, rawTripId);
                  if (tripId == null) {
                    return _smoothPage(state: state, child: const HomeView());
                  }
                  return _smoothPage(
                    state: state,
                    child: ManageMembersView(tripId: tripId),
                  );
                },
              ),
            ],
          ),
          GoRoute(
            path: 'memories',
            pageBuilder: (context, state) {
              final rawTripId = state.pathParameters['tripId']!;
              final tripId = _resolveTripId(context, rawTripId);
              if (tripId == null) {
                return _smoothPage(state: state, child: const HomeView());
              }
              return _smoothPage(
                state: state,
                child: TripMemoriesView(tripId: tripId),
              );
            },
          ),
        ],
      ),
    ],
  );

  static const Set<String> _sensitiveQueryParams = {
    'token',
    'claimtoken',
    'secret',
    'p2p_secret',
    'p2psecret',
    'key',
    's',
    'password',
    'auth',
    'authorization',
    'bearer',
  };

  /// Redacts sensitive query parameters (such as tokens, claim credentials, and secrets)
  /// from deep links and routes for safe logging and diagnostic telemetry.
  static String redactDeepLink(String? uriString) {
    if (uriString == null || uriString.trim().isEmpty) return '';
    final trimmed = uriString.trim();

    try {
      final uri = Uri.parse(trimmed);
      if (!uri.hasQuery) return trimmed;

      final sanitizedParams = <String, String>{};
      for (final entry in uri.queryParameters.entries) {
        final keyLower = entry.key.toLowerCase();
        if (_sensitiveQueryParams.contains(keyLower)) {
          sanitizedParams[entry.key] = '[REDACTED]';
        } else {
          sanitizedParams[entry.key] = entry.value;
        }
      }

      final queryStr = sanitizedParams.entries.map((e) {
        final val = e.value == '[REDACTED]' ? '[REDACTED]' : Uri.encodeQueryComponent(e.value);
        return '${Uri.encodeQueryComponent(e.key)}=$val';
      }).join('&');

      final baseUri = trimmed.split('?').first;
      return '$baseUri?$queryStr';
    } catch (_) {
      final regex = RegExp(r'([?&])([a-zA-Z0-9_\-]+)=([^&]*)');
      return trimmed.replaceAllMapped(regex, (match) {
        final prefix = match.group(1)!;
        final key = match.group(2)!;
        final val = match.group(3)!;
        if (_sensitiveQueryParams.contains(key.toLowerCase())) {
          return '$prefix$key=[REDACTED]';
        }
        return '$prefix$key=$val';
      });
    }
  }

  static final RegExp _safeRouteIdPattern = RegExp(r'^[A-Za-z0-9_\-:.]{1,128}$');

  static bool _isSafeRouteId(String? value) {
    if (value == null || value.isEmpty) return false;
    if (value == '.' || value == '..' || value.contains('..')) return false;
    return _safeRouteIdPattern.hasMatch(value);
  }

  static String? _resolveTripId(BuildContext context, String rawTripId) {
    if (rawTripId != 'active') return rawTripId;
    try {
      final homeVm = context.read<HomeViewModel>();
      if (homeVm.trips.isNotEmpty) {
        return homeVm.trips.first.id;
      }
    } catch (_) {}
    try {
      final storage = context.read<LocalStorageService>();
      final saved = storage.getSavedTrips();
      if (saved.isNotEmpty) {
        final id = saved.first['id']?.toString();
        if (id != null && id.isNotEmpty) return id;
      }
    } catch (_) {}
    return null;
  }

  /// Parses any incoming deep link URI (kith://, https://, or relative /path)
  /// into a canonical in-app GoRouter route, preserving subroutes and query parameters.
  static String? parseDeepLinkToRoute(String deepLinkUri) {
    try {
      final cleanUri = deepLinkUri.trim();
      if (cleanUri.isEmpty) return null;

      // Direct relative routes (e.g. /trip/trip_123?expenseId=exp_456)
      if (cleanUri.startsWith('/') && !cleanUri.startsWith('//')) {
        if (cleanUri.startsWith('/person-ledger') ||
            cleanUri.startsWith('/personal/debts') ||
            cleanUri.startsWith('/balances') ||
            (!AppConfig.enableIpoModule &&
                (cleanUri == '/ipo' ||
                    cleanUri.startsWith('/ipo/') ||
                    cleanUri == '/ipos' ||
                    cleanUri.startsWith('/ipos/')))) {
          return '/home';
        }
        return cleanUri;
      }

      final uri = Uri.parse(cleanUri);
      final scheme = uri.scheme.toLowerCase();
      if (scheme.isNotEmpty && scheme != 'kith' && scheme != 'https' && scheme != 'http') {
        return null;
      }

      final host = uri.host.toLowerCase();
      final query = uri.hasQuery ? '?${uri.query}' : '';

      // Normalize segments regardless of whether authority is kith.app or direct scheme
      // e.g.:
      // kith://kith.app/trip/t1?expenseId=e1 -> segments: ['trip', 't1']
      // kith://trip/t1?expenseId=e1          -> segments: ['trip', 't1']
      // https://kith.app/join?code=XYZ      -> segments: ['join']
      final List<String> segments;
      if (host == 'kith.app') {
        segments = uri.pathSegments;
      } else if (host.isNotEmpty) {
        segments = [host, ...uri.pathSegments];
      } else {
        segments = uri.pathSegments;
      }

      if (segments.isEmpty) return '/home';

      final firstSegment = segments.first.toLowerCase();

      // 1. Trip Routes (e.g. /trip/123, /trip/123/members, /trip/123/add-expense)
      if (firstSegment == 'trip') {
        if (segments.length >= 2) {
          final tripId = segments[1].trim();
          if (!_isSafeRouteId(tripId)) {
            return '/home';
          }
          if (segments.length >= 3) {
            final subroute = segments[2].toLowerCase();
            if (subroute == 'members') {
              return '/trip/$tripId/members$query';
            } else if (subroute == 'add-expense') {
              return '/trip/$tripId/add-expense$query';
            } else if (subroute == 'memories') {
              return '/trip/$tripId/memories$query';
            } else if (subroute == 'payments') {
              final mergedParams = Map<String, String>.from(uri.queryParameters)
                ..['tab'] = 'payments';
              final qs = Uri(queryParameters: mergedParams).query;
              return '/trip/$tripId?$qs';
            }
          }
          return '/trip/$tripId$query';
        }
        return '/home';
      }

      if (firstSegment == 'sync' &&
          segments.length >= 2 &&
          segments[1].toLowerCase() == 'qr') {
        return '/qr-scanner';
      }

      // 2. Join Trip / Invitation Links (e.g. kith://join?code=..., https://kith.app/join?...)
      if (firstSegment == 'join' || firstSegment == 'join-trip') {
        final code = uri.queryParameters['code'];
        final memberId = uri.queryParameters['memberId'] ?? uri.queryParameters['claimMemberId'];
        final token = uri.queryParameters['token'] ?? uri.queryParameters['claimToken'];
        final params = <String, String>{};
        if (code != null && code.isNotEmpty) params['code'] = code;
        if (memberId != null && memberId.isNotEmpty) params['memberId'] = memberId;
        if (token != null && token.isNotEmpty) params['token'] = token;
        final joinQuery = params.isNotEmpty ? '?${Uri(queryParameters: params).query}' : '';
        return '/join-trip$joinQuery';
      }

      // 3. Quick Expense Creation
      if (firstSegment == 'expense') {
        final tripId = uri.queryParameters['tripId']?.trim();
        if (_isSafeRouteId(tripId)) {
          return '/trip/$tripId/add-expense$query';
        }
        return '/home';
      }

      // 4. Other Standard Screens
      if (firstSegment == 'create-trip') return '/create-trip';
      if (firstSegment == 'widgets') return '/widgets';
      if (firstSegment == 'guide') return '/guide';
      if (firstSegment == 'help') return '/help';
      if (firstSegment == 'cloud-settings') return '/cloud-settings';
      if (firstSegment == 'auth' || firstSegment == 'onboarding') return '/onboarding';
      if (firstSegment == 'notifications') return '/notifications';
      if (firstSegment == 'settings') return '/settings';
      if (firstSegment == 'payment-methods') return '/payment-methods';
      if (firstSegment == 'profile') return '/profile/edit';
      if (firstSegment == 'privacy-policy') return '/privacy-policy';
      if (firstSegment == 'language-select') return '/language-select$query';
      if (firstSegment == 'qr-scanner') return '/qr-scanner';
      if (firstSegment == 'trip-preview') return '/trip-preview$query';
      if (firstSegment == 'home') return '/home';
      if (firstSegment == 'ipo' || firstSegment == 'ipos') return '/home';

      return '/home';
    } catch (e) {
      debugPrint('[AppRouter] Error parsing deep link ${redactDeepLink(deepLinkUri)}: $e');
      return null;
    }
  }

  /// Dispatches deep links originating from AppWidgets or external intents directly into Kith.
  static void handleDeepLink(String deepLinkUri) {
    try {
      final targetRoute = parseDeepLinkToRoute(deepLinkUri);
      if (targetRoute != null && targetRoute.isNotEmpty) {
        debugPrint('[AppRouter] handleDeepLink: routing to ${redactDeepLink(targetRoute)}');
        final hasActiveMatches = router.routerDelegate.currentConfiguration.matches.isNotEmpty;
        if (hasActiveMatches) {
          router.push(targetRoute);
        } else {
          goSafely(targetRoute);
        }
      }
    } catch (e) {
      debugPrint('[AppRouter] Error handling deep link: $e');
      goSafely('/home');
    }
  }
}
