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
  void Function()? onSessionRevoked;
  Future<String?> Function()? onRefreshSession;
  Future<String?>? _refreshInFlight;

  ApiClient({http.Client? httpClient}) : _httpClient = httpClient ?? http.Client();

  void setAuthToken(String? token) {
    _authToken = token;
  }

  String? get authToken => _authToken;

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
  Future<void> wakeUpBackendInBackground() async {
    try {
      final uri = _buildUri('/health');
      final response = await _httpClient
          .get(uri, headers: _buildHeaders())
          .timeout(const Duration(seconds: 15));
      if (response.statusCode >= 200 && response.statusCode < 500) {
        onConnectivityChanged?.call(true);
      }
    } catch (_) {
      // Ignore background wake-up timeouts
    }
  }

  Future<String?> _coalescedRefreshSession() {
    final existing = _refreshInFlight;
    if (existing != null) return existing;

    final refresher = onRefreshSession;
    if (refresher == null) return Future.value(null);

    final future = () async {
      try {
        final token = await refresher();
        if (token != null && token.isNotEmpty) {
          setAuthToken(token);
          return token;
        }
        return null;
      } catch (_) {
        return null;
      } finally {
        _refreshInFlight = null;
      }
    }();
    _refreshInFlight = future;
    return future;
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
    var response = await send().timeout(_defaultTimeout);
    if (response.statusCode == 401 &&
        !path.contains('/auth/') &&
        onRefreshSession != null &&
        !_isAccountDeletedResponse(response)) {
      final freshToken = await _coalescedRefreshSession();
      if (freshToken != null && freshToken.isNotEmpty) {
        response = await send().timeout(_defaultTimeout);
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
      return _processResponse(response);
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
      return _processResponse(response);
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
      return _processResponse(response);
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
      return _processResponse(response);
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
      return _processResponse(response);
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

  dynamic _processResponse(http.Response response) {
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
        final reqPath = response.request?.url.path ?? '';
        if (!reqPath.contains('/auth/')) {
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
