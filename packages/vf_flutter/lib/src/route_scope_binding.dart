part of '../vf_flutter.dart';

/// Owns one route instance's scope on behalf of a custom navigation adapter.
///
/// The adapter supplies the identity and decides when it is safe to close the
/// scope. A bound widget borrows the scope while attached.
final class VfRouteScopeBinding {
  VfRouteScopeBinding({
    required this.instanceId,
    required VfScope parent,
    Iterable<VfRegistration<Object>> registrations = const [],
  }) : scope = parent.openChild(registrations: registrations);

  final String instanceId;
  final VfScope scope;

  Widget bind(Widget child) => VfScopeBinding(scope: scope, child: child);

  Future<void> close() => scope.close();
}
