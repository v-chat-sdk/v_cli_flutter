/// Stable failure codes produced at the HTTP networking boundary.
abstract final class VfHttpErrorCode {
  static const String invalidRequest = 'http_invalid_request';
  static const String scopeClosed = 'http_scope_closed';
  static const String cancelled = 'http_cancelled';
  static const String timeout = 'http_timeout';
  static const String badCertificate = 'http_bad_certificate';
  static const String connectionError = 'http_connection_error';
  static const String unauthorized = 'http_unauthorized';
  static const String forbidden = 'http_forbidden';
  static const String clientError = 'http_client_error';
  static const String serverError = 'http_server_error';
  static const String badResponse = 'http_bad_response';
  static const String decodeError = 'http_decode_error';
  static const String transportError = 'http_transport_error';

  /// Classifies a rejected HTTP response without decoding its body.
  static String forStatus(int? statusCode) {
    if (statusCode == null) return VfHttpErrorCode.badResponse;
    if (statusCode == 401) return VfHttpErrorCode.unauthorized;
    if (statusCode == 403) return VfHttpErrorCode.forbidden;
    if (statusCode >= 400 && statusCode < 500) {
      return VfHttpErrorCode.clientError;
    }
    if (statusCode >= 500 && statusCode < 600) {
      return VfHttpErrorCode.serverError;
    }
    return VfHttpErrorCode.badResponse;
  }
}
