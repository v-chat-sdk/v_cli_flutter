import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart'
    show VfFlutterCapabilities, VfFlutterRouterMount, VfRouteDefinition;

import 'go_router_adapter.dart';
import 'go_router_mount.dart';

/// The official GoRouter navigation and Flutter mount declaration.
abstract final class VfRouterModule {
  static const id = 'router';

  /// The existing portable router binding, which owns the GoRouter adapter.
  static const routerKey = VfKey<VfRouter>();

  /// The Flutter mount binding, which borrows that adapter.
  static const mountKey = VfKey<VfFlutterRouterMount>();

  /// Declares both capabilities on one adapter and projects explicit route names.
  static VfModule declare({
    required Iterable<VfRouteDefinition> routes,
    String initialLocation = '/',
    VfNavigationGuard? guard,
    VfDiagnosticWriter? diagnostics,
  }) {
    final definitions = List<VfRouteDefinition>.unmodifiable(routes);
    final routeIds = <String>{};
    for (final name in definitions.map((route) => route.name).nonNulls) {
      if (!routeIds.add(name)) {
        throw VfFailure(
          code: VfProviderErrorCode.providerDescriptorInvalid.code,
          operation: 'provider_descriptor.validate',
          message: 'Declare each route name only once.',
          context: const {'moduleId': id, 'field': 'routeIds'},
        );
      }
    }

    final byName = <String, VfRouteDefinition>{
      for (final route in definitions)
        if (route.name != null) route.name!: route,
    };
    final children = <VfRouteDefinition, List<VfRouteDefinition>>{};
    for (final route in definitions) {
      final parentName = route.parentName;
      if (parentName == null) continue;
      final parent = byName[parentName];
      final prefix = parent?.path == '/' ? '/' : '${parent?.path}/';
      if (parentName.isEmpty ||
          parent == null ||
          identical(parent, route) ||
          !parent.path.startsWith('/') ||
          (parent.path != '/' &&
              parent.path
                  .substring(1)
                  .split('/')
                  .any((part) => part.isEmpty)) ||
          !route.path.startsWith(prefix) ||
          route.path.length <= prefix.length ||
          route.path
              .substring(prefix.length)
              .split('/')
              .any((segment) => segment.isEmpty)) {
        throw const VfFailure(
          code: 'provider_descriptor_invalid',
          operation: 'provider_descriptor.validate',
          message:
              'Declare a known parent and a nonempty descendant route path.',
          context: {'moduleId': id, 'field': 'parentName'},
        );
      }
      children.putIfAbsent(parent, () => []).add(route);
    }
    // Reject cycles even if a future path format permits them.
    for (final route in definitions) {
      final seen = <VfRouteDefinition>{};
      VfRouteDefinition? current = route;
      while (current != null && current.parentName != null) {
        if (!seen.add(current)) {
          throw const VfFailure(
            code: 'provider_descriptor_invalid',
            operation: 'provider_descriptor.validate',
            message: 'Route parents must not form a cycle.',
            context: {'moduleId': id, 'field': 'parentName'},
          );
        }
        current = byName[current.parentName];
      }
    }
    final roots = definitions
        .where((route) => route.parentName == null)
        .toList();

    return VfModule(
      id,
      routeIds: routeIds,
      providedCapabilities: {
        VfFlutterCapabilities.router: routerKey,
        VfFlutterCapabilities.routerMount: mountKey,
      },
      registrations: [
        VfRegistration<VfRouter>.lazyAsync(
          routerKey,
          (context) async => VfGoRouterAdapter(
            parent: context.scope,
            routes: roots,
            children: children,
            initialLocation: initialLocation,
            guard: guard,
            diagnostics: diagnostics,
          ),
          dispose: (router) => (router as VfGoRouterAdapter).dispose(),
          bindingId: 'router.navigation',
        ),
        VfRegistration<VfFlutterRouterMount>.lazyAsync(
          mountKey,
          (context) async => VfGoRouterMount(
            await context.resolve(routerKey) as VfGoRouterAdapter,
          ),
          prerequisites: {routerKey},
          bindingId: 'router.flutter_mount',
        ),
      ],
    );
  }
}
