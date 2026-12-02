import 'dart:async';
import 'dart:math';

/// An opaque operation reference shared by explicitly nested async work.
final class VfOperationContext {
  VfOperationContext._(
    this.traceId,
    this.operationId,
    this.parentOperationId,
    this.testRunId,
    this.testCaseId,
  );

  static final _zoneKey = Object();
  static final _random = Random.secure();

  static VfOperationContext? get current =>
      Zone.current[_zoneKey] as VfOperationContext?;

  factory VfOperationContext.start({
    VfOperationContext? parent,
    String? testRunId,
    String? testCaseId,
  }) => VfOperationContext._(
    parent?.traceId ?? _newId(),
    _newId(),
    parent?.operationId,
    parent?.testRunId ?? testRunId,
    parent?.testCaseId ?? testCaseId,
  );

  final String traceId;
  final String operationId;
  final String? parentOperationId;
  final String? testRunId;
  final String? testCaseId;

  T run<T>(T Function() action) =>
      runZoned(action, zoneValues: {_zoneKey: this});

  static String _newId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
