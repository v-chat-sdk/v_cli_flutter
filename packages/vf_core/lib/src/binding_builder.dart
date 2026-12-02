part of '../vf_core.dart';

/// Records root binding declarations during the runtime's setup callback.
final class VfBindingBuilder {
  VfBindingBuilder._(this._scope);

  final VfScope _scope;
  final _declarations = <VfRegistration<Object>>[];
  bool _open = true;

  void value<T extends Object>(
    T value, {
    VfKey<T>? key,
    VfResourceDisposer<T>? dispose,
    VfOwnership ownership = VfOwnership.external,
  }) => _add(
    VfRegistration<T>.value(
      key ?? VfKey<T>(),
      value,
      dispose: dispose,
      ownership: ownership,
    ),
  );

  void lazy<T extends Object>(
    VfSyncCreate<T> create, {
    VfKey<T>? key,
    VfSyncDisposer<T>? dispose,
    Set<VfKey<Object>> prerequisites = const {},
  }) => _add(
    VfRegistration<T>.lazy(
      key ?? VfKey<T>(),
      create,
      dispose: dispose,
      prerequisites: prerequisites,
    ),
  );

  void lazyAsync<T extends Object>(
    Future<T> Function(VfResolution context) create, {
    VfKey<T>? key,
    VfResourceDisposer<T>? dispose,
    Set<VfKey<Object>> prerequisites = const {},
  }) => _add(
    VfRegistration<T>.lazyAsync(
      key ?? VfKey<T>(),
      create,
      dispose: dispose,
      prerequisites: prerequisites,
    ),
  );

  void _add(VfRegistration<Object> registration) {
    if (!_open) {
      throw _scope._runtime._failure(
        'registration_closed',
        'register',
        'Declare root bindings during the runtime setup callback.',
        {'scopeId': _scope.id},
      );
    }
    _declarations.add(registration);
  }

  void _finish() {
    _open = false;
    _declarations.clear();
  }
}
