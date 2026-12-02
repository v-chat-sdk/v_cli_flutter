import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

/// Creates an explicit inherited value override registration for test scopes.
VfRegistration<T> vfOverrideValue<T extends Object>(
  VfKey<T> key,
  T value, {
  VfResourceDisposer<T>? dispose,
  VfOwnership ownership = VfOwnership.external,
}) => VfRegistration<T>.value(
  key,
  value,
  dispose: dispose,
  ownership: ownership,
  overrideInherited: true,
);

/// Creates an explicit inherited singleton override registration for test scopes.
VfRegistration<T> vfOverrideSingleton<T extends Object>(
  VfKey<T> key,
  VfCreate<T> create, {
  VfResourceDisposer<T>? dispose,
}) => VfRegistration<T>.singleton(
  key,
  create,
  dispose: dispose,
  overrideInherited: true,
);

/// Creates an explicit inherited factory override registration for test scopes.
VfRegistration<T> vfOverrideFactory<T extends Object>(
  VfKey<T> key,
  VfCreate<T> create, {
  VfResourceDisposer<T>? dispose,
  VfOwnership ownership = VfOwnership.scope,
}) => VfRegistration<T>.factory(
  key,
  create,
  dispose: dispose,
  ownership: ownership,
  overrideInherited: true,
);

/// An isolated test runtime with optional explicit override scope and cleanup.
final class VfTestRuntime {
  VfTestRuntime._(this.runtime, this.scope);

  final VfRuntime runtime;

  /// Active entry scope for the test (root or its explicit override child).
  final VfScope scope;

  VfScope get root => runtime.root;
  bool get isOpen => scope.isOpen;

  /// Starts an independent [VfRuntime] with optional explicit child [overrides].
  static Future<VfTestRuntime> start({
    Iterable<VfRegistration<Object>> registrations = const [],
    Iterable<VfRegistration<Object>> overrides = const [],
    Iterable<VfModule> modules = const [],
    Set<String> disabledModules = const {},
    String? target,
    VfDiagnosticWriter? diagnostics,
    int? snapshotLimit,
  }) async {
    final overrideList = overrides.toList(growable: false);
    final runtime = await VfRuntime.start(
      registrations: registrations,
      modules: modules,
      disabledModules: disabledModules,
      target: target,
      diagnostics: diagnostics,
      snapshotLimit: snapshotLimit,
    );
    if (overrideList.isEmpty) {
      return VfTestRuntime._(runtime, runtime.root);
    }
    try {
      final overrideScope = runtime.root.openChild(registrations: overrideList);
      return VfTestRuntime._(runtime, overrideScope);
    } catch (_) {
      await runtime.close();
      rethrow;
    }
  }

  /// Runs [body] inside an isolated runtime and always closes it afterward.
  static Future<R> run<R>(
    Future<R> Function(VfTestRuntime runtime) body, {
    Iterable<VfRegistration<Object>> registrations = const [],
    Iterable<VfRegistration<Object>> overrides = const [],
    Iterable<VfModule> modules = const [],
    Set<String> disabledModules = const {},
    String? target,
    VfDiagnosticWriter? diagnostics,
    int? snapshotLimit,
  }) async {
    final testRuntime = await start(
      registrations: registrations,
      overrides: overrides,
      modules: modules,
      disabledModules: disabledModules,
      target: target,
      diagnostics: diagnostics,
      snapshotLimit: snapshotLimit,
    );
    try {
      return await body(testRuntime);
    } finally {
      await testRuntime.close();
    }
  }

  /// Opens a child scope under [scope].
  VfScope openChild({
    Iterable<VfRegistration<Object>> registrations = const [],
  }) => scope.openChild(registrations: registrations);

  /// Resolves [key] from [scope].
  Future<T> resolve<T extends Object>(
    VfKey<T> key, {
    VfCancellationSignal? cancellation,
  }) => scope.resolve<T>(key, cancellation: cancellation);

  /// Captures a snapshot of [scope].
  VfScopeSnapshot snapshot() => scope.snapshot();

  /// Closes the underlying [runtime] and its entire scope tree.
  Future<void> close() => runtime.close();
}
