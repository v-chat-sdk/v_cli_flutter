import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

/// Asserts that [scope] is currently open.
void assertScopeOpen(VfScope scope, {String? reason}) {
  final snapshot = scope.snapshot();
  if (!scope.isOpen || snapshot.state != 'open') {
    throw AssertionError(
      _withReason(
        'Expected scope ${scope.id} to be open, but state was ${snapshot.state}.',
        reason,
      ),
    );
  }
}

/// Asserts that [scope] is closed.
void assertScopeClosed(VfScope scope, {String? reason}) {
  final snapshot = scope.snapshot();
  if (scope.isOpen || snapshot.state != 'closed') {
    throw AssertionError(
      _withReason(
        'Expected scope ${scope.id} to be closed, but state was ${snapshot.state}.',
        reason,
      ),
    );
  }
}

/// Asserts that [scope] has no leaked resources, pending work, or cleanup errors.
void assertScopeClean(
  VfScope scope, {
  bool requireClosed = true,
  String? reason,
}) {
  final snapshot = scope.snapshot();
  final issues = <String>[
    if (requireClosed && (scope.isOpen || snapshot.state != 'closed'))
      'state=${snapshot.state} (expected closed)',
    if (snapshot.activeResourceCount != 0)
      'activeResourceCount=${snapshot.activeResourceCount}',
    if (snapshot.pendingCreations != 0)
      'pendingCreations=${snapshot.pendingCreations}',
    if (snapshot.disposalFailures != 0)
      'disposalFailures=${snapshot.disposalFailures}',
  ];
  if (issues.isNotEmpty) {
    throw AssertionError(
      _withReason(
        'Scope ${scope.id} is not clean: ${issues.join(', ')}.',
        reason,
      ),
    );
  }
}

/// Asserts that [scope] currently tracks [expected] active owned resources.
void assertScopeActiveResources(
  VfScope scope, {
  required int expected,
  String? reason,
}) {
  final actual = scope.snapshot().activeResourceCount;
  if (actual != expected) {
    throw AssertionError(
      _withReason(
        'Expected scope ${scope.id} to have $expected active resources, got $actual.',
        reason,
      ),
    );
  }
}

/// Asserts that [scope] recorded [expected] completed resource disposals.
void assertScopeDisposals(
  VfScope scope, {
  required int expected,
  String? reason,
}) {
  final actual = scope.snapshot().disposals;
  if (actual != expected) {
    throw AssertionError(
      _withReason(
        'Expected scope ${scope.id} to record $expected disposals, got $actual.',
        reason,
      ),
    );
  }
}

/// Runs [action] and asserts that it throws a matching [VfFailure].
Future<VfFailure> expectVfFailure(
  Future<Object?> Function() action, {
  String? code,
  String? operation,
  String? reason,
}) async {
  try {
    await action();
  } on VfFailure catch (failure) {
    if (code != null && failure.code != code) {
      throw AssertionError(
        _withReason(
          'Expected VfFailure code "$code", got "${failure.code}" ($failure).',
          reason,
        ),
      );
    }
    if (operation != null && failure.operation != operation) {
      throw AssertionError(
        _withReason(
          'Expected VfFailure operation "$operation", got "${failure.operation}" ($failure).',
          reason,
        ),
      );
    }
    return failure;
  } catch (error) {
    throw AssertionError(
      _withReason(
        'Expected VfFailure, but threw ${error.runtimeType}: $error.',
        reason,
      ),
    );
  }
  throw AssertionError(
    _withReason('Expected VfFailure, but action completed normally.', reason),
  );
}

/// Asserts that resolving [key] from closed [scope] fails with `scope_closed`.
Future<VfFailure> assertScopeRejectsAfterClose<T extends Object>(
  VfScope scope,
  VfKey<T> key, {
  String? reason,
}) {
  assertScopeClosed(scope, reason: reason);
  return expectVfFailure(
    () => scope.resolve<T>(key),
    code: 'scope_closed',
    operation: 'resolve',
    reason: reason,
  );
}

String _withReason(String message, String? reason) =>
    reason == null ? message : '$message ($reason)';
