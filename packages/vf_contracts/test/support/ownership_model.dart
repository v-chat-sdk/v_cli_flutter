import 'dart:async';

enum Ownership { managed, caller, external }

enum LateOutcome {
  disposed,
  externalResult,
  initializationFailed,
  cleanupFailed,
}

typedef Waiter = ({Future<String> result, void Function() cancel});
typedef Disposer = FutureOr<void> Function(String value);
typedef LateObserver = void Function(LateOutcome outcome, Object? error);
typedef SharedFactory = Future<String> Function(
  Future<String> Function(String key) resolve,
);

typedef _SharedDefinition = ({SharedFactory create, Disposer dispose});
typedef _OwnedResource = ({
  FutureOr<void> Function() dispose,
  Set<String> dependencies,
});

/// Test-only model for RFCs 0001 and 0005, using names as fixture identities.
class OwnershipModel {
  OwnershipModel(this.name, {this._observeLate}) : _parent = null;

  OwnershipModel._child(this.name, OwnershipModel parent)
    : _observeLate = parent._observeLate,
      _parent = parent;

  final String name;
  final LateObserver? _observeLate;
  final OwnershipModel? _parent;
  final _children = <OwnershipModel>[];
  final _waiters = <Completer<String>>{};
  final _owned = <String, _OwnedResource>{};
  final _definitions = <String, _SharedDefinition>{};
  final _sharedResults = <String, Future<String>>{};
  final _dependencies = <String, Set<String>>{};
  static final _disposerZoneKey = Object();
  Completer<List<Object>>? _closing;
  bool _cleanupStarted = false;

  OwnershipModel child(String name) {
    _requireOpen();
    final child = OwnershipModel._child(name, this);
    _children.add(child);
    return child;
  }

  Waiter acquire(
    Future<String> Function() start, {
    required Disposer dispose,
    Ownership ownership = Ownership.managed,
    Set<String> dependencies = const {},
  }) {
    _requireOpen();
    final result = Completer<String>();
    final waiter = _registerWaiter(result);
    unawaited(
      _acquire(
        result,
        start,
        dispose: dispose,
        ownership: ownership,
        dependencies: Set.of(dependencies),
      ),
    );
    return waiter;
  }

  void defineShared(
    String key,
    SharedFactory create, {
    required Disposer dispose,
  }) {
    _requireOpen();
    _definitions[key] = (create: create, dispose: dispose);
  }

  Waiter shared(String key) {
    _requireOpen();
    final owner = _sharedOwner(key);
    final result = Completer<String>();
    final waiter = _registerWaiter(result);
    unawaited(_deliverShared(result, owner._sharedValue(key)));
    return waiter;
  }

  Future<List<Object>> close() {
    final disposing =
        Zone.current[_disposerZoneKey] as bool Function(OwnershipModel)?;
    if (disposing?.call(this) ?? false) {
      return Future.error(StateError('close would await its own disposer'));
    }
    _fenceSubtree();
    return _startCleanup();
  }

  void _requireOpen() {
    if (_closing != null) throw StateError('scope closed');
  }

  Waiter _registerWaiter(Completer<String> result) {
    _waiters.add(result);
    return (result: result.future, cancel: () => _cancel(result));
  }

  void _cancel(Completer<String> result) {
    if (_waiters.remove(result)) {
      result.completeError(StateError('waiter cancelled'));
    }
  }

  Future<void> _deliverShared(
    Completer<String> waiter,
    Future<String> shared,
  ) async {
    try {
      final value = await shared;
      if (_waiters.remove(waiter)) waiter.complete(value);
    } catch (error, stack) {
      if (_waiters.remove(waiter)) waiter.completeError(error, stack);
    }
  }

