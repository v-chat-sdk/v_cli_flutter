import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_testing/vf_testing.dart';

void main() {
  test(
    'navigation conformance suite accepts a compliant fake VfRouter',
    () async {
      var disposedCount = 0;
      final suite = VfNavigationConformanceSuite(
        createRouter: _FakeVfRouter.new,
        disposeRouter: (router) async {
          disposedCount++;
          await (router as _FakeVfRouter).dispose();
        },
      );

      final report = await suite.run();
      expect(
        report.passed,
        isTrue,
        reason: report.failures
            .map((f) => '${f.name}: ${f.message}')
            .join('\n'),
      );
      expect(report.results, hasLength(suite.cases.length));
      expect(report.failures, isEmpty);
      expect(disposedCount, suite.cases.length);
      await suite.verify();
    },
  );

  test(
    'same navigation conformance suite rejects an invalid VfRouter adapter',
    () async {
      var disposedCount = 0;
      final suite = VfNavigationConformanceSuite(
        createRouter: _BrokenVfRouter.new,
        disposeRouter: (router) async {
          disposedCount++;
          await (router as _BrokenVfRouter).dispose();
        },
        eventTimeout: const Duration(milliseconds: 50),
      );

      final report = await suite.run();
      expect(report.passed, isFalse);
      expect(disposedCount, suite.cases.length);
      final failedNames = report.failures.map((f) => f.name).toSet();
      expect(
        failedNames,
        containsAll(<String>{
          'repeated_push_uses_distinct_instance_ids',
          'replace_swaps_top_instance_and_removes_replaced',
          'go_replaces_stack_and_removes_prior_instances',
        }),
      );
      await expectLater(suite.verify(), throwsA(isA<AssertionError>()));
    },
  );
}

typedef _StackEntry = ({
  String instanceId,
  VfRoute route,
  Completer<Object?>? completer,
});

/// Minimal compliant in-memory fake for verifying [VfNavigationConformanceSuite].
final class _FakeVfRouter implements VfRouter {
  final StreamController<VfNavigationEvent> _events =
      StreamController<VfNavigationEvent>.broadcast();
  final List<_StackEntry> _stack = <_StackEntry>[];
  int _nextId = 0;

  @override
  VfRoute? get current => _stack.isEmpty ? null : _stack.last.route;

  @override
  Stream<VfNavigationEvent> get events => _events.stream;

  @override
  Future<T?> push<T>(VfRoute to) {
    if (_stack.isNotEmpty) {
      final previous = _stack.last;
      _emit(
        instanceId: previous.instanceId,
        route: previous.route,
        phase: VfNavigationPhase.visibilityChanged,
        visible: false,
      );
    }
    final completer = Completer<T?>();
    final entry = (
      instanceId: 'route-${++_nextId}',
      route: to,
      completer: completer,
    );
    _stack.add(entry);
    _emit(
      instanceId: entry.instanceId,
      route: to,
      phase: VfNavigationPhase.entered,
      visible: true,
    );
    return completer.future;
  }

  @override
  Future<bool> pop<T>([T? result]) async {
    if (_stack.length <= 1) return false;
    final removed = _stack.removeLast();
    _emit(
      instanceId: removed.instanceId,
      route: removed.route,
      phase: VfNavigationPhase.removed,
      visible: false,
      result: result,
    );
    final completer = removed.completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete(result);
    }
    if (_stack.isNotEmpty) {
      final top = _stack.last;
      _emit(
        instanceId: top.instanceId,
        route: top.route,
        phase: VfNavigationPhase.visibilityChanged,
        visible: true,
      );
    }
    return true;
  }

  @override
  Future<void> replace(VfRoute to) async {
    if (_stack.isNotEmpty) {
      final replaced = _stack.removeLast();
      _emit(
        instanceId: replaced.instanceId,
        route: replaced.route,
        phase: VfNavigationPhase.removed,
        visible: false,
      );
      final completer = replaced.completer;
      if (completer != null && !completer.isCompleted) {
        completer.complete(null);
      }
    }
    final entry = (
      instanceId: 'route-${++_nextId}',
      route: to,
      completer: null,
    );
    _stack.add(entry);
    _emit(
      instanceId: entry.instanceId,
      route: to,
      phase: VfNavigationPhase.entered,
      visible: true,
    );
  }

  @override
  Future<void> go(VfRoute to) async {
    while (_stack.isNotEmpty) {
      final removed = _stack.removeLast();
      _emit(
        instanceId: removed.instanceId,
        route: removed.route,
        phase: VfNavigationPhase.removed,
        visible: false,
      );
      final completer = removed.completer;
      if (completer != null && !completer.isCompleted) {
        completer.complete(null);
      }
    }
    final entry = (
      instanceId: 'route-${++_nextId}',
      route: to,
      completer: null,
    );
    _stack.add(entry);
    _emit(
      instanceId: entry.instanceId,
      route: to,
      phase: VfNavigationPhase.entered,
      visible: true,
    );
  }

  Future<void> dispose() => _events.close();

  void _emit({
    required String instanceId,
    required VfRoute route,
    required VfNavigationPhase phase,
    required bool visible,
    Object? result,
  }) {
    if (_events.isClosed) return;
    _events.add((
      instanceId: instanceId,
      route: route,
      phase: phase,
      visible: visible,
      result: result,
    ));
  }
}

/// Deliberately invalid router that reuses route names as IDs and drops removals.
final class _BrokenVfRouter implements VfRouter {
  final StreamController<VfNavigationEvent> _events =
      StreamController<VfNavigationEvent>.broadcast();
  final List<VfRoute> _stack = <VfRoute>[];

  @override
  VfRoute? get current => _stack.isEmpty ? null : _stack.last;

  @override
  Stream<VfNavigationEvent> get events => _events.stream;

  @override
  Future<T?> push<T>(VfRoute to) async {
    _stack.add(to);
    _events.add((
      instanceId: to.name ?? 'static-id',
      route: to,
      phase: VfNavigationPhase.entered,
      visible: true,
      result: null,
    ));
    return null;
  }

  @override
  Future<bool> pop<T>([T? result]) async {
    if (_stack.length <= 1) return false;
    final removed = _stack.removeLast();
    _events.add((
      instanceId: removed.name ?? 'static-id',
      route: removed,
      phase: VfNavigationPhase.removed,
      visible: false,
      result: result,
    ));
    return true;
  }

  @override
  Future<void> replace(VfRoute to) async {
    // Broken: pushes instead of replacing and omits removed event.
    _stack.add(to);
    _events.add((
      instanceId: to.name ?? 'static-id',
      route: to,
      phase: VfNavigationPhase.entered,
      visible: true,
      result: null,
    ));
  }

  @override
  Future<void> go(VfRoute to) async {
    // Broken: clears stack without emitting removed for prior instances.
    _stack
      ..clear()
      ..add(to);
    _events.add((
      instanceId: to.name ?? 'static-id',
      route: to,
      phase: VfNavigationPhase.entered,
      visible: true,
      result: null,
    ));
  }

  Future<void> dispose() => _events.close();
}
