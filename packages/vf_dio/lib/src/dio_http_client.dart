import 'dart:async';

import 'package:dio/dio.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'audience_adapter.dart';
import 'http_failure_mapper.dart';
import 'http_auth_policy.dart';
import 'request_binding.dart';
import 'session_http_refresh.dart';

/// Dio-backed [VfHttpClient] with explicit scope ownership, cancellation, and redaction.
final class VfDioHttpClient implements VfHttpProgressClient {
  /// Creates a Dio HTTP client with optional scope ownership and injected dependencies.
  VfDioHttpClient({
    Dio? dio,
    BaseOptions? baseOptions,
    Iterable<Interceptor> interceptors = const [],
    VfScope? scope,
    VfCancellationSignal? ownerCancellation,
    this._diagnostics,
    this._moduleId,
    this._failureMapper = const VfHttpFailureMapper(),
    VfSessionHttpRefresh? session,
    VfHttpAuthPolicy? authPolicy,
    bool? ownsDio,
  }) : _dio = dio ?? Dio(baseOptions),
       _ownsDio = ownsDio ?? (dio == null),
       _scope = scope,
       _ownerCancellation = ownerCancellation ?? scope?.cancellation,
       _session = session,
       _authPolicy = authPolicy {
    if ((session == null) != (authPolicy == null)) {
      throw ArgumentError('Session HTTP requires both authority and policy.');
    }
    if (session != null) {
      if (!_ownsDio) {
        throw ArgumentError('Authenticated HTTP requires an owned transport.');
      }
      final adapter = VfAudienceAdapter(_dio.httpClientAdapter, session);
      _audienceAdapter = adapter;
      _dio.httpClientAdapter = adapter;
    }
    if (interceptors.isNotEmpty) {
      _dio.interceptors.addAll(interceptors);
    }
    if (scope != null) {
      if (scope.isOpen) {
        scope.own(_ownershipHandle, dispose: (_) => close());
      } else {
        _closed = true;
      }
    }
  }

  /// Creates a test-only client with an injected [HttpClientAdapter].
  factory VfDioHttpClient.withAdapter({
    required HttpClientAdapter adapter,
    BaseOptions? baseOptions,
    Iterable<Interceptor> interceptors = const [],
    VfScope? scope,
    VfCancellationSignal? ownerCancellation,
    VfDiagnosticWriter? diagnostics,
    String? moduleId,
    VfHttpFailureMapper failureMapper = const VfHttpFailureMapper(),
    VfSessionHttpRefresh? session,
    VfHttpAuthPolicy? authPolicy,
  }) {
    final dio = Dio(baseOptions)..httpClientAdapter = adapter;
    return VfDioHttpClient(
      dio: dio,
      interceptors: interceptors,
      scope: scope,
      ownerCancellation: ownerCancellation,
      diagnostics: diagnostics,
      moduleId: moduleId,
      failureMapper: failureMapper,
      session: session,
      authPolicy: authPolicy,
      ownsDio: true,
    );
  }

  static final RegExp _httpMethodToken = RegExp(
    r"^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$",
  );

  final Dio _dio;
  final bool _ownsDio;
  final VfScope? _scope;
  final VfCancellationSignal? _ownerCancellation;
  final VfDiagnosticWriter? _diagnostics;
  final String? _moduleId;
  final VfHttpFailureMapper _failureMapper;
  final VfSessionHttpRefresh? _session;
  final VfHttpAuthPolicy? _authPolicy;
  VfAudienceAdapter? _audienceAdapter;
  final Object _ownershipHandle = Object();
  final Set<VfHttpRequestBinding> _activeBindings = <VfHttpRequestBinding>{};
  final Expando<Set<VfHttpRequestBinding>> _signalBindings =
      Expando<Set<VfHttpRequestBinding>>();

  int _nextRequestSequence = 0;
  bool _closed = false;

  /// Direct escape hatch to the underlying [Dio] instance.
  Dio get dio => _dio;

  /// Whether this client has been closed or its owning scope is no longer open.
  bool get isClosed => _closed || (_scope != null && !_scope.isOpen);

