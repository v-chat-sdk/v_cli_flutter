part of '../vf_core.dart';

final class _OwnedResource {
  _OwnedResource(this._scope, Object value, this._disposer, this._dependencies)
    : _value = value,
      _sequence = _scope._runtime._nextIdentity + 1,
      id = _scope._runtime._id('resource');

  final VfScope _scope;
  final String id;
  final int _sequence;
  final Set<_OwnedResource> _dependencies;
  VfResourceDisposer<Object>? _disposer;
  Object? _value;
  bool _inDisposer = false;
  Future<VfFailure?>? _cleanup;

  void _release({bool callerHandoff = false}) {
    final value = _value!;
    final runtime = _scope._runtime;
    runtime._liveClaims.remove(value);
    if (callerHandoff) runtime._rememberClaim(value, needsDisposal: false);
    _value = null;
    _disposer = null;
    _dependencies.clear();
  }

  Future<VfFailure?> _dispose() {
    final existing = _cleanup;
    if (existing != null) return existing;

    final completion = Completer<VfFailure?>();
    _cleanup = completion.future;
    final runtime = _scope._runtime;
    final enclosing =
        Zone.current[runtime._disposerZoneKey] as List<_OwnedResource>?;
    _inDisposer = true;
    unawaited(
      runZoned(
        () async {
          VfFailure? failure;
          try {
            await _disposer!(_value!);
          } catch (cause) {
            failure = runtime._failure(
              'disposal_failed',
              'dispose',
              'A disposer failed. Remaining eligible resources were still processed.',
              {
                'scopeId': _scope.id,
                'resourceId': id,
                if (cause is VfFailure && runtime._failures[cause] == true)
                  'causeCode': cause.code,
              },
            );
          } finally {
            _inDisposer = false;
            _release();
            _scope._resources.remove(this);
            _scope._disposals++;
            if (failure != null) {
              _scope._disposalFailures++;
              runtime._record(
                'disposal_failed',
                scope: _scope,
                error: true,
                data: failure.context,
              );
            }
            completion.complete(failure);
          }
        },
        zoneValues: {
          runtime._disposerZoneKey: [...?enclosing, this],
        },
      ),
    );
    return _cleanup!;
  }
}

Future<List<VfFailure>> _disposeResources(
  Iterable<_OwnedResource> resources,
) async {
  final byAcquisition = resources.toList()
    ..sort((left, right) => left._sequence.compareTo(right._sequence));
  final remaining = byAcquisition.toSet();
  final failures = <VfFailure>[];
  while (remaining.isNotEmpty) {
    final dependedOn = {
      for (final resource in remaining)
        ...resource._dependencies.where(remaining.contains),
    };
    final resource = remaining.lastWhere((item) => !dependedOn.contains(item));
    final failure = await resource._dispose();
    remaining.remove(resource);
    if (failure != null) failures.add(failure);
  }
  return failures;
}

List<Map<String, Object?>> _cleanupContexts(Iterable<VfFailure> failures) =>
    List.unmodifiable(
      failures.map(
        (failure) => Map<String, Object?>.unmodifiable({
          'code': failure.code,
          ...failure.context,
        }),
      ),
    );
