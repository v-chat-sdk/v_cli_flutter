import 'dart:async';

import 'package:dio/dio.dart';
import 'package:vf_contracts/vf_contracts.dart';

import 'http_failure_mapper.dart';

/// Tracks one bound HTTP request, its cancellation fence, and late-result suppression.
final class VfHttpRequestBinding {
  VfHttpRequestBinding({
    required this.requestId,
    required this.method,
    required this.uri,
    required this.failureMapper,
    required this._onSettled,
    required this._onCancelled,
    this.scopeId,
  }) : _stopwatch = Stopwatch()..start();

  final String requestId;
  final String method;
  final Uri uri;
  final String? scopeId;
  final VfHttpFailureMapper failureMapper;
  final void Function(VfHttpRequestBinding binding) _onSettled;
  final void Function(
    VfHttpRequestBinding binding,
    String reason,
    int durationMs,
  )
  _onCancelled;
  final Stopwatch _stopwatch;
  final CancelToken cancelToken = CancelToken();
  final Completer<VfHttpResponse> _completer = Completer<VfHttpResponse>();

  bool _settled = false;
  int _attempt = 0;
  bool _transferring = false;
  VfHttpDeliveryCertainty _certainty =
      VfHttpDeliveryCertainty.definitelyNotSent;

  /// The caller-visible response future guarded against late completion.
  Future<VfHttpResponse> get future => _completer.future;

  /// Whether this binding has already settled with a response, error, or cancellation.
  bool get isSettled => _settled;
  int get attempt => _attempt;
  bool get isTransferring => _transferring && !_settled;

  void startAttempt(int attempt) {
    _attempt = attempt;
    _transferring = true;
    _certainty = VfHttpDeliveryCertainty.potentiallyDelivered;
  }

  void finishAttempt() => _transferring = false;

  void certifyRejectedBeforeExecution() {
    _certainty = VfHttpDeliveryCertainty.rejectedBeforeExecution;
  }

  VfFailure _withCertainty(VfFailure failure) => VfFailure(
    code: failure.code,
    operation: failure.operation,
    message: failure.message,
    context: Map.unmodifiable({
      ...failure.context,
      if (_attempt > 0) 'attempt': _attempt,
      'deliveryCertainty': _certainty.name,
    }),
  );

  /// Elapsed duration in milliseconds since the request started.
  int get elapsedMilliseconds => _stopwatch.elapsedMilliseconds;

  /// Completes the bound request if it has not already been cancelled or settled.
  bool complete(VfHttpResponse response) {
    if (_settled) return false;
    _markSettled();
    _completer.complete(response);
    return true;
  }

  /// Fails the bound request if it has not already been cancelled or settled.
  bool completeError(VfFailure failure, [StackTrace? stackTrace]) {
    if (_settled) return false;
    _markSettled();
    _completer.completeError(_withCertainty(failure), stackTrace);
    return true;
  }

  /// Cancels the Dio token and settles the caller future immediately with a typed failure.
  bool cancel(String reason) {
    if (_settled) return false;
    _markSettled();
    if (!cancelToken.isCancelled) {
      cancelToken.cancel(reason);
    }
    final failure = failureMapper.cancelled(
      method: method,
      uri: uri,
      reason: reason,
      scopeId: scopeId,
    );
    _onCancelled(this, reason, _stopwatch.elapsedMilliseconds);
    _completer.completeError(_withCertainty(failure));
    return true;
  }

  void _markSettled() {
    _settled = true;
    _stopwatch.stop();
    _onSettled(this);
  }
}
