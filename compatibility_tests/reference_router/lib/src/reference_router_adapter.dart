import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_flutter/vf_flutter.dart';

import 'reference_route_entry.dart';
import 'reference_route_matcher.dart';

/// Small community reference router built only on public VF contracts.
///
/// Uses an in-memory stack, per-instance [VfRouteScopeBinding], and Flutter
/// [ValueNotifier] state without depending on `vf_router` or `go_router`.
final class ReferenceRouterAdapter implements VfRouter {
  ReferenceRouterAdapter({
    required this._parent,
    required Iterable<VfRouteDefinition> routes,
    this._guard,
    this._diagnostics,
  }) : _matcher = ReferenceRouteMatcher(routes);

  static const _moduleId = 'community.reference_router';
  static const _routerKey = VfKey<VfRouter>();
  static const int _maxRedirects = 8;

  final VfScope _parent;
  final ReferenceRouteMatcher _matcher;
  final VfNavigationGuard? _guard;
  final VfDiagnosticWriter? _diagnostics;
  final List<ReferenceRouteEntry> _stack = <ReferenceRouteEntry>[];
  final _retiring = <Future<void>>{};
  final StreamController<VfNavigationEvent> _events =
      StreamController<VfNavigationEvent>.broadcast();
  final ValueNotifier<List<ReferenceRouteEntry>> _stackNotifier =
      ValueNotifier<List<ReferenceRouteEntry>>(const []);

  int _nextInstance = 0;
  int _guardGeneration = 0;
  Future<void>? _disposal;

  /// Declares the portable navigation capability and its owned router binding.
  static VfModule declare({
    required Iterable<VfRouteDefinition> routes,
    VfNavigationGuard? guard,
    VfDiagnosticWriter? diagnostics,
    Map<String, String> replaces = const {},
  }) {
    final definitions = List<VfRouteDefinition>.unmodifiable(routes);
    return VfModule(
      _moduleId,
      providedCapabilities: {VfFlutterCapabilities.router: _routerKey},
      replaces: replaces,
      routeIds: definitions.map((route) => route.name).nonNulls.toSet(),
      registrations: [
        VfRegistration<VfRouter>.singleton(
          _routerKey,
          (resolution) => ReferenceRouterAdapter(
            parent: resolution.scope,
            routes: definitions,
            guard: guard,
            diagnostics: diagnostics,
          ),
          dispose: (router) => (router as ReferenceRouterAdapter).dispose(),
          bindingId: '$_moduleId.navigation',
        ),
      ],
    );
  }

  /// Observable immutable snapshot of mounted route entries for UI rendering.
  ValueListenable<List<ReferenceRouteEntry>> get stackListenable =>
      _stackNotifier;

  @override
  VfRoute? get current => _stack.isEmpty ? null : _stack.last.route;

  @override
  Stream<VfNavigationEvent> get events => _events.stream;

  /// Returns sanitized stack metadata without route arguments or param values.
  Map<String, Object?> diagnosticSnapshot() =>
      Map<String, Object?>.unmodifiable({
        'routeCount': _stack.length,
        'currentName': current?.name,
        'activeInstanceIds': List<String>.unmodifiable(
          _stack.map((entry) => entry.instanceId),
        ),
      });

  @override
  Future<void> go(VfRoute to) => _setStack(to, reset: true);

  @override
  Future<void> replace(VfRoute to) => _setStack(to, reset: false);

  Future<void> _setStack(VfRoute to, {required bool reset}) async {
    final resolved = await _resolveGuarded(to);
    if (resolved == null || !_isOpen) return;
    final next = _createEntry(resolved.definition, resolved.route);
    final displaced = reset
        ? _stack.reversed.toList()
        : [if (_stack.isNotEmpty) _stack.last];
    _stack.removeRange(_stack.length - displaced.length, _stack.length);
    _stack.add(next);
    final cleanup = _retire(displaced);
    _emitEntered(next);
    _publishStack();
    await cleanup;
  }

  @override
  Future<T?> push<T>(VfRoute to) async {
    final resolved = await _resolveGuarded(to);
    if (resolved == null || !_isOpen) return null;
    if (_stack.isEmpty) {
      throw const VfFailure(
        code: 'route_stack_empty',
        operation: 'push',
        message: 'Use go to show a declared route before pushing another.',
      );
    }
    final covered = _stack.last;
    if (covered.visible) {
      covered.visible = false;
      _emitVisibility(covered);
    }
    final completer = Completer<Object?>();
    final next = _createEntry(
      resolved.definition,
      resolved.route,
      resultCompleter: completer,
    );
    _stack.add(next);
    _publishStack();
    _emitEntered(next);
    return (await completer.future) as T?;
  }

  @override
  Future<bool> pop<T>([T? result]) async {
    _requireOpen();
    _guardGeneration++;
    if (_stack.length <= 1) return false;
    final popped = _stack.removeLast();
    final revealed = _stack.last;
    revealed.visible = true;
    final cleanup = _retire([popped], result: result);
    _emitVisibility(revealed);
    _publishStack();
    await cleanup;
    return true;
  }

