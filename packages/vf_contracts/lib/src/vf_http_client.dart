import 'cancellation_signal.dart';
import 'capability_key.dart';
import 'vf_failure.dart';

/// The baseline HTTP provider used by portable consumers.
const vfHttpCapability = VfCapabilityKey<VfHttpClient>('http');

/// Download progress with known or unknown totals, when explicitly exposed.
const vfHttpDownloadProgressCapability = VfCapabilityKey<VfHttpProgressClient>(
  'http_download_progress',
);

/// An HTTP client that opts into revision-aware session refresh.
///
/// Its session policy scopes credentials to an approved audience and only
/// replays eligible requests. The caller uses the ordinary HTTP API.
const vfHttpSessionCapability = VfCapabilityKey<VfHttpClient>('http_session');

typedef VfHttpResponse = ({
  int statusCode,
  Object? data,
  Map<String, List<String>> headers,
});

enum VfTransferDirection { upload, download }

/// Progress for a single wire attempt, including replays.
///
/// Attempts are one-based. Byte counts are nonnegative and monotonic per
/// direction within an attempt. Report an unknown total as null. The owning
/// client stops delivery when the request is cancelled or its owner retires.
typedef VfTransferProgress = ({
  VfTransferDirection direction,
  int transferredBytes,
  int? totalBytes,
  int attempt,
});

/// What the transport can establish after an unsuccessful request attempt.
enum VfHttpDeliveryCertainty {
  /// Use when the transport cannot prove either safe outcome.
  potentiallyDelivered,

  /// The transport can prove the request was never sent.
  definitelyNotSent,

  /// The server is known to have rejected the request before execution.
  rejectedBeforeExecution,
}

/// Portable classification of an unsuccessful one-based wire attempt.
typedef VfHttpAttemptMetadata = ({
  int attempt,
  VfHttpDeliveryCertainty deliveryCertainty,
});

/// Portable request/response API. Use an absolute HTTP(S) URI, a method
/// token, and optional string headers. Omit the body, pass UTF-8 text, or
/// send JSON-compatible data with a JSON Content-Type. Default adapters
/// decode JSON responses by Content-Type and expose other text as UTF-8.
///
/// Ordinary 2xx responses complete successfully. HTTP errors expose a
/// [VfFailure] with a stable code and a safe status when readable, including
/// when the response body is malformed. A pre-cancelled request never
/// dispatches. Caller cancellation and owner retirement stop local delivery
/// of in-flight results, regardless of when the transport settles.
///
/// Timeouts use the portable timeout failure code when a provider's timeout
/// fires. The provider owns its timeout configuration and phase guarantees.
abstract interface class VfHttpClient {
  Future<VfHttpResponse> request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    VfCancellationSignal? cancellation,
  });
}

/// Optional progress interface. Each advertised progress capability determines
/// which transfer directions the provider guarantees for the selected target.
abstract interface class VfHttpProgressClient implements VfHttpClient {
  @override
  Future<VfHttpResponse> request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    VfCancellationSignal? cancellation,
    void Function(VfTransferProgress)? onProgress,
  });
}

/// A redaction-safe destination for portable failures and diagnostics.
///
/// Request paths, queries, fragments and user information can contain secrets.
String vfHttpDiagnosticOrigin(Uri uri) {
  if (uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return '[no HTTP origin]';
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  ).toString();
}

/// Normalizes the portable method token or returns null for an invalid one.
String? vfNormalizeHttpMethod(String method) {
  final normalized = method.trim().toUpperCase();
  return _httpMethodToken.hasMatch(normalized) ? normalized : null;
}

final _httpMethodToken = RegExp(r"^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$");
