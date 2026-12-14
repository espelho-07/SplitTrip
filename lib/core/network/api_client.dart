import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import 'api_exceptions.dart';

class ApiClient {
  final http.Client _httpClient;
  String? _authToken;
  void Function(bool isOnline)? onConnectivityChanged;
  void Function(String reason)? onAccountDeleted;
  void Function()? onUnauthorizedDetected;
  void Function(Duration retryAfter)? onRateLimited;
  void Function()? onRefreshSucceeded;
  void Function()? onSessionRevoked;
  Future<String?> Function()? onRefreshSession;
  Completer<bool>? _refreshInFlight;
  String? _lastRefreshedToken;
  String? _failedRefreshForToken;
  DateTime? _failedRefreshAt;
  DateTime? _rateLimitedUntil;
  DateTime? _loginRateLimitedUntil;

  ApiClient({http.Client? httpClient}) : _httpClient = httpClient ?? http.Client();

  void setAuthToken(String? token) {
    if (token != _authToken) {
      _failedRefreshForToken = null;
      _failedRefreshAt = null;
      if (token != null && token.isNotEmpty) {
        _lastRefreshedToken = token;
      }
    }
    _authToken = token;
  }

  String? get authToken => _authToken;

  DateTime? get rateLimitedUntil => _rateLimitedUntil;

  Duration? get remainingRateLimitCooldown {
    final until = _rateLimitedUntil;
    if (until == null) return null;
    final diff = until.difference(DateTime.now());
    if (diff.isNegative || diff == Duration.zero) {
      _rateLimitedUntil = null;
      return null;
    }
    return diff;
  }

  Duration? get remainingLoginRateLimitCooldown {
    final until = _loginRateLimitedUntil;
    if (until == null) return null;
    final diff = until.difference(DateTime.now());
    if (diff.isNegative || diff == Duration.zero) {
      _loginRateLimitedUntil = null;
      return null;
    }
    return diff;
  }

  bool get isRateLimited => remainingRateLimitCooldown != null;

  bool get isLoginRateLimited => remainingLoginRateLimitCooldown != null;

  void clearRateLimitCooldown() {
    _rateLimitedUntil = null;
    _loginRateLimitedUntil = null;
  }

