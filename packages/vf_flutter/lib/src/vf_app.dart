part of '../vf_flutter.dart';

/// Mounts one VF root while leaving app navigation and UI composition to Flutter.
final class VfApp extends StatefulWidget {
  /// Owns the runtime returned by [_start], including if startup finishes
  /// after this widget unmounts. Use [VfApp.runtime] for the default runtime
  /// published by [VF.initialize].
  const VfApp({
    super.key,
    required Future<VfFlutterBootstrap> Function() this._start,
    required this.builder,
    this.loading = const SizedBox.shrink(),
    this.errorBuilder,
    this.onLifecycleChanged,
  }) : _runtime = null,
       _transferOwnership = true,
       _observer = null,
       _prepare = null;

  /// Owns the started runtime and awaits [prepare] once per mount before
  /// exposing its scope, lifecycle callbacks, or app shell.
  /// A preparation failure or unmount closes the owned runtime. Use a new
  /// key to start and prepare again.
  const VfApp.prepared({
    super.key,
    required Future<VfFlutterBootstrap> Function() this._start,
    required Future<WidgetBuilder> Function(VfFlutterBootstrap) this._prepare,
    this.loading = const SizedBox.shrink(),
    this.errorBuilder,
    this.onLifecycleChanged,
  }) : _runtime = null,
       _transferOwnership = true,
       _observer = null,
       builder = _buildWithoutPreparation;

  /// Mounts a caller-supplied runtime. Opt in to transfer its lifetime to VfApp.
  const VfApp.runtime({
    super.key,
    required VfRuntime this._runtime,
    this._transferOwnership = false,
    this._observer,
    required this.builder,
    this.loading = const SizedBox.shrink(),
    this.errorBuilder,
    this.onLifecycleChanged,
  }) : _start = null,
       _prepare = null;

  final Future<VfFlutterBootstrap> Function()? _start;
  final Future<WidgetBuilder> Function(VfFlutterBootstrap)? _prepare;
  final VfRuntime? _runtime;
  final bool _transferOwnership;
  final VfDiagnosticWriter? _observer;

  /// Builds the app shell. A published private session can mount
  /// [VfSessionVisibilityHost.bind] below this builder while public siblings
  /// keep their existing widget and scope lifetimes.
  ///
  /// [VfApp.prepared] resolves its shell builder during startup. Calling this
  /// field directly on that variant throws [UnsupportedError].
  final WidgetBuilder builder;
  final Widget loading;

  /// Builds a startup failure surface. By default the app stays blank and
  /// reports a safe failure through Flutter's existing error handler.
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  final FutureOr<void> Function(AppLifecycleState)? onLifecycleChanged;

  static Widget _buildWithoutPreparation(BuildContext context) =>
      throw UnsupportedError(
        'VfApp.prepared resolves its builder during startup.',
      );

  @override
  State<VfApp> createState() => _VfAppState();
}

final class _VfAppState extends State<VfApp> {
  late final bool _ownsRuntime;
  ({Object error, StackTrace stack})? _startupFailure;
  bool _reportedStartupFailure = false;
  WidgetBuilder? _preparedBuilder;
  VfFlutterBootstrap? _pendingBootstrap;
  VfScope? _root;
  _FlutterDiagnosticWriter? _writer;
  _AppLifecycleBinding? _lifecycle;

  @override
  void initState() {
    super.initState();
    _ownsRuntime = widget._transferOwnership;
    final runtime = widget._runtime;
    if (runtime == null) {
      unawaited(_startApp(widget._start!, widget._prepare));
      return;
    }

    final writer = _FlutterDiagnosticWriter(
      VfDiagnosticsConfig(allowedEventDataKeys: {'code'}),
      widget._observer,
    );
    try {
      _mount(runtime.root, writer);
    } on Object catch (error, stack) {
      _startupFailure = (error: error, stack: stack);
    }
  }

  Future<void> _startApp(
    Future<VfFlutterBootstrap> Function() start,
    Future<WidgetBuilder> Function(VfFlutterBootstrap)? prepare,
  ) async {
    try {
      final started = await start();
      final root = started.runtime.root;
      if (!mounted) {
        await _closeFromWidget(root, started._writer);
        return;
      }
      _pendingBootstrap = started;
      try {
        final preparedBuilder = prepare == null ? null : await prepare(started);
        if (!mounted) return;
        _mount(root, started._writer);
        _preparedBuilder = preparedBuilder;
        _pendingBootstrap = null;
      } finally {
        if (_pendingBootstrap != null) {
          _pendingBootstrap = null;
          await _closeFromWidget(root, started._writer);
        }
      }
      setState(() {});
    } on Object catch (error, stack) {
      if (!mounted) return;
      setState(() => _startupFailure = (error: error, stack: stack));
    }
  }

  void _mount(VfScope root, _FlutterDiagnosticWriter writer) {
    if (!root.isOpen) {
      writer.failure('mount_failed', 'scope_closed', root);
      throw const VfFailure(
        code: 'scope_closed',
        operation: 'mount',
        message: 'Supply an open VF runtime.',
      );
    }

    _lifecycle = _AppLifecycleBinding(root, writer, (state) {
      final callback = widget.onLifecycleChanged;
      if (callback != null) return callback(state);
    });
    _root = root;
    _writer = writer;
  }

  @override
  void didUpdateWidget(VfApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget._runtime, widget._runtime) ||
        oldWidget._transferOwnership != widget._transferOwnership ||
        (oldWidget._prepare == null) != (widget._prepare == null)) {
      throw const VfFailure(
        code: 'app_ownership_changed',
        operation: 'mount',
        message: 'Give VfApp a new key when changing its runtime, ownership, or startup mode.',
      );
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    final pending = _pendingBootstrap;
    _pendingBootstrap = null;
    final root = _root ?? pending?.runtime.root;
    if (_ownsRuntime && root != null) {
      unawaited(_closeFromWidget(root, _writer ?? pending?._writer));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_startupFailure case final failure?) {
      final errorBuilder = widget.errorBuilder;
      if (errorBuilder != null) {
        return errorBuilder(context, failure.error, failure.stack);
      }
      if (!_reportedStartupFailure) {
        _reportedStartupFailure = true;
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: const VfFailure(
              code: 'startup_failed',
              operation: 'mount',
              message: 'VF startup failed. Check the startup configuration and diagnostics.',
            ),
            library: 'vf_flutter',
          ),
        );
      }
      return const SizedBox.shrink();
    }

    final root = _root;
    if (root == null) return widget.loading;
    return _InheritedScope(
      scope: root,
      writer: _writer,
      child: Builder(
        builder: (context) {
          try {
            return (_preparedBuilder ?? widget.builder)(context);
          } on Object {
            _writer?.failure('app_build_failed', 'app_build_failed', root);
            rethrow;
          }
        },
      ),
    );
  }
}
