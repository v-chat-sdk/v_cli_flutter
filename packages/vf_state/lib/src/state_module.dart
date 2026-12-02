import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'vf_controller.dart';

/// Creates an initialized controller owned by the supplied requesting scope.
typedef VfControllerFactory = Future<VfController> Function(VfScope scope);

/// The official Signals-backed state declaration.
abstract final class VfStateModule {
  static const id = 'state';
  static const capability = VfCapabilityKey<VfControllerFactory>(id);

  /// The existing per-request controller binding.
  static const controllerKey = VfKey<VfController>();

  /// The callable that creates an owned controller in the requesting scope.
  static const factoryKey = VfKey<VfControllerFactory>();

  /// Declares scoped controllers with an optional lifecycle observer.
  ///
  /// [resolveObserver] may obtain an observer from the requesting runtime
  /// before creating the controller. An explicit [observe] takes precedence.
  static VfModule declare({
    VfControllerObserver? observe,
    Future<VfControllerObserver?> Function(
      VfScope scope,
      VfCancellationSignal cancellation,
    )?
    resolveObserver,
  }) {
    final VfControllerObserverResolver? observerResolver = observe != null
        ? (_, _) => observe
        : resolveObserver;
    Future<VfController> createController(
      VfScope scope,
      VfCancellationSignal cancellation,
    ) async {
      void requireOpen() {
        if (scope.isOpen && !cancellation.isCancelled) return;
        throw const VfFailure(
          code: 'cancelled',
          operation: 'state.controller',
          message: 'The requesting scope cancelled controller creation.',
        );
      }

      requireOpen();
      var observer = observe;
      if (observer == null && resolveObserver != null) {
        try {
          observer = await resolveObserver(scope, cancellation);
        } on Object {
          // Optional inspection cannot veto controller construction.
        }
        requireOpen();
      }

      final controller = VfController.forRegistration(
        scope: scope,
        observe: observer,
      );
      try {
        controller.ownSubscription(
          scope.cancellation.onCancel(controller.cancellation.cancel),
        );
        await controller.initialize();
        return controller;
      } on Object {
        await controller.dispose();
        rethrow;
      }
    }

    Future<VfController> createInScope(VfScope scope) async {
      final controller = await createController(scope, scope.cancellation);
      try {
        return scope.own<VfController>(controller, dispose: _disposeController);
      } on Object {
        await controller.dispose();
        rethrow;
      }
    }

    return VfModule(
      id,
      providedCapabilities: {capability: factoryKey},
      registrations: [
        if (observerResolver != null)
          VfRegistration<VfControllerObserverResolver>.value(
            vfControllerObserverKey,
            observerResolver,
          ),
        VfRegistration<VfControllerFactory>.value(
          factoryKey,
          createInScope,
          bindingId: 'state.factory',
        ),
        VfRegistration<VfController>.factory(
          controllerKey,
          (context) => createController(context.scope, context.cancellation),
          dispose: _disposeController,
          bindingId: 'state.controller',
        ),
      ],
    );
  }

  static Future<void> _disposeController(VfController controller) =>
      controller.dispose();
}
