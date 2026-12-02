import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart';

import 'route_instance.dart';

typedef LocatedMatch = ({
  RouteMatch match,
  RoutePlacement placement,
  RouteMatch? parentMatch,
});

/// Reconciles committed engine matches and their actual Flutter attachments.
final class RouteLifecycleObserver extends NavigatorObserver {
  RouteLifecycleObserver(this._parent, this._diagnostics);

  final VfScope _parent;
  final VfDiagnosticWriter? _diagnostics;
  final _events = StreamController<VfNavigationEvent>.broadcast();
  final _retiring = <Future<void>>{};
  final _byPageKey = <LocalKey, RouteInstance>{};
  final _byEntry = <VfRouteEntryId, RouteInstance>{};
  final _namespace = _newNamespace();
  var _byMatchKey = <ValueKey<String>, RouteInstance>{};
  var _nextId = 0;
  var _visibilityScheduled = false;
  final _newAttachments = <RouteInstance>{};

  RouteInstance? current;
  RouteInstance? addressable;
  Stream<VfNavigationEvent> get events => _events.stream;
  String get namespace => _namespace;
  RouteInstance? entry(VfRouteEntryId id) => _byEntry[id];
  RouteInstance? pageFor(GoRouterState state) => _byMatchKey[state.pageKey];

  /// Finds the declared parent in the actual lower engine stack. The parent
  /// can itself have been pushed and therefore have a different engine key.
  RouteInstance? committedParent(
    List<RouteMatch> ancestors,
    RoutePlacement placement,
    Iterable<LocatedMatch> below,
  ) => _findParent(
    ancestors,
    placement,
    below.map((node) {
      final instance = _byMatchKey[node.match.pageKey];
      if (instance != null &&
          instance.match == node.match &&
          instance.placement == node.placement &&
          instance.attached &&
          instance.binding.scope.isOpen) {
        return instance;
      }
      return null;
    }).nonNulls,
  );

  bool ownsImperative(ImperativeRouteMatch match) =>
      _byMatchKey[match.pageKey]?.match == match &&
      !match.completer.isCompleted;

  static RouteInstance? _findParent(
    List<RouteMatch> ancestors,
    RoutePlacement placement,
    Iterable<RouteInstance> below,
  ) {
    if (ancestors.isEmpty) return null;
    for (final candidate in below.toList().reversed) {
      if (candidate.placement != placement) continue;
      RouteInstance? actual = candidate;
      for (final expected in ancestors.reversed) {
        if (actual == null ||
            actual.match.route != expected.route ||
            actual.match.matchedLocation != expected.matchedLocation) {
          break;
        }
        actual = actual.parent;
        if (identical(expected, ancestors.first) && actual == null) {
          return candidate;
        }
      }
    }
    return null;
  }

  static List<LocatedMatch> locate(
    RouteMatchList configuration,
    GlobalKey<NavigatorState> root,
    Map<GlobalKey<NavigatorState>, String> branches,
  ) {
    final located = <LocatedMatch>[];

    void visit(
      Iterable<RouteMatchBase> matches,
      RoutePlacement placement,
      RouteMatch? ancestor,
    ) {
      for (final match in matches) {
        switch (match) {
          case ShellRouteMatch():
            visit(match.matches, (
              navigatorId: branches[match.navigatorKey] ?? 'root',
              shellKey: match.pageKey,
              navigatorKey: match.navigatorKey,
            ), ancestor);
          case RouteMatch():
            if (match is ImperativeRouteMatch && match.matches.isError) {
              continue;
            }
            located.add((
              match: match,
              placement: placement,
              parentMatch: ancestor,
            ));
            if (match is! ImperativeRouteMatch) ancestor = match;
        }
      }
    }

    visit(configuration.matches, (
      navigatorId: 'root',
      shellKey: null,
      navigatorKey: root,
    ), null);
    return located;
  }

