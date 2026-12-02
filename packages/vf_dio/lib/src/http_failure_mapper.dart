import 'package:dio/dio.dart';
import 'package:vf_contracts/vf_contracts.dart';

/// Maps Dio and request-lifecycle failures into sanitized [VfFailure] values.
final class VfHttpFailureMapper {
  const VfHttpFailureMapper();

  static const String requestOperation = 'http.request';

  /// Projects an HTTP destination to its origin. Paths can contain opaque tokens.
  String sanitizeUri(Uri uri) => vfHttpDiagnosticOrigin(uri);

  /// Creates a sanitized failure for an invalid HTTP request argument.
  VfFailure invalidRequest({required Uri uri, String? scopeId}) => VfFailure(
    code: VfHttpErrorCode.invalidRequest,
    operation: requestOperation,
    message: 'HTTP request method must be a valid non-empty HTTP token.',
    context: _context(method: '[invalid]', uri: uri, scopeId: scopeId),
  );

  /// Creates a sanitized failure when the owning scope or client is closed.
  VfFailure scopeClosed({
    required String method,
    required Uri uri,
    required String reason,
    String? scopeId,
  }) => VfFailure(
    code: VfHttpErrorCode.scopeClosed,
    operation: requestOperation,
    message: 'HTTP request rejected because the owner or client is closed.',
    context: _context(
      method: method,
      uri: uri,
      scopeId: scopeId,
      reason: reason,
    ),
  );

  /// Creates a sanitized failure when a request is cancelled.
  VfFailure cancelled({
    required String method,
    required Uri uri,
    required String reason,
    String? scopeId,
  }) => VfFailure(
    code: VfHttpErrorCode.cancelled,
    operation: requestOperation,
    message: 'HTTP request was cancelled.',
    context: _context(
      method: method,
      uri: uri,
      scopeId: scopeId,
      reason: reason,
    ),
  );

  /// Creates a sanitized failure for an invalid or incomplete HTTP response.
  VfFailure badResponse({
    required String method,
    required Uri uri,
    int? statusCode,
    String? scopeId,
  }) => VfFailure(
    code: VfHttpErrorCode.forStatus(statusCode),
    operation: requestOperation,
    message: _statusMessage(statusCode),
    context: _context(
      method: method,
      uri: uri,
      scopeId: scopeId,
      statusCode: statusCode,
      dioType: DioExceptionType.badResponse.name,
    ),
  );

  /// Maps any [DioException] or unexpected error to a sanitized [VfFailure].
  VfFailure mapError(
    Object error, {
    required String method,
    required Uri uri,
    String? scopeId,
    int? receivedStatusCode,
  }) {
    if (error is DioException) {
      final status = error.response?.statusCode ?? receivedStatusCode;
      if (error.type == DioExceptionType.unknown &&
          error.error is FormatException &&
          status != null) {
        final targetUri = _effectiveUri(error, uri);
        if (status >= 400 && status < 600) {
          return badResponse(
            method: method,
            uri: targetUri,
            statusCode: status,
            scopeId: scopeId,
          );
        }
        return VfFailure(
          code: VfHttpErrorCode.decodeError,
          operation: requestOperation,
          message: 'HTTP response body could not be decoded.',
          context: _context(
            method: method,
            uri: targetUri,
            scopeId: scopeId,
            statusCode: status,
          ),
        );
      }
      return _mapDioException(
        error,
        method: method,
        uri: uri,
        scopeId: scopeId,
      );
    }
    return VfFailure(
      code: VfHttpErrorCode.transportError,
      operation: requestOperation,
      message: 'HTTP request failed with an unexpected transport error.',
      context: _context(method: method, uri: uri, scopeId: scopeId),
    );
  }

  VfFailure _mapDioException(
    DioException error, {
    required String method,
    required Uri uri,
    String? scopeId,
  }) {
    final targetUri = _effectiveUri(error, uri);
    final statusCode = error.response?.statusCode;
    return switch (error.type) {
      DioExceptionType.cancel => cancelled(
        method: method,
        uri: targetUri,
        reason: 'transport_cancelled',
        scopeId: scopeId,
      ),
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.transformTimeout => VfFailure(
        code: VfHttpErrorCode.timeout,
        operation: requestOperation,
        message: 'HTTP request timed out.',
        context: _context(
          method: method,
          uri: targetUri,
          scopeId: scopeId,
          dioType: error.type.name,
        ),
      ),
      DioExceptionType.badCertificate => VfFailure(
        code: VfHttpErrorCode.badCertificate,
        operation: requestOperation,
        message: 'HTTP request failed TLS certificate validation.',
        context: _context(
          method: method,
          uri: targetUri,
          scopeId: scopeId,
          dioType: error.type.name,
        ),
      ),
      DioExceptionType.connectionError => VfFailure(
        code: VfHttpErrorCode.connectionError,
        operation: requestOperation,
        message: 'HTTP request failed to establish a network connection.',
        context: _context(
          method: method,
          uri: targetUri,
          scopeId: scopeId,
          dioType: error.type.name,
        ),
      ),
      DioExceptionType.badResponse => badResponse(
        method: method,
        uri: targetUri,
        statusCode: statusCode,
        scopeId: scopeId,
      ),
      DioExceptionType.unknown => VfFailure(
        code: VfHttpErrorCode.transportError,
        operation: requestOperation,
        message: 'HTTP request failed with a transport error.',
        context: _context(
          method: method,
          uri: targetUri,
          scopeId: scopeId,
          dioType: error.type.name,
        ),
      ),
    };
  }

  Uri _effectiveUri(DioException error, Uri fallback) {
    final optionPath = error.requestOptions.path;
    if (optionPath.isEmpty) return fallback;
    try {
      return error.requestOptions.uri;
    } catch (_) {
      return fallback;
    }
  }

  String _statusMessage(int? statusCode) {
    if (statusCode == null) {
      return 'HTTP server returned a response without a status code.';
    }
    if (statusCode == 401) {
      return 'HTTP request was rejected with status 401 (unauthorized).';
    }
    if (statusCode == 403) {
      return 'HTTP request was rejected with status 403 (forbidden).';
    }
    if (statusCode >= 400 && statusCode < 500) {
      return 'HTTP request failed with client status $statusCode.';
    }
    if (statusCode >= 500 && statusCode < 600) {
      return 'HTTP request failed with server status $statusCode.';
    }
    return 'HTTP request failed with status $statusCode.';
  }

  Map<String, Object?> _context({
    required String method,
    required Uri uri,
    String? scopeId,
    int? statusCode,
    String? dioType,
    String? reason,
  }) => Map<String, Object?>.unmodifiable({
    'method': method,
    'target': sanitizeUri(uri),
    'scopeId': ?scopeId,
    'statusCode': ?statusCode,
    'dioType': ?dioType,
    'reason': ?reason,
  });
}
