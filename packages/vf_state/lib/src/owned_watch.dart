import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'owned_signal_effect.dart';
import 'vf_controller.dart';

/// Retains the controller acquisition and presentation for an owned watch.
final class OwnedWatch<C extends VfController> extends StatefulWidget {
  const OwnedWatch({
    super.key,
    required this.scope,
    required this.controllerKey,
    required this.visibility,
    required this.loading,
    required this.error,
    required this.builder,
    required this.dependencies,
  });

  final VfScope scope;
  final VfKey<C> controllerKey;
  final ValueListenable<bool> visibility;
  final WidgetBuilder loading;
  final Widget Function(BuildContext, Object) error;
  final Widget Function(BuildContext, C) builder;
  final List<ReadonlySignal<Object?>> dependencies;

  @override
  State<OwnedWatch<C>> createState() => _OwnedWatchState<C>();
}

final class _OwnedWatchState<C extends VfController>
    extends State<OwnedWatch<C>> {
  Future<C>? _activation;
  VfCancellationSignal? _request;
  StreamSubscription<void>? _scopeCancellation;
  StreamSubscription<void>? _controllerCancellation;
  C? _controller;
  final _signalEffects =
      Map<ReadonlySignal<Object?>, OwnedSignalEffect>.identity();

  bool get _canPresent =>
      widget.scope.isOpen &&
      !(_controller?.isDisposed ?? false) &&
      !(_controller?.cancellation.isCancelled ?? false);

  @override
  void initState() {
    super.initState();
    _activate();
  }

  @override
  void didUpdateWidget(OwnedWatch<C> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scope, widget.scope) ||
        oldWidget.controllerKey != widget.controllerKey) {
      _detach();
      _activate();
    }
  }

  void _activate() {
    final scope = widget.scope;
    if (!scope.isOpen) return;
    final request = _request = VfCancellationSignal();
    _scopeCancellation = scope.cancellation.onCancel(
      () => _withdrawPresentation(request),
    );
    _activation = _resolve(scope, widget.controllerKey, request);
  }

  Future<C> _resolve(
    VfScope scope,
    VfKey<C> key,
    VfCancellationSignal request,
  ) async {
    final controller = await scope.findAsync(key, cancellation: request);
    if (!identical(controller.scope, scope)) {
      throw const VfFailure(
        code: 'controller_owner_mismatch',
        operation: 'bind_controller',
        message: 'Use the scope that declares the page controller.',
      );
    }
    if (identical(_request, request) && scope.isOpen) {
      _controller = controller;
      _controllerCancellation = controller.cancellation.onCancel(
        () => _withdrawPresentation(request),
      );
      await controller.initialize();
    }
    return controller;
  }

  void _withdrawPresentation(VfCancellationSignal request) {
    if (!mounted || !identical(_request, request)) return;
    _disposeSignalEffects();
    setState(() {});
  }

  void _detach() {
    _request?.cancel();
    _request = null;
    _disposeSignalEffects();
    unawaited(_scopeCancellation?.cancel());
    _scopeCancellation = null;
    unawaited(_controllerCancellation?.cancel());
    _controllerCancellation = null;
    _activation = null;
    _controller = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<C>(
    future: _activation,
    builder: (context, snapshot) {
      if (!_canPresent) return const SizedBox.shrink();
      if (snapshot.connectionState != ConnectionState.done) {
        return widget.loading(context);
      }
      if (snapshot.hasError) return widget.error(context, snapshot.error!);
      return _buildPage(snapshot.requireData);
    },
  );

  Widget _buildPage(C controller) {
    final request = _request;
    final visibility = widget.visibility;
    bool isCurrent() => _canPresent && identical(_request, request);

    return ValueListenableBuilder<bool>(
      valueListenable: visibility,
      builder: (context, visible, child) {
        if (!isCurrent()) return const SizedBox.shrink();
        if (visible) {
          controller.scheduleReady(
            isEligible: () =>
                context.mounted &&
                identical(widget.visibility, visibility) &&
                isCurrent() &&
                visibility.value,
          );
        }
        return child!;
      },
      child: Builder(
        builder: (context) => _buildReactive(context, controller, isCurrent),
      ),
    );
  }

  Widget _buildReactive(
    BuildContext context,
    C controller,
    bool Function() isCurrent,
  ) {
    if (!isCurrent()) return const SizedBox.shrink();
    final signals = Set<ReadonlySignal<Object?>>.identity();
    final previousRead = onSignalRead;
    onSignalRead = (signal) {
      if (signal is ReadonlySignal<Object?>) signals.add(signal);
    };
    try {
      for (final dependency in widget.dependencies) {
        signals.add(dependency);
        dependency.value;
        if (!isCurrent()) return const SizedBox.shrink();
      }
      final page = widget.builder(context, controller);
      return isCurrent() ? page : const SizedBox.shrink();
    } finally {
      onSignalRead = previousRead;
      _observeSignals(signals, isCurrent);
    }
  }

  void _observeSignals(
    Set<ReadonlySignal<Object?>> signals,
    bool Function() isCurrent,
  ) {
    _signalEffects.removeWhere((signal, effect) {
      if (signals.contains(signal)) return false;
      effect.dispose();
      return true;
    });
    for (final signal in signals) {
      if (!isCurrent()) break;
      _signalEffects.putIfAbsent(signal, () {
        final effect = OwnedSignalEffect(
          signal,
          isAdmitted: isCurrent,
          invalidate: () => setState(() {}),
        );
        effect();
        return effect;
      });
    }
    if (!isCurrent()) _disposeSignalEffects();
  }

  void _disposeSignalEffects() {
    for (final effect in _signalEffects.values) {
      effect.dispose();
    }
    _signalEffects.clear();
  }
}