  void reconcile(
    List<LocatedMatch> active, {
    required VfPreparedRoute? Function(LocatedMatch) prepare,
    required bool Function() canBind,
    required Object? Function(RouteMatch) extraFor,
    required List<RouteMatch> Function(ImperativeRouteMatch)
    imperativeAncestors,
    required ValueKey<String>? addressableReplacement,
    required VfNavigationReason removal,
    required VfGenerationId? generation,
    required ValueKey<String>? freshKey,
    required bool resetActive,
    required VfNavigationSettlement<Object?>? settlement,
    required Object? settlementToken,
  }) {
    final previous = _byMatchKey;
    final next = <ValueKey<String>, RouteInstance>{};
    final selected = <LocalKey, GlobalKey<NavigatorState>>{
      for (final node in active)
        ?node.placement.shellKey: node.placement.navigatorKey,
    };

    for (final instance in previous.values) {
      final shell = instance.placement.shellKey;
      if (shell != null &&
          selected.containsKey(shell) &&
          selected[shell] != instance.placement.navigatorKey) {
        next[instance.match.pageKey] = instance;
      }
    }

    final created = <RouteInstance>[];
    RouteInstance? top;
    RouteInstance? base;
    try {
      for (final node in active) {
        final match = node.match;
        final key = match.pageKey;
        RouteInstance? owner;
        if (match is ImperativeRouteMatch) {
          final ancestors = imperativeAncestors(match);
          owner = _findParent(ancestors, node.placement, next.values);
          // The declared parent must exist below an imperative child.
          if (ancestors.isNotEmpty && owner == null) continue;
        } else {
          owner = next[node.parentMatch?.pageKey];
        }

        final extra = extraFor(match);
        final prepared = prepare(node);
        final existing = previous[key];
        if (!resetActive &&
            existing != null &&
            key != freshKey &&
            _sameMatch(existing.match, match) &&
            existing.placement == node.placement &&
            identical(existing.parent, owner) &&
            (prepared == null || sameInputs(existing.prepared, prepared))) {
          next[key] = existing;
          top = existing;
          if (existing.addressable) base = existing;
          continue;
        }
        if (prepared == null) continue;

        _requireAdmission(canBind);
        final registrations = prepared.registrations().toList(growable: false);
        // Application registration code can synchronously retire the session
        // or issue another native navigation while this commit is unwinding.
        _requireAdmission(canBind);
        final instance = RouteInstance(
          match: match,
          prepared: prepared,
          parent: owner,
          placement: node.placement,
          addressable:
              match is! ImperativeRouteMatch || key == addressableReplacement,
          mountScope: _parent,
          registrations: registrations,
          id: VfRouteEntryId('$_namespace-${++_nextId}'),
          generation: generation,
          settlement: identical(extra, settlementToken) ? settlement : null,
        );
        next[key] = instance;
        created.add(instance);
        top = instance;
        if (instance.addressable) base = instance;
      }
    } on Object {
      for (final instance in created.reversed) {
        _retire(instance, VfNavigationReason.reset);
      }
      rethrow;
    }

    for (final instance in created) {
      _byPageKey[instance.pageKey] = instance;
      _byEntry[instance.entry.id] = instance;
    }
    _byMatchKey = next;
    current = top;
    addressable = base;
    for (final instance in previous.values.toList().reversed) {
      if (!identical(next[instance.match.pageKey], instance)) {
        _retire(instance, removal);
      }
    }
    _updateVisibility();
  }

  static void _requireAdmission(bool Function() canBind) {
    if (canBind()) return;
    throw const VfFailure(
      code: 'navigation_admission_closed',
      operation: 'bind_route',
      message: 'The authorized route entry lost admission before binding.',
    );
  }

  static bool _sameMatch(RouteMatch previous, RouteMatch next) {
    if (previous is ImperativeRouteMatch || next is ImperativeRouteMatch) {
      return previous == next;
    }
    return previous.route == next.route &&
        previous.matchedLocation == next.matchedLocation;
  }

  static bool sameInputs(VfPreparedRoute previous, VfPreparedRoute next) =>
      previous.route.name == next.route.name &&
      previous.route.uri == next.route.uri &&
      previous.route.arguments == next.route.arguments &&
      previous.memory == next.memory;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _attach(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _attach(newRoute);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _scheduleVisibility();
  }

