// SPDX-License-Identifier: AGPL-3.0-only
// Offline stub replacing `package:dio/dio.dart` for unused utility extensions.
// ignore_for_file: type=lint

typedef ProgressCallback = void Function(int count, int total);

enum DioExceptionType {
  connectionTimeout,
  sendTimeout,
  receiveTimeout,
  badCertificate,
  badResponse,
  cancel,
  connectionError,
  unknown,
}

class BaseOptions {
  BaseOptions({
    this.baseUrl = '',
    this.connectTimeout,
    this.receiveTimeout,
    this.sendTimeout,
    Map<String, dynamic>? headers,
    this.queryParameters,
    this.responseType,
    this.followRedirects = true,
    this.validateStatus,
  }) : headers = headers ?? <String, dynamic>{};

  String baseUrl;
  Duration? connectTimeout;
  Duration? receiveTimeout;
  Duration? sendTimeout;
  Map<String, dynamic> headers;
  Map<String, dynamic>? queryParameters;
  Object? responseType;
  bool followRedirects;
  bool Function(int?)? validateStatus;

  BaseOptions copyWith({
    String? baseUrl,
    Duration? connectTimeout,
    Duration? receiveTimeout,
    Duration? sendTimeout,
    Map<String, dynamic>? headers,
    Map<String, dynamic>? queryParameters,
    Object? responseType,
    bool? followRedirects,
    bool Function(int?)? validateStatus,
  }) =>
      BaseOptions(
        baseUrl: baseUrl ?? this.baseUrl,
        connectTimeout: connectTimeout ?? this.connectTimeout,
        receiveTimeout: receiveTimeout ?? this.receiveTimeout,
        sendTimeout: sendTimeout ?? this.sendTimeout,
        headers: headers ?? this.headers,
        queryParameters: queryParameters ?? this.queryParameters,
        responseType: responseType ?? this.responseType,
        followRedirects: followRedirects ?? this.followRedirects,
        validateStatus: validateStatus ?? this.validateStatus,
      );
}

class Options {
  Options({
    this.method,
    this.headers,
    this.responseType,
    this.followRedirects,
    this.validateStatus,
    this.sendTimeout,
    this.receiveTimeout,
    this.extra,
  });

  String? method;
  Map<String, dynamic>? headers;
  Object? responseType;
  bool? followRedirects;
  bool Function(int?)? validateStatus;
  Duration? sendTimeout;
  Duration? receiveTimeout;
  Map<String, dynamic>? extra;

  RequestOptions compose(
    BaseOptions baseOpt,
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
    StackTrace? sourceStackTrace,
  }) =>
      RequestOptions(path: path, method: method ?? 'GET');
}

class DioMixin {
  static Options checkOptions(String method, Options options) {
    options.method ??= method;
    return options;
  }
}

class RequestOptions {
  RequestOptions({this.path = '', this.method = 'GET'});
  String path;
  String method;
  Uri get uri => Uri.tryParse(path) ?? Uri();
}

class Response<T> {
  Response({this.data, this.statusCode, this.statusMessage, RequestOptions? requestOptions})
      : requestOptions = requestOptions ?? RequestOptions();
  T? data;
  int? statusCode;
  String? statusMessage;
  RequestOptions requestOptions;
}

class DioException implements Exception {
  DioException({
    required this.requestOptions,
    this.response,
    this.type = DioExceptionType.unknown,
    this.error,
    this.message,
  });

  final RequestOptions requestOptions;
  final Response<dynamic>? response;
  final DioExceptionType type;
  final Object? error;
  final String? message;

  @override
  String toString() => 'DioException($type): ${message ?? error ?? ''}';
}

class CancelToken {
  bool get isCancelled => false;
  void cancel([Object? reason]) {}
}

class Dio {
  Dio([BaseOptions? options]) : options = options ?? BaseOptions();

  BaseOptions options;

  Future<Response<T>> request<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    Options? options,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) {
    throw UnsupportedError('Offline Laplace adapter forbids Dio HTTP requests: $path');
  }

  Future<Response<T>> get<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onReceiveProgress,
  }) {
    throw UnsupportedError('Offline Laplace adapter forbids Dio HTTP requests: $path');
  }

  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) {
    throw UnsupportedError('Offline Laplace adapter forbids Dio HTTP requests: $path');
  }

  void close({bool force = false}) {}
}