  Map<String, String> _buildHeaders({Map<String, String>? extraHeaders}) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (_authToken != null && _authToken!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_authToken';
    }
    if (extraHeaders != null && extraHeaders.isNotEmpty) {
      headers.addAll(extraHeaders);
    }
    return headers;
  }

  Uri _buildUri(String path, [Map<String, dynamic>? queryParams]) {
    final base = AppConfig.baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final urlStr = '$base$cleanPath';

    if (queryParams != null && queryParams.isNotEmpty) {
      final stringParams = queryParams.map((k, v) => MapEntry(k, v.toString()));
      return Uri.parse(urlStr).replace(queryParameters: stringParams);
    }
    return Uri.parse(urlStr);
  }

  static const Duration _defaultTimeout = Duration(seconds: 25);

  /// Probes the backend server to distinguish between local Wi-Fi connectivity and actual server reachability.
  Future<bool> checkServerReachability({Duration timeout = const Duration(seconds: 4)}) async {
    try {
      final uri = _buildUri('/health');
      final response = await _httpClient
          .get(uri, headers: _buildHeaders())
          .timeout(timeout);
      final isReachable = response.statusCode >= 200 && response.statusCode < 500;
      if (isReachable) {
        onConnectivityChanged?.call(true);
      }
      return isReachable;
    } catch (_) {
      return false;
    }
  }

  /// Silently wakes a cold-starting Render backend in the background without
  /// falsely flagging active 5G/Wi-Fi devices as offline.
  Future<bool> wakeUpBackendInBackground({
    Duration maxDuration = const Duration(seconds: 40),
    void Function(bool waking)? onBackendWakingChanged,
  }) async {
    final deadline = DateTime.now().add(maxDuration);
    const delays = <int>[1, 2, 4, 8];
    int attempt = 0;
    onBackendWakingChanged?.call(true);

    try {
      while (DateTime.now().isBefore(deadline)) {
        try {
          final uri = _buildUri('/health');
          final response = await _httpClient
              .get(uri, headers: _buildHeaders())
              .timeout(const Duration(seconds: 8));
          if (response.statusCode >= 200 && response.statusCode < 500) {
            onConnectivityChanged?.call(true);
            return true;
          }
        } catch (_) {
          // Backend still waking up; retry with backoff up to maxDuration
        }

        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        final waitSec = delays[attempt < delays.length ? attempt : delays.length - 1];
        attempt++;
        final wait = Duration(seconds: waitSec);
        await Future<void>.delayed(wait < remaining ? wait : remaining);
      }
      return false;
    } finally {
      onBackendWakingChanged?.call(false);
    }
  }

  bool _isLoginAuthEndpoint(String path) {
    final normalized = path.toLowerCase();
    return normalized.contains('/auth/kith-login') ||
        normalized.contains('/auth/recover') ||
        normalized.contains('/auth/guest') ||
        normalized.contains('/auth/nirniq') ||
        normalized.contains('/auth/google');
  }

  bool _isSessionAuthEndpoint(String path) {
    final normalized = path.toLowerCase();
    return normalized.contains('/auth/refresh') ||
        normalized.contains('/auth/status') ||
        normalized.contains('/auth/sync-guest');
  }

  void _guardAuthRateLimit(String path) {
    if (_isLoginAuthEndpoint(path)) {
      final remainingLogin = remainingLoginRateLimitCooldown;
      if (remainingLogin != null) {
        final retrySec = remainingLogin.inSeconds < 1 ? 1 : remainingLogin.inSeconds;
        throw ApiException(
          message:
              'Too many sign-in attempts. Please retry after $retrySec seconds.',
          code: 'RATE_LIMIT_EXCEEDED',
          statusCode: 429,
          details: {'retryAfterSeconds': retrySec},
        );
      }
      return;
    }

    if (_isSessionAuthEndpoint(path)) {
      final remainingSession = remainingRateLimitCooldown;
      if (remainingSession != null) {
        final retrySec = remainingSession.inSeconds < 1 ? 1 : remainingSession.inSeconds;
        throw ApiException(
          message:
              'Session sync temporarily paused. Please retry after $retrySec seconds.',
          code: 'RATE_LIMIT_EXCEEDED',
          statusCode: 429,
          details: {'retryAfterSeconds': retrySec},
        );
      }
    }
  }

  Future<String?> _coalescedRefreshSession({String? failedWithToken}) async {
    if (isRateLimited) {
      return null;
    }
    if (failedWithToken != null &&
        failedWithToken.isNotEmpty &&
        _failedRefreshForToken == failedWithToken &&
        _failedRefreshAt != null &&
        DateTime.now().difference(_failedRefreshAt!) < const Duration(seconds: 5)) {
      return null;
    }
    if (_authToken != null &&
        _authToken!.isNotEmpty &&
        failedWithToken != null &&
        _authToken != failedWithToken) {
      return _authToken;
    }

    final existing = _refreshInFlight;
    if (existing != null) {
      final ok = await existing.future;
      return ok ? (_lastRefreshedToken ?? _authToken) : null;
    }

    final refresher = onRefreshSession;
    if (refresher == null) return null;

    final completer = Completer<bool>();
    _refreshInFlight = completer;

    try {
      final token = await refresher();
      if (token != null && token.isNotEmpty) {
        _lastRefreshedToken = token;
        _failedRefreshForToken = null;
        _failedRefreshAt = null;
        setAuthToken(token);
        onRefreshSucceeded?.call();
        if (!completer.isCompleted) {
          completer.complete(true);
        }
        return token;
      }
      _failedRefreshForToken = failedWithToken;
      _failedRefreshAt = DateTime.now();
      if (!completer.isCompleted) {
        completer.complete(false);
      }
      return null;
    } catch (_) {
      _failedRefreshForToken = failedWithToken;
      _failedRefreshAt = DateTime.now();
      if (!completer.isCompleted) {
        completer.complete(false);
      }
      return null;
    } finally {
      if (identical(_refreshInFlight, completer)) {
        _refreshInFlight = null;
      }
    }
  }

  bool _isAccountDeletedResponse(http.Response response) {
    if (response.body.isEmpty) return false;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['error'] is Map<String, dynamic>) {
        final err = decoded['error'] as Map<String, dynamic>;
        final code = err['code']?.toString() ?? '';
        final msg = err['message']?.toString().toLowerCase() ?? '';
        return code == 'ACCOUNT_DELETED' || msg.contains('permanently deleted');
      }
    } catch (_) {}
    return false;
  }

  Future<http.Response> _sendWithAuthRetry(
    Future<http.Response> Function() send, {
    required String path,
  }) async {
    _guardAuthRateLimit(path);
    final requestToken = _authToken;
    var response = await send().timeout(_defaultTimeout);
    if (response.statusCode == 401 &&
        !path.contains('/auth/') &&
        !_isAccountDeletedResponse(response)) {
      onUnauthorizedDetected?.call();
      if (onRefreshSession != null && !isRateLimited) {
        final freshToken = await _coalescedRefreshSession(
          failedWithToken: requestToken,
        );
        if (freshToken != null && freshToken.isNotEmpty) {
          response = await send().timeout(_defaultTimeout);
        }
      }
    }
    return response;
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? queryParams}) async {
    try {
      final uri = _buildUri(path, queryParams);
      final response = await _sendWithAuthRetry(
        () => _httpClient.get(uri, headers: _buildHeaders()),
        path: path,
      );
      return _processResponse(response, requestPath: path);
    } on SocketException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Unable to reach server. Operating in offline mode.');
    } on TimeoutException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Request timed out. Please check your network and retry.');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw NetworkException(message: e.toString());
    }
  }

  Future<dynamic> post(String path, {dynamic body}) =>
      postWithHeaders(path, body: body);

  Future<dynamic> postWithHeaders(
    String path, {
    dynamic body,
    Map<String, String>? headers,
  }) async {
    try {
      final uri = _buildUri(path);
      final response = await _sendWithAuthRetry(
        () => _httpClient.post(
          uri,
          headers: _buildHeaders(extraHeaders: headers),
          body: body != null ? jsonEncode(body) : null,
        ),
        path: path,
      );
      return _processResponse(response, requestPath: path);
    } on SocketException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Unable to reach server. Operating in offline mode.');
    } on TimeoutException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Request timed out. Please check your network and retry.');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw NetworkException(message: e.toString());
    }
  }

  Future<dynamic> put(String path, {dynamic body}) async {
    try {
      final uri = _buildUri(path);
      final response = await _sendWithAuthRetry(
        () => _httpClient.put(
          uri,
          headers: _buildHeaders(),
          body: body != null ? jsonEncode(body) : null,
        ),
        path: path,
      );
      return _processResponse(response, requestPath: path);
    } on SocketException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Unable to reach server. Operating in offline mode.');
    } on TimeoutException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Request timed out. Please check your network and retry.');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw NetworkException(message: e.toString());
    }
  }

  Future<dynamic> patch(String path, {dynamic body}) async {
    try {
      final uri = _buildUri(path);
      final response = await _sendWithAuthRetry(
        () => _httpClient.patch(
          uri,
          headers: _buildHeaders(),
          body: body != null ? jsonEncode(body) : null,
        ),
        path: path,
      );
      return _processResponse(response, requestPath: path);
    } on SocketException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Unable to reach server. Operating in offline mode.');
    } on TimeoutException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Request timed out. Please check your network and retry.');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw NetworkException(message: e.toString());
    }
  }

  Future<dynamic> delete(String path) => deleteWithOptions(path);

  Future<dynamic> deleteWithOptions(
    String path, {
    dynamic body,
    Map<String, String>? headers,
  }) async {
    try {
      final uri = _buildUri(path);
      final response = await _sendWithAuthRetry(
        () => _httpClient.delete(
          uri,
          headers: _buildHeaders(extraHeaders: headers),
          body: body != null ? jsonEncode(body) : null,
        ),
        path: path,
      );
      return _processResponse(response, requestPath: path);
    } on SocketException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Unable to reach server. Operating in offline mode.');
    } on TimeoutException catch (_) {
      onConnectivityChanged?.call(false);
      throw const NetworkException(message: 'Request timed out. Please check your network and retry.');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw NetworkException(message: e.toString());
    }
  }

  dynamic _processResponse(http.Response response, {String requestPath = ''}) {
    final resolvedPath = requestPath.isNotEmpty
        ? requestPath
        : (response.request?.url.path ?? '');
    dynamic decoded;
    try {
      if (response.body.isNotEmpty) {
        decoded = jsonDecode(response.body);
      }
    } catch (_) {
      decoded = null;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      onConnectivityChanged?.call(true);
      if (decoded is Map<String, dynamic> && decoded.containsKey('data')) {
        return decoded['data'];
      }
      return decoded;
    }

    // Handle Error Status Codes
    String message = 'An error occurred';
    String code = 'API_ERROR';
    dynamic details;

    if (decoded is Map<String, dynamic> && decoded.containsKey('error')) {
      final err = decoded['error'];
      if (err is Map<String, dynamic>) {
        message = err['message'] ?? message;
        code = err['code'] ?? code;
        details = err['details'];
      }
    }

    switch (response.statusCode) {
      case 400:
        throw ValidationException(message: message, details: details);
      case 401:
        if (code == 'ACCOUNT_DELETED' || message.toLowerCase().contains('permanently deleted')) {
          onAccountDeleted?.call(message);
          throw AccountDeletedException(message: message, details: details);
        }
        if (!resolvedPath.contains('/auth/')) {
          onUnauthorizedDetected?.call();
          onSessionRevoked?.call();
        }
        throw UnauthorizedException(message: message);
      case 403:
        if (code == 'ACCOUNT_DELETED' || message.toLowerCase().contains('permanently deleted')) {
          onAccountDeleted?.call(message);
          throw AccountDeletedException(message: message, details: details);
        }
        throw ForbiddenException(message: message);
      case 404:
        throw NotFoundException(message: message);
      case 409:
        throw ConflictException(message: message, details: details);
      default:
        if (response.statusCode == 429) {
          final retryAfterHeader = response.headers['retry-after'];
          final retryAfterSec = int.tryParse(retryAfterHeader ?? '') ??
              (decoded is Map<String, dynamic> && decoded['error'] is Map<String, dynamic>
                  ? int.tryParse(decoded['error']['retryAfterSeconds']?.toString() ?? '')
                  : null);
          final effectiveCooldownSec =
              (retryAfterSec != null && retryAfterSec > 0) ? retryAfterSec : 60;
          final cooldown = Duration(seconds: effectiveCooldownSec);
          if (_isLoginAuthEndpoint(resolvedPath)) {
            _loginRateLimitedUntil = DateTime.now().add(cooldown);
          } else {
            _rateLimitedUntil = DateTime.now().add(cooldown);
            onRateLimited?.call(cooldown);
          }
          throw ApiException(
            message: message,
            statusCode: 429,
            code: code,
            details: retryAfterSec != null
                ? {'retryAfterSeconds': retryAfterSec}
                : details,
          );
        }
        throw ApiException(
          message: message,
          code: code,
          statusCode: response.statusCode,
          details: details,
        );
    }
  }
}