  void _attach(Route<dynamic> route) {
    final settings = route.settings;
    if (settings is! Page<Object?> || route is! TransitionRoute<Object?>) {
      return;
    }
    final instance = _byPageKey[settings.key];
    if (instance == null) return;
    instance.attach(route);
    if (!instance.entered) _newAttachments.add(instance);
    _scheduleVisibility();
  }

  void _scheduleVisibility() {
    if (_visibilityScheduled) return;
    _visibilityScheduled = true;
    scheduleMicrotask(() {
      _visibilityScheduled = false;
      _updateVisibility();
    });
  }

  void _updateVisibility() {
    final top = current;
    for (final instance in _byMatchKey.values) {
      var visible = identical(instance, top) && instance.visuallyCurrent;
      final context = instance.placement.navigatorKey.currentContext;
      if (visible && context != null && context.mounted) {
        visible = ModalRoute.isCurrentOf(context) ?? true;
      }
      final changed = instance.setVisible(visible);
      if (_newAttachments.remove(instance)) {
        instance.entered = true;
        _emit(instance, VfNavigationPhase.entered);
      } else if (changed && instance.entered) {
        _emit(instance, VfNavigationPhase.visibilityChanged);
      }
    }
  }

  void _retire(RouteInstance instance, VfNavigationReason removal) {
    _newAttachments.remove(instance);
    _byPageKey.remove(instance.pageKey);
    _byEntry.remove(instance.entry.id);
    final closed = instance.closed;
    _retiring.add(closed);
    unawaited(
      closed.then<void>(
        (_) => _retiring.remove(closed),
        onError: (Object _, StackTrace _) {
          _retiring.remove(closed);
          record('route_cleanup_failed', instance: instance, severity: 'error');
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: const VfFailure(
                code: 'route_cleanup_failed',
                operation: 'close',
                message: 'A route-owned resource failed to close.',
              ),
              library: 'vf_router',
            ),
          );
        },
      ),
    );
    instance.remove();
    // Route.popped is already complete for a native pop. Its queued listener
    // captures the result before the logical removal settles the VF future.
    scheduleMicrotask(() {
      instance.completeResult(removal);
      if (instance.attached) record('route_detach_pending', instance: instance);
      if (instance.entered) _emit(instance, VfNavigationPhase.removed);
      record('route_${removal.name}', instance: instance);
    });
  }

  void _emit(RouteInstance instance, VfNavigationPhase phase) {
    _events.add((
      instanceId: instance.id,
      route: instance.route,
      phase: phase,
      visible: instance.visible,
      result: phase == VfNavigationPhase.removed ? instance.popResult : null,
    ));
    record(phase.name, instance: instance);
  }

  void record(
    String operation, {
    RouteInstance? instance,
    String severity = 'info',
  }) {
    final writer = _diagnostics;
    if (writer == null) return;
    runZonedGuarded(
      () => writer.record(
        category: 'navigation',
        severity: severity,
        operation: operation,
        scopeId: instance?.binding.scope.id,
        traceId:
            instance?.binding.scope.operationContext?.traceId ?? instance?.id,
        data: instance == null ? const {} : {'routeEntryId': instance.id},
      ),
      (_, _) {},
    );
  }

  static String _newNamespace() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  /// A bounded projection with no location, parameters, arguments or results.
  Map<String, Object?> snapshot() {
    const limit = 64;
    final stack = _byMatchKey.values;
    return {
      'routeCount': stack.length,
      'truncated': stack.length > limit,
      'routes': [
        for (final instance in stack.skip(
          stack.length > limit ? stack.length - limit : 0,
        ))
          {
            'instanceId': instance.id,
            'scopeId': instance.binding.scope.id,
            'visible': instance.visible,
          },
      ],
    };
  }

  void retireAll(VfNavigationReason reason) {
    final active = _byMatchKey.values.toList().reversed;
    current = null;
    addressable = null;
    _byMatchKey = {};
    for (final instance in active) {
      _retire(instance, reason);
    }
  }

  Future<void> dispose() async {
    retireAll(VfNavigationReason.routerClosed);
    try {
      await Future.wait(_retiring.toList());
    } finally {
      await Future<void>.microtask(() {});
      unawaited(_events.close());
    }
  }
}