  Future<void> _retire(
    List<ReferenceRouteEntry> entries, {
    Object? result,
  }) async {
    if (entries.isEmpty) return;
    // Every displaced result is terminal before any resource can delay cleanup.
    for (final entry in entries) {
      entry.visible = false;
      entry.binding.scope.closeAdmission();
      entry.completeResult(result);
      _emitRemoved(entry, result: result);
    }
    final Future<void> cleanup = Future.wait<void>(
      entries.map((entry) => entry.binding.close()),
    );
    _retiring.add(cleanup);
    try {
      await cleanup;
    } finally {
      _retiring.remove(cleanup);
    }
  }

  /// Disposes all mounted route scopes and closes the router cleanly.
  Future<void> dispose() => _disposal ??= Future<void>.microtask(_dispose);

  Future<void> _dispose() async {
    _guardGeneration++;
    final remaining = List<ReferenceRouteEntry>.of(_stack.reversed);
    _stack.clear();
    _stackNotifier.value = const [];
    try {
      await Future.wait<void>([..._retiring, _retire(remaining)]);
    } finally {
      await _events.close();
      _stackNotifier.dispose();
    }
  }

  Future<({VfRouteDefinition definition, VfRoute route})?> _resolveGuarded(
    VfRoute request,
  ) async {
    _requireOpen();
    final generation = ++_guardGeneration;
    var resolved = _matcher.resolve(request);
    final guard = _guard;
    if (guard == null) return resolved;

    var redirects = 0;
    while (true) {
      final decision = await guard(resolved.route);
      if (!_isOpen || generation != _guardGeneration) {
        return null;
      }
      switch (decision.action) {
        case VfGuardAction.allow:
          return resolved;
        case VfGuardAction.deny:
          _record('guard_denied', routeName: resolved.route.name);
          return null;
        case VfGuardAction.redirect:
          final redirectTo = decision.to;
          if (redirectTo == null) {
            throw const VfFailure(
              code: 'invalid_route',
              operation: 'navigate',
              message: 'Guard redirect must provide a destination route.',
            );
          }
          if (++redirects > _maxRedirects) {
            _record('guard_redirect_loop', severity: 'warning');
            throw const VfFailure(
              code: 'guard_redirect_loop',
              operation: 'navigate',
              message: 'Navigation guard exceeded the redirect limit.',
            );
          }
          _record('guard_redirected', routeName: resolved.route.name);
          resolved = _matcher.resolve(redirectTo);
      }
    }
  }

  ReferenceRouteEntry _createEntry(
    VfRouteDefinition definition,
    VfRoute route, {
    Completer<Object?>? resultCompleter,
  }) {
    final instanceId = 'ref-route-${++_nextInstance}';
    final binding = VfRouteScopeBinding(
      instanceId: instanceId,
      parent: _parent,
    );
    return ReferenceRouteEntry(
      instanceId: instanceId,
      route: route,
      definition: definition,
      binding: binding,
      resultCompleter: resultCompleter,
    );
  }

  bool get _isOpen => _disposal == null && _parent.isOpen;

  void _requireOpen() {
    if (!_isOpen) {
      throw const VfFailure(
        code: 'router_closed',
        operation: 'navigate',
        message: 'Use a router whose parent scope is open.',
      );
    }
  }

  void _publishStack() {
    if (_disposal != null) return;
    _stackNotifier.value = List<ReferenceRouteEntry>.unmodifiable(_stack);
  }

  void _emitEntered(ReferenceRouteEntry entry) {
    if (_events.isClosed) return;
    _events.add((
      instanceId: entry.instanceId,
      route: entry.route,
      phase: VfNavigationPhase.entered,
      visible: true,
      result: null,
    ));
    _record(
      'entered',
      routeName: entry.route.name,
      scopeId: entry.binding.scope.id,
    );
  }

  void _emitVisibility(ReferenceRouteEntry entry) {
    if (_events.isClosed) return;
    _events.add((
      instanceId: entry.instanceId,
      route: entry.route,
      phase: VfNavigationPhase.visibilityChanged,
      visible: entry.visible,
      result: null,
    ));
  }

  void _emitRemoved(ReferenceRouteEntry entry, {Object? result}) {
    if (_events.isClosed) return;
    _events.add((
      instanceId: entry.instanceId,
      route: entry.route,
      phase: VfNavigationPhase.removed,
      visible: false,
      result: result,
    ));
    _record(
      'removed',
      routeName: entry.route.name,
      scopeId: entry.binding.scope.id,
    );
  }

  void _record(
    String operation, {
    String severity = 'debug',
    String? routeName,
    String? scopeId,
  }) {
    _diagnostics?.record(
      category: 'navigation',
      severity: severity,
      operation: operation,
      scopeId: scopeId ?? _parent.id,
      moduleId: _moduleId,
      data: {'routeName': ?routeName},
    );
  }
}
