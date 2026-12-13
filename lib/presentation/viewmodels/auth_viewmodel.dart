import 'dart:async';
import 'package:flutter/material.dart';
import '../router/app_router.dart';
import '../../core/network/api_exceptions.dart';
import '../../data/repositories/user_repository.dart';
import '../../domain/enums/app_experience_mode.dart';
import '../../domain/enums/kith_app_mode.dart';
import '../../domain/models/guest_user.dart';

enum AuthState {
  uninitialized,
  authenticated,
  signedOut,
  authenticating,
  syncing,
}

class AuthViewModel extends ChangeNotifier {
  final UserRepository userRepo;
  GuestUser? _currentUser;
  AppExperienceMode _appExperienceMode = AppExperienceMode.tripsOnly;
  KithAppMode _primaryAppMode = KithAppMode.trip;
  AuthState _authState = AuthState.uninitialized;
  bool _isLoading = false;
  bool _accountDeletedFarewellActive = false;
  String? _errorMessage;

  StreamSubscription? _accountDeletedSub;
  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed && hasListeners) {
      super.notifyListeners();
    }
  }

  AuthViewModel({required this.userRepo}) {
    // Fast synchronous local restoration to prevent cold-boot race conditions
    _currentUser = userRepo.getCurrentUser();
    if (_currentUser != null) {
      _authState = AuthState.authenticated;
    }

    _accountDeletedSub = userRepo.accountDeletedEvents.listen((reason) {
      _currentUser = null;
      _authState = AuthState.signedOut;
      _errorMessage = reason;
      notifyListeners();
      try {
        final currentPath =
            AppRouter.router.routerDelegate.currentConfiguration.uri.path;
        if (currentPath != '/account-deleted') {
          AppRouter.goSafely('/onboarding');
        }
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _accountDeletedSub?.cancel();
    super.dispose();
  }

  GuestUser? get currentUser => _currentUser ??= userRepo.getCurrentUser();
  AppExperienceMode get appExperienceMode => _appExperienceMode;
  KithAppMode get primaryAppMode => _primaryAppMode;
  AuthState get authState => _authState;
  bool get isAuthenticated => currentUser != null;
  bool get isInitialized => _authState != AuthState.uninitialized;
  bool get isLoading => _isLoading;
  bool get isAccountDeletedFarewellActive => _accountDeletedFarewellActive;
  String? get errorMessage => _errorMessage;

  void clearAccountDeletedFarewellFlag() {
    _accountDeletedFarewellActive = false;
  }

  Future<void> initSession() async {
    _isLoading = true;

    try {
      // 1. Instant local fast path: SharedPreferences / SQLite already has the user
      final localUser = userRepo.getCurrentUser();
      if (localUser != null) {
        _currentUser = localUser;
        _appExperienceMode = AppExperienceMode.tripsOnly;
        _primaryAppMode = KithAppMode.trip;
        _authState = AuthState.authenticated;
        _isLoading = false;
        notifyListeners();
        // Fire non-blocking canonical Kith ID backfill, cloud session sync, and active status validation.
        if (!localUser.hasKithId) {
          unawaited(_backfillCanonicalKithIdAndSync(localUser).catchError((_) {}));
        } else {
          unawaited(userRepo.syncSession(localUser).catchError((_) {}));
        }
        unawaited(validateActiveSession().catchError((_) {}));
        return;
      }

      _authState = AuthState.uninitialized;
      await Future<void>.value();

      // 2. Slow path: Reinstall / first boot recovery from Keystore / Supabase (bounded 2.5s)
      _currentUser = await userRepo
          .restoreGuestIfNeeded()
          .timeout(const Duration(milliseconds: 2500), onTimeout: () => null);
      _appExperienceMode = AppExperienceMode.tripsOnly;
      _primaryAppMode = KithAppMode.trip;
      _authState = _currentUser != null ? AuthState.authenticated : AuthState.signedOut;
      if (_currentUser != null) {
        unawaited(userRepo.syncSession(_currentUser).catchError((_) {}));
      }
    } catch (e) {
      _errorMessage = e.toString();
      _authState = _currentUser != null ? AuthState.authenticated : AuthState.signedOut;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> setAppExperienceMode(AppExperienceMode mode) async {
    // SplitTrip is locked to dedicated Trip Mode
    _appExperienceMode = AppExperienceMode.tripsOnly;
    await userRepo.saveAppExperienceMode(AppExperienceMode.tripsOnly.key);
    notifyListeners();
  }

  Future<void> setPrimaryAppMode(KithAppMode mode) async {
    // SplitTrip is locked to dedicated Trip Mode
    _primaryAppMode = KithAppMode.trip;
    await userRepo.savePrimaryAppMode(KithAppMode.trip.key);
    notifyListeners();
  }

  Future<GuestUser> createGuestSession(String displayName, [AppExperienceMode? mode]) async {
    _isLoading = true;
    _errorMessage = null;
    _appExperienceMode = AppExperienceMode.tripsOnly;
    await userRepo.saveAppExperienceMode(AppExperienceMode.tripsOnly.key);
    notifyListeners();

    try {
      final user = await userRepo.createGuestUser(displayName: displayName);
      _currentUser = user;
      _authState = AuthState.authenticated;
      userRepo.syncSession(user);
      return user;
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<String?> rotateRecoveryKey() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final newKey = await userRepo.rotateRecoveryKey();
      if (_currentUser != null) {
        _currentUser = _currentUser!.copyWith(recoveryKey: newKey);
      }
      return newKey;
    } catch (e) {
      _errorMessage = 'Could not rotate recovery key: $e';
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<GuestUser?> recoverSession(String recoveryKey) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final user = await userRepo.recoverUser(recoveryKey);
      _currentUser = user;
      if (user != null) {
        _authState = AuthState.authenticated;
        await userRepo.syncSession(user);
      }
      return user;
    } on AccountDeletedException catch (e) {
      _currentUser = null;
      _authState = AuthState.signedOut;
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _currentUser = null;
      _authState = AuthState.signedOut;
      _errorMessage = 'Invalid recovery key';
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _backfillCanonicalKithIdAndSync(GuestUser expectedUser) async {
    try {
      final ensured = await userRepo.ensureCanonicalKithId();
      if (_isDisposed || ensured == null) return;
      if (_currentUser?.id == expectedUser.id && _currentUser?.kithId != ensured.kithId) {
        _currentUser = ensured;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Actively checks session status on app resume or periodic sync.
  Future<void> validateActiveSession() async {
    if (_currentUser == null) return;
    try {
      final isValid = await userRepo.validateActiveAccountStatus();
      if (!isValid) {
        _currentUser = null;
        _authState = AuthState.signedOut;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<GuestUser?> linkAccount({
    required String email,
    String? displayName,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final user = await userRepo.linkAccount(
        email: email,
        provider: 'email',
        displayName: displayName,
      );
      _currentUser = user;
      _authState = AuthState.authenticated;
      return user;
    } catch (e) {
      _errorMessage = 'Could not link account: $e';
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<GuestUser?> signInWithNirniq({
    required String email,
    required String displayName,
    String? photoUrl,
    String? nirniqId,
    String? googleId,
    String? supabaseUserId,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    _authState = AuthState.authenticating;
    notifyListeners();

    try {
      final user = await userRepo.signInWithNirniq(
        email: email,
        displayName: displayName,
        photoUrl: photoUrl,
        nirniqId: nirniqId,
        googleId: googleId,
        supabaseUserId: supabaseUserId,
      );
      _currentUser = user;
      _authState = AuthState.authenticated;
      return user;
    } catch (e) {
      _errorMessage = 'Could not sign in with Nirniq Account: $e';
      _authState = AuthState.signedOut;
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<GuestUser?> signInWithGoogle({
    required String email,
    required String displayName,
    String? photoUrl,
    String? googleId,
    String? supabaseUserId,
  }) {
    return signInWithNirniq(
      email: email,
      displayName: displayName,
      photoUrl: photoUrl,
      googleId: googleId,
      supabaseUserId: supabaseUserId,
    );
  }

  /// Fast one-tap sign in for Google Play Store Review team (review.nirniq@gmail.com)
  Future<GuestUser?> signInAsReviewer({String email = 'review.nirniq@gmail.com'}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final user = await userRepo.signInAsReviewer(email: email);
      _currentUser = user;
      _authState = AuthState.authenticated;
      return user;
    } catch (e) {
      _errorMessage = 'Could not sign in as reviewer: $e';
      _authState = AuthState.signedOut;
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Attempts to silently restore a Supabase session on app startup.
  /// Does NOT show loading state — this is a background restoration.
  Future<void> tryRestoreSupabaseSession() async {
    try {
      final user = await userRepo.restoreSupabaseSession();
      if (user != null && _currentUser == null) {
        _currentUser = user;
        _authState = AuthState.authenticated;
        notifyListeners();
      }
    } catch (_) {
      // Non-blocking: session restoration failure is not fatal
    }
  }

  /// Silently refreshes or restores a valid backend session before trip joins.
  Future<GuestUser?> ensureValidSession() async {
    try {
      final user = await userRepo.ensureValidSession();
      if (user != null) {
        _currentUser = user;
        _authState = AuthState.authenticated;
        notifyListeners();
      }
      return user;
    } catch (_) {
      return null;
    }
  }

  Future<void> logout() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await userRepo.logout();
      _currentUser = null;
      _authState = AuthState.signedOut;
    } catch (e) {
      _errorMessage = 'Could not logout: $e';
      _currentUser = null;
      _authState = AuthState.signedOut;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Permanently deletes the account and all associated cloud data.
  Future<bool> deleteAccount() async {
    return deleteAccountAndPurgeData();
  }

  /// Permanently deletes the account and all associated local and cloud data.
  /// Encapsulates multi-store purging across SQLite, SecureStorage, LocalStorage, and Remote backend.
  Future<bool> deleteAccountAndPurgeData() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await userRepo.purgeAllUserData();
      _accountDeletedFarewellActive = true;
      _currentUser = null;
      _authState = AuthState.signedOut;
      return true;
    } catch (e) {
      _accountDeletedFarewellActive = false;
      _errorMessage = e.toString().replaceFirst('Bad state: ', '');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<GuestUser?> updatePaymentInfo(String upiId, {String? upiQr}) async {
    try {
      final updated = await userRepo.updatePaymentInfo(upiId, upiQr: upiQr);
      if (updated != null) {
        _currentUser = updated;
        notifyListeners();
      }
      return updated;
    } catch (_) {
      return null;
    }
  }

  Future<GuestUser?> updateUserProfile({
    required String displayName,
    String? phoneNumber,
    String? avatarUrl,
    String? email,
    String? upiId,
    String? bio,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await userRepo.updateUserProfile(
        displayName: displayName,
        phoneNumber: phoneNumber,
        avatarUrl: avatarUrl,
        email: email,
        upiId: upiId,
        bio: bio,
      );
      _currentUser = updated;
      return updated;
    } catch (e) {
      _errorMessage = 'Could not update profile: $e';
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  bool get hasCompletedOnboarding => userRepo.hasCompletedOnboarding();

  Future<void> setOnboardingCompleted(bool completed) async {
    await userRepo.setOnboardingCompleted(completed);
    notifyListeners();
  }

  DateTime? get lastSyncTime => userRepo.getLastSyncTime();

  Future<void> recordSyncCompleted() async {
    final now = DateTime.now();
    await userRepo.saveLastSyncTime(now);
    notifyListeners();
  }

  bool get isAutoSyncEnabled => userRepo.isAutoSyncEnabled();

  Future<void> setAutoSyncEnabled(bool enabled) async {
    await userRepo.setAutoSyncEnabled(enabled);
    notifyListeners();
  }
}