  Future<void> _acquire(
    Completer<String> result,
    Future<String> Function() start, {
    required Disposer dispose,
    required Ownership ownership,
    required Set<String> dependencies,
    String? key,
  }) async {
    final String value;
    try {
      value = await start();
    } catch (error, stack) {
      if (_waiters.remove(result)) {
        result.completeError(error, stack);
      } else {
        _reportLate(LateOutcome.initializationFailed, error);
      }
      return;
    }

    if (_waiters.remove(result)) {
      if (ownership == Ownership.managed) {
        _owned[key ?? value] = (
          dispose: () => dispose(value),
          dependencies: dependencies,
        );
      }
      result.complete(value);
    } else if (ownership == Ownership.external) {
      _reportLate(LateOutcome.externalResult);
    } else {
      try {
        await dispose(value);
        _reportLate(LateOutcome.disposed);
      } catch (error) {
        _reportLate(LateOutcome.cleanupFailed, error);
      }
    }
  }

  void _reportLate(LateOutcome event, [Object? error]) {
    try {
      _observeLate?.call(event, error);
    } catch (_) {
      // A failed observer cannot affect resource ownership or close.
    }
  }

  OwnershipModel _sharedOwner(String key) {
    if (_definitions.containsKey(key)) return this;
    return _parent?._sharedOwner(key) ??
        (throw StateError('missing shared resource: $key'));
  }

  Future<String> _sharedValue(String key) {
    final existing = _sharedResults[key];
    if (existing != null) return existing;
    final definition = _definitions[key]!;
    final result = Completer<String>();
    final dependencies = _dependencies[key] = <String>{};
    // Publish the owner work before the factory can make a nested lookup.
    _sharedResults[key] = result.future;
    _waiters.add(result);
    unawaited(
      _acquire(
        result,
        () async {
          try {
            return await definition.create((dependency) {
              _requireOpen();
              final owner = _sharedOwner(dependency);
              if (!identical(owner, this)) {
                return owner._sharedValue(dependency);
              }
              final cycle = _pathTo(dependency, key);
              if (cycle != null) {
                final path = [key, ...cycle].join(' -> ');
                return Future.error(
                  StateError('dependency cycle in $name: $path'),
                );
              }
              dependencies.add(dependency);
              return _sharedValue(dependency);
            });
          } catch (_) {
            // Evict the failed lookup so the next lookup can retry.
            final _ = _sharedResults.remove(key);
            rethrow;
          } finally {
            _dependencies.remove(key);
          }
        },
        dispose: definition.dispose,
        ownership: Ownership.managed,
        dependencies: dependencies,
        key: key,
      ),
    );
    return result.future;
  }

  List<String>? _pathTo(String from, String target) {
    if (from == target) return [from];
    for (final dependency in _dependencies[from] ?? const <String>{}) {
      final suffix = _pathTo(dependency, target);
      if (suffix != null) return [from, ...suffix];
    }
    return null;
  }

  void _fenceSubtree() {
    if (_closing != null) return;
    _closing = Completer<List<Object>>();
    for (final waiter in _waiters.toList()) {
      _cancel(waiter);
    }
    for (final child in _children) {
      child._fenceSubtree();
    }
  }

  Future<List<Object>> _startCleanup() {
    final closing = _closing!;
    if (!_cleanupStarted) {
      _cleanupStarted = true;
      closing.complete(_cleanup());
    }
    return closing.future;
  }

  Future<List<Object>> _cleanup() async {
    final errors = <Object>[];
    for (final child in _children.reversed.toList()) {
      errors.addAll(await child._startCleanup());
    }
    while (_owned.isNotEmpty) {
      // Of the resources without live dependents, pick the newest acquisition.
      final key = _owned.keys.lastWhere(
        (key) =>
            _owned.values.every((other) => !other.dependencies.contains(key)),
      );
      final resource = _owned.remove(key)!;
      var disposing = true;
      try {
        await runZoned(
          resource.dispose,
          zoneValues: {
            _disposerZoneKey: (OwnershipModel scope) =>
                disposing && _isWithin(scope),
          },
        );
      } catch (error) {
        errors.add(error);
      } finally {
        disposing = false;
      }
    }
    _parent?._children.remove(this);
    _sharedResults.clear();
    _definitions.clear();
    return List.unmodifiable(errors);
  }

  bool _isWithin(OwnershipModel scope) =>
      identical(this, scope) || (_parent?._isWithin(scope) ?? false);
}
