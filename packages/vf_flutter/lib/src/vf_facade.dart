part of '../vf_flutter.dart';

/// Root access for the single explicitly initialized runtime in this isolate.
abstract final class VF {
  static bool _initializing = false;
  static VfRuntime? _defaultRuntime;

  /// Reserves the default slot and publishes it after startup completes.
  ///
  /// Mount the result with [VfApp.runtime]. Independent Flutter runtimes use
  /// [VfFlutterBootstrap.start].
  static Future<VfRuntime> initialize({
    required VfAppConfig config,
    Iterable<VfRegistration<Object>> registrations = const [],
    Iterable<VfModule> modules = const [],
    Iterable<VfModule> Function(
      VfValidatedConfig config,
      VfDiagnostics diagnostics,
      VfDiagnosticsConfig policy,
    )?
    declareModules,
    Set<String> disabledModules = const {},
    bool requireRouterMount = false,
    void Function(VfBindingBuilder)? register,
    VfDiagnosticsConfig? diagnosticsConfig,
    VfDiagnosticWriter? observer,
    Iterable<VfLogSink> logSinks = const [VfConsoleLogSink()],
    Iterable<VfEventSink> eventSinks = const [],
    VfObservabilityPolicy? observability,
  }) async {
    final current = _current;
    if (current?.root.isOpen == false) throw _closingFailure('initialize');
    if (_initializing || current != null) {
      throw const VfFailure(
        code: 'default_runtime_duplicate',
        operation: 'initialize',
        message: 'Close the default VF runtime before initializing another.',
      );
    }

    _initializing = true;
    try {
      final started = await VfFlutterBootstrap.start(
        config: config,
        registrations: registrations,
        modules: modules,
        declareModules: declareModules,
        disabledModules: disabledModules,
        requireRouterMount: requireRouterMount,
        register: register,
        diagnosticsConfig: diagnosticsConfig,
        observer: observer,
        logSinks: logSinks,
        eventSinks: eventSinks,
        observability: observability,
      );
      final ready = started.runtime;
      if (!ready.root.isOpen) {
        await ready.close();
        throw const VfFailure(
          code: 'scope_closed',
          operation: 'initialize',
          message: 'The root must stay open until startup completes.',
        );
      }
      _defaultRuntime = ready;
      unawaited(ready.root.whenClosed.then((_) => _forgetClosed(ready)));
      return ready;
    } finally {
      _initializing = false;
    }
  }

  /// The ready default runtime. Use explicit handles for other runtimes.
  static VfRuntime get runtime {
    final current = _current;
    if (current == null) {
      throw const VfFailure(
        code: 'default_runtime_not_initialized',
        operation: 'runtime',
        message: 'Await VF.initialize before using the default VF runtime.',
      );
    }
    if (!current.root.isOpen) throw _closingFailure('runtime');
    return current;
  }

  /// Resolves a synchronous binding from the default runtime's root.
  static T find<T extends Object>({VfKey<T>? key}) =>
      runtime.root.find(key ?? VfKey<T>());

  /// Resolves a sync or async binding from the default runtime's root.
  static Future<T> findAsync<T extends Object>({
    VfKey<T>? key,
    VfCancellationSignal? cancellation,
  }) async =>
      runtime.root.findAsync(key ?? VfKey<T>(), cancellation: cancellation);

  /// Checks the default root without activating a binding.
  static bool isRegistered<T extends Object>({VfKey<T>? key}) =>
      runtime.root.isRegistered(key ?? VfKey<T>());

  /// Selects the explicitly registered app target from the default root.
  ///
  /// Register [VfPresentationTarget] as a root value and mount its native
  /// host with [VfPresentationHost], or provide a replacement target.
  static VfScopedPresentation get presentation {
    final root = runtime.root;
    const key = VfKey<VfPresentationTarget>();
    if (!root.isRegistered(key)) {
      throw _presentationHostUnavailable('presentation');
    }
    return VfScopedPresentation(owner: root, target: root.find(key));
  }

  static VfModalPresentation get dialog => presentation.dialog;
  static VfModalPresentation get sheet => presentation.sheet;
  static VfSnackbarPresentation get snackbar => presentation.snackbar;

  /// Closes the published default and awaits its owned cleanup.
  ///
  /// An empty slot or an unpublished startup has no runtime to close.
  static Future<void> close() => _current?.close() ?? Future<void>.value();

  // The public close future can notify an awaiter before whenClosed listeners.
  // Recognize that settled state immediately as well as releasing it passively.
  static VfRuntime? get _current {
    final current = _defaultRuntime;
    if (current != null &&
        !current.root.isOpen &&
        current.root.snapshot().state == 'closed') {
      _forgetClosed(current);
    }
    return _defaultRuntime;
  }

  static void _forgetClosed(VfRuntime current) {
    if (identical(_defaultRuntime, current)) _defaultRuntime = null;
  }

  static VfFailure _closingFailure(String operation) => VfFailure(
    code: 'default_runtime_closing',
    operation: operation,
    message:
        'Wait for default VF runtime cleanup before using or replacing it.',
  );
}
