import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../storage/secure_storage_service.dart';

/// User-friendly error thrown by [ApiClient] on network or HTTP failures.
class ApiException implements Exception {
  const ApiException({
    required this.message,
    this.statusCode,
    this.isUnauthorized = false,
    this.isNetworkError = false,
  });

  final String message;
  final int? statusCode;
  final bool isUnauthorized;
  final bool isNetworkError;

  @override
  String toString() => message;
}

/// Holds the active backend base URL (defaults to [AppConfig.defaultApiBaseUrl],
/// overridable at runtime for local Wi-Fi LAN testing on Android devices).
class ApiBaseUrlNotifier extends Notifier<String> {
  @override
  String build() => AppConfig.normalizeBaseUrl(AppConfig.defaultApiBaseUrl);

  Future<void> loadSavedUrl() async {
    final saved = await ref.read(secureStorageProvider).readApiBaseUrl();
    if (saved != null && AppConfig.isValidHttpUrl(saved)) {
      final normalized = AppConfig.normalizeBaseUrl(saved);
      final host = Uri.tryParse(normalized)?.host.toLowerCase() ?? '';
      // Auto-migrate stale emulator loopback or expired quick-tunnel URLs to
      // the live production server so upgraded devices never hang on startup.
      if (host == '10.0.2.2' || host.endsWith('.trycloudflare.com')) {
        await ref.read(secureStorageProvider).deleteApiBaseUrl();
        state = AppConfig.normalizeBaseUrl(AppConfig.defaultApiBaseUrl);
        return;
      }
      state = normalized;
    }
  }

  Future<void> setBaseUrl(String rawUrl) async {
    final normalized = AppConfig.normalizeBaseUrl(rawUrl);
    if (!AppConfig.isValidHttpUrl(normalized)) {
      throw const ApiException(
        message: 'Enter a valid http:// or https:// server URL.',
      );
    }
    await ref.read(secureStorageProvider).writeApiBaseUrl(normalized);
    state = normalized;
  }

  Future<void> resetToDefault() async {
    await ref.read(secureStorageProvider).deleteApiBaseUrl();
    state = AppConfig.normalizeBaseUrl(AppConfig.defaultApiBaseUrl);
  }
}

final apiBaseUrlProvider = NotifierProvider<ApiBaseUrlNotifier, String>(
  ApiBaseUrlNotifier.new,
);

/// Configured Dio HTTP client with Bearer JWT injection and normalized errors.
class ApiClient {
  ApiClient({
    required SecureStorageService secureStorage,
    required String Function() baseUrlReader,
    Dio? dio,
  })  : _secureStorage = secureStorage,
        _baseUrlReader = baseUrlReader,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: AppConfig.connectTimeout,
                receiveTimeout: AppConfig.receiveTimeout,
                headers: const {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                },
              ),
            ) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.baseUrl = _baseUrlReader();
          final token = await _secureStorage.readAccessToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          } else {
            options.headers.remove('Authorization');
          }
          handler.next(options);
        },
      ),
    );
  }

  final SecureStorageService _secureStorage;
  final String Function() _baseUrlReader;
  final Dio _dio;

  Future<Map<String, dynamic>> getJson(String path) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(path);
      return _unwrapMap(response);
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Future<List<Map<String, dynamic>>> getJsonList(String path) async {
    try {
      final response = await _dio.get<List<dynamic>>(path);
      final data = response.data;
      if (data == null) {
        return const [];
      }
      return data.cast<Map<String, dynamic>>();
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(path, data: body);
      return _unwrapMap(response);
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Future<void> postVoid(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      await _dio.post<void>(path, data: body);
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Future<Map<String, dynamic>> putJson(
    String path, {
    required Map<String, dynamic> body,
  }) async {
    try {
      final response = await _dio.put<Map<String, dynamic>>(path, data: body);
      return _unwrapMap(response);
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Future<Map<String, dynamic>> deleteJson(String path) async {
    try {
      final response = await _dio.delete<Map<String, dynamic>>(path);
      return _unwrapMap(response);
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Future<void> deleteVoid(String path) async {
    try {
      await _dio.delete<void>(path);
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  Map<String, dynamic> _unwrapMap(Response<Map<String, dynamic>> response) {
    final data = response.data;
    if (data == null) {
      throw ApiException(
        message: 'Server returned an empty response.',
        statusCode: response.statusCode,
      );
    }
    return data;
  }

  ApiException _mapDioError(DioException error) {
    final statusCode = error.response?.statusCode;
    final data = error.response?.data;

    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.connectionError) {
      return ApiException(
        message:
            'You appear to be offline — check your connection and try again.',
        statusCode: statusCode,
        isNetworkError: true,
      );
    }

    String? serverDetail;
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        serverDetail = detail.trim();
      } else if (detail is List && detail.isNotEmpty) {
        final first = detail.first;
        if (first is Map<String, dynamic> && first['msg'] is String) {
          serverDetail = first['msg'] as String;
        }
      }
    }

    if (statusCode == 401) {
      return ApiException(
        message: serverDetail ?? 'Authentication required. Please sign in again.',
        statusCode: 401,
        isUnauthorized: true,
      );
    }

    return ApiException(
      message: serverDetail ??
          'Request failed${statusCode != null ? ' (HTTP $statusCode)' : ''}. Please try again.',
      statusCode: statusCode,
    );
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    secureStorage: ref.read(secureStorageProvider),
    baseUrlReader: () => ref.read(apiBaseUrlProvider),
  );
});
