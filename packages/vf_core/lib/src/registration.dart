part of '../vf_core.dart';

typedef VfCreate<T extends Object> = FutureOr<T> Function(VfResolution context);

/// Creates a value using only synchronous dependency and ownership operations.
typedef VfSyncCreate<T extends Object> = T Function(VfSyncResolution context);

/// A cleanup callback for an acquisition that can roll back synchronously.
typedef VfSyncDisposer<T extends Object> = void Function(T value);

/// A declaration installed once when a scope opens.
final class VfRegistration<T extends Object> {
  const VfRegistration.singleton(
    this.key,
    VfCreate<T> create, {
    this.dispose,
    this.bindingId,
    this.overrideInherited = false,
    this.modulePrivate = false,
  }) : activation = VfActivationKind.lazyAsync,
       prerequisites = const {},
       _exactKeyType = false,
       _syncCreate = null,
       _syncDispose = null,
       _create = create,
       _value = null,
       _factory = false,
       ownership = VfOwnership.scope;

  const VfRegistration.factory(
    this.key,
    VfCreate<T> create, {
    this.dispose,
    this.bindingId,
    this.ownership = VfOwnership.scope,
    this.overrideInherited = false,
    this.modulePrivate = false,
  }) : activation = VfActivationKind.lazyAsync,
       prerequisites = const {},
       _exactKeyType = false,
       _syncCreate = null,
       _syncDispose = null,
       _create = create,
       _value = null,
       _factory = true;

  const VfRegistration.value(
    this.key,
    T value, {
    this.dispose,
    this.bindingId,
    this.ownership = VfOwnership.external,
    this.overrideInherited = false,
    this.modulePrivate = false,
  }) : activation = VfActivationKind.value,
       prerequisites = const {},
       _exactKeyType = false,
       _syncCreate = null,
       _syncDispose = null,
       _value = value,
       _create = null,
       _factory = false;

  /// One synchronous instance owned by the declaring scope.
  ///
  /// In a heterogeneous list, spell out the type parameter to match [key].
  /// Each declared prerequisite must be visible and synchronous when bound.
  const VfRegistration.lazy(
    this.key,
    VfSyncCreate<T> create, {
    VfSyncDisposer<T>? dispose,
    this.bindingId,
    this.prerequisites = const {},
    this.overrideInherited = false,
    this.modulePrivate = false,
  }) : activation = VfActivationKind.lazy,
       _exactKeyType = true,
       _syncCreate = create,
       _syncDispose = dispose,
       dispose = dispose,
       _create = null,
       _value = null,
       _factory = false,
       ownership = VfOwnership.scope;

  /// One asynchronous instance owned by the declaring scope.
  ///
  /// In a heterogeneous list, spell out the type parameter to match [key].
  const VfRegistration.lazyAsync(
    this.key,
    Future<T> Function(VfResolution context) create, {
    this.dispose,
    this.bindingId,
    this.prerequisites = const {},
    this.overrideInherited = false,
    this.modulePrivate = false,
  }) : activation = VfActivationKind.lazyAsync,
       _exactKeyType = true,
       _syncCreate = null,
       _syncDispose = null,
       _create = create,
       _value = null,
       _factory = false,
       ownership = VfOwnership.scope;

  final VfKey<T> key;
  Type get _registeredType => T;

  /// Stable ID used by a provider's inert descriptor projection.
  final String? bindingId;
  final VfActivationKind activation;
  final Set<VfKey<Object>> prerequisites;
  final VfResourceDisposer<T>? dispose;
  final VfOwnership ownership;
  final bool overrideInherited;
  final bool modulePrivate;
  final VfCreate<T>? _create;
  final VfSyncCreate<T>? _syncCreate;
  final VfSyncDisposer<T>? _syncDispose;

  bool get _hasAsyncDisposer => _syncDispose is Future<void> Function(T);
  bool get _hasDisposer => dispose != null;

  VfResourceDisposer<Object>? _syncDisposer(VfScope scope) {
    final callback = _syncDispose;
    return callback == null
        ? null
        : (Object value) => _runSyncDisposer(scope, callback, value as T);
  }

  final T? _value;
  final bool _factory;
  final bool _exactKeyType;

  Future<({Object value})> _createAsyncValue(VfResolution context) async {
    final T value = await _create!(context);
    return (value: value);
  }

  // Dart checks a covariant function getter before returning it. Erase the
  // disposer inside its original type so the wrapper remains safe to invoke.
  VfResourceDisposer<Object>? get _disposer {
    final callback = dispose;
    return callback == null ? null : (Object value) => callback(value as T);
  }
}

typedef _Binding = ({
  String id,
  VfRegistration<Object> definition,
  VfScope owner,
  String? moduleId,
  String? inheritedBindingId,
});

typedef _ResolutionValue = ({Object value, Set<_OwnedResource> resources});