  @override
  Future<VfHttpResponse> request(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    Object? body,
    VfCancellationSignal? cancellation,
    bool authenticated = true,
    Object? Function()? replayBody,
    String? idempotencyKey,
    void Function(VfTransferProgress)? onProgress,
  }) {
    final normalizedMethod = vfNormalizeHttpMethod(method);
    if (normalizedMethod == null) {
      return Future<VfHttpResponse>.error(
        _failureMapper.invalidRequest(uri: uri, scopeId: _scope?.id),
      );
    }
    final preFailure = _checkPreConditions(normalizedMethod, uri, cancellation);
    if (preFailure != null) {
      return Future<VfHttpResponse>.error(preFailure);
    }
    final session = authenticated ? _session : null;
    if (session != null &&
        (!session.owner.isOpen ||
            !session.allows(uri) ||
            headers.keys.any((key) => key.toLowerCase() == 'authorization') ||
            (idempotencyKey != null &&
                headers.keys.any(
                  (key) => key.toLowerCase() == 'idempotency-key',
                )))) {
      return Future.error(_sessionFailure('http_auth_dispatch_denied'));
    }
    if (idempotencyKey != null &&
        (idempotencyKey.length > 128 ||
            !_httpMethodToken.hasMatch(idempotencyKey))) {
      return Future.error(_sessionFailure('http_invalid_idempotency_key'));
    }
    final requestId = 'http-${++_nextRequestSequence}';
    final attachedSignals = <VfCancellationSignal>[];
    late final VfHttpRequestBinding binding;
    binding = VfHttpRequestBinding(
      requestId: requestId,
      method: normalizedMethod,
      uri: uri,
      scopeId: _scope?.id,
      failureMapper: _failureMapper,
      onSettled: (settled) {
        _activeBindings.remove(settled);
        for (final signal in attachedSignals) {
          _signalBindings[signal]?.remove(settled);
        }
      },
      onCancelled: (cancelled, reason, durationMs) => _record(
        operation: 'http_request_cancelled',
        severity: 'info',
        data: {
          'requestId': cancelled.requestId,
          'method': cancelled.method,
          'target': _failureMapper.sanitizeUri(cancelled.uri),
          'reason': reason,
          'durationMs': durationMs,
        },
      ),
    );
    _activeBindings.add(binding);
    final scopeSignal = _scope?.cancellation;
    _watchSignal(scopeSignal, binding, attachedSignals, isOwner: true);
    if (_ownerCancellation != null &&
        !identical(_ownerCancellation, scopeSignal)) {
      _watchSignal(_ownerCancellation, binding, attachedSignals, isOwner: true);
    }
    if (cancellation != null &&
        !identical(cancellation, scopeSignal) &&
        !identical(cancellation, _ownerCancellation)) {
      _watchSignal(cancellation, binding, attachedSignals, isOwner: false);
    }
    final sessionSignal = session?.owner.cancellation;
    if (sessionSignal != null &&
        !attachedSignals.any((signal) => identical(signal, sessionSignal))) {
      _watchSignal(sessionSignal, binding, attachedSignals, isOwner: true);
    }
    _record(
      operation: 'http_request_started',
      severity: 'debug',
      data: {
        'requestId': requestId,
        'method': normalizedMethod,
        'target': _failureMapper.sanitizeUri(uri),
      },
    );
    unawaited(
      _dispatch(
        binding: binding,
        headers: Map.of(headers),
        body: body,
        session: session,
        replayBody: replayBody,
        idempotencyKey: idempotencyKey,
        onProgress: onProgress,
        attachedSignals: attachedSignals,
      ),
    );
    return binding.future;
  }

  /// Cancels all active requests and closes an internally owned [Dio] instance.
  void close({bool force = false}) {
    if (_closed) return;
    _closed = true;
    final reason = _scope != null && !_scope.isOpen
        ? 'owner_closed'
        : 'client_closed';
    for (final binding in _activeBindings.toList(growable: false)) {
      binding.cancel(reason);
    }
    if (_ownsDio) {
      _dio.close(force: force);
    }
  }

  VfFailure? _checkPreConditions(
    String method,
    Uri uri,
    VfCancellationSignal? requestCancellation,
  ) {
    if (_scope != null && !_scope.isOpen) {
      return _failureMapper.scopeClosed(
        method: method,
        uri: uri,
        reason: 'owner_closed',
        scopeId: _scope.id,
      );
    }
    if (_closed) {
      return _failureMapper.scopeClosed(
        method: method,
        uri: uri,
        reason: 'client_closed',
        scopeId: _scope?.id,
      );
    }
    if (_scope?.cancellation.isCancelled == true ||
        _ownerCancellation?.isCancelled == true) {
      return _failureMapper.cancelled(
        method: method,
        uri: uri,
        reason: 'owner_cancelled',
        scopeId: _scope?.id,
      );
    }
    if (requestCancellation?.isCancelled == true) {
      return _failureMapper.cancelled(
        method: method,
        uri: uri,
        reason: 'request_cancelled',
        scopeId: _scope?.id,
      );
    }
    return null;
  }

  void _watchSignal(
    VfCancellationSignal? signal,
    VfHttpRequestBinding binding,
    List<VfCancellationSignal> attachedSignals, {
    required bool isOwner,
  }) {
    if (signal == null) return;
    attachedSignals.add(signal);
    var bindings = _signalBindings[signal];
    if (bindings == null) {
      bindings = <VfHttpRequestBinding>{};
      _signalBindings[signal] = bindings;
      final reference = WeakReference<Set<VfHttpRequestBinding>>(bindings);
      unawaited(
        signal.cancelled.then((_) {
          final targets = reference.target?.toList(growable: false);
          if (targets == null) return;
          final reason = isOwner
              ? (_scope != null && !_scope.isOpen
                    ? 'owner_closed'
                    : 'owner_cancelled')
              : 'request_cancelled';
          for (final target in targets) {
            target.cancel(reason);
          }
        }),
      );
    }
    bindings.add(binding);
  }

  Future<void> _dispatch({
    required VfHttpRequestBinding binding,
    required Map<String, String> headers,
    required Object? body,
    required VfSessionHttpRefresh? session,
    required Object? Function()? replayBody,
    required String? idempotencyKey,
    required void Function(VfTransferProgress)? onProgress,
    required List<VfCancellationSignal> attachedSignals,
  }) async {
    bool active() {
      if (session?.owner.isOpen == false) binding.cancel('session_retired');
      if (attachedSignals.any((signal) => signal.isCancelled)) {
        binding.cancel('request_cancelled');
      }
      return !binding.isSettled;
    }

    int? receivedStatusCode;
    try {
      var credential = await session?.read();
      if (!active()) return;
      if (session != null && credential == null) {
        _failBinding(binding, _sessionFailure('http_auth_unavailable'));
        return;
      }
      final policy = session == null ? null : _authPolicy;
      for (var attempt = 1; attempt <= 2; attempt++) {
        final attemptBody = attempt == 1 || body == null
            ? body
            : replayBody?.call();
        if (!active()) return;
        final counts = <VfTransferDirection, int>{};
        void progress(VfTransferDirection direction, int count, int total) {
          if (onProgress == null ||
              binding.attempt != attempt ||
              !binding.isTransferring ||
              !active() ||
              count < 0 ||
              count <= (counts[direction] ?? -1)) {
            return;
          }
          counts[direction] = count;
          runZonedGuarded(
            () => onProgress((
              direction: direction,
              transferredBytes: count,
              totalBytes: total < count || total <= 0 ? null : total,
              attempt: attempt,
            )),
            (_, _) {},
          );
        }

        receivedStatusCode = null;
        final validateStatus = _dio.options.validateStatus;
        binding.startAttempt(attempt);
        final wire = await _dio.requestUri<Object?>(
          binding.uri,
          data: attemptBody,
          cancelToken: binding.cancelToken,
          options: Options(
            method: binding.method,
            headers: {...headers, 'idempotency-key': ?idempotencyKey},
            followRedirects: session == null ? null : false,
            maxRedirects: session == null ? null : 0,
            extra: {
              if (credential != null)
                VfAudienceAdapter.revisionMarker: credential.revision,
            },
            validateStatus: (status) {
              final accepted = session == null
                  ? validateStatus(status)
                  : status != null &&
                        ((status >= 200 && status < 300) || status == 401);
              // Dio calls this after reading headers and before decoding.
              receivedStatusCode = status;
              return accepted;
            },
          ),
          onSendProgress:
              session != null && _audienceAdapter?.observesUpload == false
              ? null
              : (count, total) =>
                    progress(VfTransferDirection.upload, count, total),
          onReceiveProgress: (count, total) =>
              progress(VfTransferDirection.download, count, total),
        );
        if (!active()) return;
        binding.finishAttempt();
        if (policy != null && wire.statusCode == 401) {
          final rejection = policy.classify(_projectResponse(wire, 401));
          if (rejection == VfHttpAuthRejection.rejectedBeforeExecution) {
            binding.certifyRejectedBeforeExecution();
          }
          final replayable =
              (body == null || replayBody != null) &&
              (const {'GET', 'HEAD', 'OPTIONS'}.contains(binding.method) ||
                  rejection == VfHttpAuthRejection.rejectedBeforeExecution ||
                  (idempotencyKey != null && policy.serverSupportsIdempotency));
          if (rejection != VfHttpAuthRejection.none && attempt == 1) {
            final replacement = await session!.afterRejection(
              credential!.revision,
              stillWaiting: active,
            );
            if (!active()) return;
            if (replayable && replacement != null) {
              credential = replacement;
              continue;
            }
          }
          _failBinding(
            binding,
            _failureMapper.badResponse(
              method: binding.method,
              uri: binding.uri,
              statusCode: 401,
              scopeId: _scope?.id,
            ),
          );
          return;
        }
        if (session != null) {
          final current = await session.read();
          if (!active()) return;
          if (current?.revision != credential?.revision) {
            binding.cancel('credential_changed');
            return;
          }
        }
        _handleResponse(binding, wire);
        return;
      }
    } catch (error, stack) {
      if (active()) {
        _handleError(binding, error, stack, receivedStatusCode);
      }
    }
  }

  void _handleResponse(
    VfHttpRequestBinding binding,
    Response<Object?> response,
  ) {
    if (binding.isSettled) return;
    final statusCode = response.statusCode;
    if (statusCode == null) {
      final failure = _failureMapper.badResponse(
        method: binding.method,
        uri: binding.uri,
        scopeId: _scope?.id,
      );
      _recordFailure(binding, failure);
      binding.completeError(failure);
      return;
    }
    if (binding.complete(_projectResponse(response, statusCode))) {
      _record(
        operation: 'http_request_completed',
        severity: 'debug',
        data: {
          'requestId': binding.requestId,
          'method': binding.method,
          'target': _failureMapper.sanitizeUri(binding.uri),
          'statusCode': statusCode,
          'durationMs': binding.elapsedMilliseconds,
        },
      );
    }
  }

  static VfHttpResponse _projectResponse(
    Response<Object?> response,
    int status,
  ) => (
    statusCode: status,
    data: response.data,
    headers: Map.unmodifiable({
      for (final entry in response.headers.map.entries)
        entry.key: List<String>.unmodifiable(entry.value),
    }),
  );

  static VfFailure _sessionFailure(String code) => VfFailure(
    code: code,
    operation: VfHttpFailureMapper.requestOperation,
    message: 'Authenticated HTTP request could not proceed.',
  );

  void _handleError(
    VfHttpRequestBinding binding,
    Object error,
    StackTrace stackTrace,
    int? receivedStatusCode,
  ) {
    if (binding.isSettled) return;
    final failure = _failureMapper.mapError(
      error,
      method: binding.method,
      uri: binding.uri,
      scopeId: _scope?.id,
      receivedStatusCode: receivedStatusCode,
    );
    _failBinding(binding, failure, stackTrace);
  }

  void _failBinding(
    VfHttpRequestBinding binding,
    VfFailure failure, [
    StackTrace? stackTrace,
  ]) {
    _recordFailure(binding, failure);
    binding.completeError(failure, stackTrace);
  }

  void _recordFailure(VfHttpRequestBinding binding, VfFailure failure) {
    final statusCode = failure.context['statusCode'];
    final dioType = failure.context['dioType'];
    _record(
      operation: 'http_request_failed',
      severity: 'error',
      data: {
        'requestId': binding.requestId,
        'method': binding.method,
        'target': failure.context['target'],
        'errorCode': failure.code,
        'durationMs': binding.elapsedMilliseconds,
        if (statusCode is int) 'statusCode': statusCode,
        if (dioType is String) 'dioType': dioType,
      },
    );
  }

  void _record({
    required String operation,
    required String severity,
    required Map<String, Object?> data,
  }) {
    final observer = _diagnostics;
    if (observer == null) return;
    runZonedGuarded(
      () => observer.record(
        category: 'http',
        severity: severity,
        operation: operation,
        scopeId: _scope?.id,
        moduleId: _moduleId,
        data: Map<String, Object?>.unmodifiable(data),
      ),
      (_, _) {},
    );
  }
}
