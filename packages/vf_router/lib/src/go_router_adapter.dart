import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoApp, CupertinoPage;
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show MaterialPage;
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_flutter/navigation_adapter.dart';

import 'navigation_guard.dart';
import 'navigation_request.dart';
import 'route_instance.dart';
import 'route_lifecycle_observer.dart';
import 'vf_go_route.dart';

enum _Operation { go, push, replace, reset }

typedef _Intent = ({
  VfNavigationIntentId id,
  VfCancellationSignal cancellation,
  Completer<VfNavigationReason> stopped,
  RouteInformationState? nativeSource,
});
typedef _Approval = ({
  _Intent intent,
  GuardResolution resolution,
  Object? extra,
  bool history,
});
typedef _Dispatch = ({
  _Approval approval,
  NavigationRequest token,
  _Operation operation,
  bool addressableReplacement,
  VfNavigationSettlement<Object?>? settlement,
});

/// An indexed shell uses the named branch IDs in insertion order and creates a
/// branch's pages only after entry is authorized. Use the supplied shell UI
/// parameter to render the navigator and select branches.
typedef VfGoRouterTabs = ({
  String id,
  Map<String, List<VfGoRoute>> branches,
  Widget Function(BuildContext context, StatefulNavigationShell shell) builder,
});

/// GoRouter-backed portable navigation for one mounted Flutter router and scope.
final class VfGoRouterAdapter extends RouterDelegate<RouteMatchList>
    implements VfRouter {
  VfGoRouterAdapter({
    required VfScope parent,
    required Iterable<VfGoRoute> routes,
    Map<VfGoRoute, Iterable<VfGoRoute>> children = const {},
    Iterable<VfGoRouterTabs> tabs = const [],
    String initialLocation = '/',
    this._fallbackLocation = '/',
    this._fallback = const SizedBox.shrink(),
    VfNavigationGuard? guard,
    this._admissionGuard,
    VfSessionGeneration? session,
    VfDiagnosticWriter? diagnostics,
  }) : _parent = parent,
       _session = session,
       _legacyGuard = guard,
       _lifecycle = RouteLifecycleObserver(parent, diagnostics) {
    if (session != null && !identical(session.scope, parent)) {
      throw ArgumentError(
        'A private router must use the generation scope as its parent.',
      );
    }

    GoRoute declare(VfGoRoute definition, [VfGoRoute? parent]) {
      final presentedChild =
          parent != null &&
          definition.parentName != null &&
          definition.parentName == parent.name;
      final prefix = parent?.path == '/' ? '/' : '${parent?.path}/';
      final route = GoRoute(
        path: presentedChild
            ? definition.path.substring(prefix.length)
            : definition.path,
        name: definition.name,
        routes: [
          for (final child in children[definition] ?? const <VfGoRoute>[])
            declare(child, definition),
        ],
        pageBuilder: (context, state) => _buildPage(context, state, definition),
      );
      _definitions[route] = definition;
      return route;
    }

    StatefulShellRoute declareTabs(VfGoRouterTabs tabs) =>
        StatefulShellRoute.indexedStack(
          branches: [
            for (final branch in tabs.branches.entries)
              StatefulShellBranch(
                navigatorKey: _branchKey(tabs.id, branch.key),
                routes: branch.value.map(declare).toList(),
              ),
          ],
          builder: (context, state, shell) => tabs.builder(context, shell),
        );

    _native = GoRouter(
      initialLocation: initialLocation,
      onEnter: _onNativeEnter,
      errorBuilder: (_, _) => _fallback,
      routes: [...routes.map(declare), ...tabs.map(declareTabs)],
      observers: [_lifecycle],
    );
    _history = RouteHistory(
      _native.routeInformationProvider,
      () => _lifecycle.addressable?.route.uri ?? currentConfiguration.uri,
    );
    routerConfig = RouterConfig<RouteMatchList>(
      routeInformationProvider: _history,
      routeInformationParser: _native.routeInformationParser,
      routerDelegate: this,
      backButtonDispatcher: _native.backButtonDispatcher,
    );
    _native.routerDelegate.addListener(_didCommit);
    _parentCancellation = _parent.cancellation.onCancel(_scopeClosed);
  }

  final VfScope _parent;
  final VfSessionGeneration? _session;
  final VfNavigationGuard? _legacyGuard;
  final VfAsyncNavigationGuard? _admissionGuard;
  final String _fallbackLocation;
  final Widget _fallback;
  final RouteLifecycleObserver _lifecycle;
  final _definitions = <GoRoute, VfRouteDefinition>{};
  final _branches = <GlobalKey<NavigatorState>, String>{};
  late final GoRouter _native;
  late final RouteHistory _history;
  late final StreamSubscription<void> _parentCancellation;
  final _firstCommit = Completer<void>();
  BuildContext? _routerContext;
  _Intent? _pending;
  PreparedDestination? _pendingDestination;
  _Approval? _nativeApproval;
  _Dispatch? _dispatch;
  Future<void>? _disposal;
  int _nextIntent = 0;
  bool _mountedThroughVf = false;

  /// Explicit access to the native engine and its imperative escape hatches.
  GoRouter get native => _native;

  /// Mount this configuration to apply VF's URL-only browser history policy.
  late final RouterConfig<RouteMatchList> routerConfig;

  @override
  RouteMatchList get currentConfiguration =>
      _native.routerDelegate.currentConfiguration;

  @override
  Widget build(BuildContext context) =>
      currentConfiguration.isEmpty && !currentConfiguration.isError
      ? _fallback
      : _native.routerDelegate.build(context);

  @override
  Future<bool> popRoute() {
    // Flutter Router discards its pending parse when handling platform Back,
    // even when Navigator only dismisses a pageless route or vetoes the pop.
    if (_pending?.nativeSource?.completer != null) {
      _cancelPending(VfNavigationReason.superseded);
    }
    return _native.routerDelegate.popRoute();
  }

  @override
  void addListener(VoidCallback listener) {
    _mountedThroughVf = true;
    _native.routerDelegate.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _mountedThroughVf = false;
    _native.routerDelegate.removeListener(listener);
  }

  @override
  Future<void> setNewRoutePath(RouteMatchList configuration) async {
    final token = _dispatch?.token;
    final unchanged = configuration == currentConfiguration;
    final approval = _approvalFor(
      configuration,
      _locate(configuration).lastOrNull,
    );
    if (unchanged ||
        configuration.isError ||
        (approval != null &&
            _nativeSourceCurrent(approval.intent.nativeSource))) {
      await _native.routerDelegate.setNewRoutePath(configuration);
    }
    if (token != null && identical(_dispatch?.token, token)) {
      _finishDispatch(VfNavigationReason.failed, failure: _engineRejected);
    }
  }

  Set<VfCapability> get capabilities => const {VfCapability('navigation')};

  @override
  VfRoute? get current => _lifecycle.current?.route;

  @override
  Stream<VfNavigationEvent> get events => _lifecycle.events;

  /// The stable, borrowed attachment/selection state for a live entry.
  /// Logical removal publishes false and ends lookup. A borrowed listener
  /// remains valid until the final attachment and owner are released.
  ValueListenable<bool>? visibilityFor(VfRouteEntryId entry) =>
      _lifecycle.entry(entry)?.visibility;

  /// Sanitized entry metadata for VF inspection.
  Map<String, Object?> diagnosticSnapshot() => _lifecycle.snapshot();

  @override
  Future<void> go(VfRoute to) => _perform(to, _Operation.go);

  @override
  Future<void> replace(VfRoute to) => _perform(to, _Operation.replace);

  /// Resets the selected stack. Other loaded tabs remain while their shell stays.
  Future<void> resetTo(VfRoute to) => _perform(to, _Operation.reset);

  Future<void> _perform(VfRoute to, _Operation operation) async {
    await _waitForInitialUnguardedEntry();
    await _navigate(to, operation);
  }

  Future<void> _waitForInitialUnguardedEntry() async {
    if (_root.currentState != null ||
        _routerContext?.mounted != true ||
        _legacyGuard != null ||
        _admissionGuard != null) {
      return;
    }
    await _firstCommit.future;
    if (_root.currentState == null && _routerContext?.mounted == true) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  @override
  Future<T?> push<T>(VfRoute to) async {
    final outcome = await _pushOutcome<T>(to);
    final failure = outcome.failure;
    if (failure != null) throw failure;
    return outcome.value;
  }

  /// Reports the same exact settlement used by the nullable push API.
  Future<VfNavigationOutcome<R>> pushOutcome<R>(VfRoute<R> to) =>
      _pushOutcome<R>(to);

  Future<VfNavigationOutcome<T>> _pushOutcome<T>(VfRoute to) async {
    await _waitForInitialUnguardedEntry();
    final intent = _begin();
    Object? Function(Object) decode = (value) => value;
    final settlement = VfNavigationSettlement<T>(
      intentId: intent.id,
      decodeResult: (value) => decode(value),
    );
    await _navigate(
      to,
      _Operation.push,
      intent: intent,
      settlement: settlement,
      resultType: T,
      decodeWith: (callback) => decode = callback,
    );
    return settlement.outcome;
  }

  @override
  Future<bool> pop<T>([T? result]) async {
    await _waitForInitialUnguardedEntry();
    _requireMounted();
    _cancelPending(VfNavigationReason.cancelled);
    final entry = _lifecycle.current;
    return entry == null ? false : _closeEntry(entry.entry.id, result);
  }

  Future<bool> _closeEntry(VfRouteEntryId id, Object? result) async {
    final top = _lifecycle.entry(id);
    if (top == null || !identical(_lifecycle.current, top) || !_admitted) {
      return false;
    }
    await top.ready;
    final navigator = top.placement.navigatorKey.currentState;
    if (!identical(_lifecycle.current, top) ||
        !_admitted ||
        !top.visible ||
        !top.visuallyCurrent ||
        navigator == null ||
        !navigator.mounted ||
        !navigator.canPop()) {
      return false;
    }
    _cancelPending(VfNavigationReason.cancelled);
    await navigator.maybePop<Object?>(result);
    return _lifecycle.entry(id) == null;
  }

  /// Unmount the Flutter Router first, then dispose before closing its parent.
  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    if (!_firstCommit.isCompleted) _firstCommit.complete();
    _cancelPending(VfNavigationReason.routerClosed);
    await _parentCancellation.cancel();
    _native.routerDelegate.removeListener(_didCommit);
    _native.dispose();
    await _lifecycle.dispose();
  }

  void _scopeClosed() {
    if (!_firstCommit.isCompleted) _firstCommit.complete();
    _cancelPending(VfNavigationReason.scopeClosed);
    _lifecycle.retireAll(VfNavigationReason.scopeClosed);
  }

  bool get _admitted {
    if (_disposal != null || !_parent.isOpen) return false;
    try {
      return _session?.admission.isOpen ?? true;
    } on VfFailure {
      return false;
    }
  }

  _Intent _begin({RouteInformationState? nativeSource}) {
    _cancelPending(VfNavigationReason.superseded);
    return _pending = (
      id: VfNavigationIntentId(
        '${_lifecycle.namespace}-intent-${++_nextIntent}',
      ),
      cancellation: VfCancellationSignal(),
      stopped: Completer<VfNavigationReason>(),
      nativeSource: nativeSource,
    );
  }

  void _cancelPending(VfNavigationReason reason) {
    final pending = _pending;
    if (pending != null) {
      _forgetIntent(pending);
      pending.stopped.complete(reason);
      pending.cancellation.cancel();
      _settleNative(pending);
    }
    _nativeApproval = null;
    _finishDispatch(reason);
  }

  void _forgetIntent(_Intent intent) {
    if (identical(_pending?.cancellation, intent.cancellation)) {
      _pending = null;
      _pendingDestination = null;
    }
  }

  static void _settleNative(_Intent intent) {
    final result = intent.nativeSource?.completer;
    if (result != null && !result.isCompleted) result.complete();
  }

  void _cancelInvalidatedIntent() {
    final pending = _pending;
    final destination = _pendingDestination;
    if (pending == null || destination == null) return;
    if (!_preparedAncestorsLive(destination) ||
        !_nativeSourceCurrent(pending.nativeSource)) {
      _cancelPending(VfNavigationReason.superseded);
    }
  }

  bool _accepts(_Intent intent, VfSessionAdmission? session) =>
      !intent.cancellation.isCancelled &&
      _admitted &&
      (session?.isOpen ?? true);

  Future<void> _navigate(
    VfRoute request,
    _Operation operation, {
    _Intent? intent,
    VfNavigationSettlement<Object?>? settlement,
    Type resultType = dynamic,
    void Function(Object? Function(Object))? decodeWith,
  }) async {
    intent ??= _begin();
    try {
      _requireMounted();
      final imperativeBase = _portableBase(operation);
      final first = _prepare(
        request,
        resultType: resultType,
        imperativeBase: imperativeBase,
        useRetainedAncestors: operation != _Operation.reset,
      );
      final resolution = await _authorize(
        first,
        intent,
        imperativeBase: imperativeBase,
        useRetainedAncestors: operation != _Operation.reset,
      );
      if (resolution == null || !_accepts(intent, resolution.session)) {
        if (settlement != null) settlement.settle(await _rejection(intent));
        return;
      }

      final destination = resolution.destination;
      if (!_canDispatch(destination, _portableBase(operation))) {
        _lifecycle.record('guard_ancestor_changed');
        settlement?.settle(VfNavigationReason.superseded);
        return;
      }
      final leaf = destination.chain.last.prepared;
      final redirected =
          !resolution.keepsResult ||
          (first.chain.last.prepared.route.resultType != dynamic &&
              first.chain.last.prepared.route.resultType !=
                  leaf.route.resultType);
      if (redirected && settlement != null) {
        settlement.settle(VfNavigationReason.redirected);
        settlement = null;
        operation = _Operation.go;
      }
      if (resultType != dynamic &&
          leaf.route.resultType != dynamic &&
          leaf.route.resultType != resultType &&
          !redirected) {
        throw _wrongResultType;
      }
      decodeWith?.call(leaf.decodeResult);
      final current = _lifecycle.current;
      final transient = current?.addressable == false;
      if (operation == _Operation.push && current == null) {
        throw const VfFailure(
          code: 'route_stack_empty',
          operation: 'push',
          message: 'Use go to show a declared route before pushing another.',
        );
      }
      final replacingTop = operation == _Operation.replace && current != null;
      if ((operation == _Operation.push || replacingTop) &&
          current != null &&
          current.placement.navigatorId != destination.navigatorId) {
        throw const VfFailure(
          code: 'navigation_mount_mismatch',
          operation: 'navigate',
          message: 'Select the destination branch before pushing or replacing an entry.',
        );
      }

      final location = leaf.route.uri!;
      if (operation == _Operation.go &&
          !transient &&
          current?.route.uri == location &&
          current?.route.arguments == leaf.route.arguments) {
        return;
      }
      final token = NavigationRequest(
        leaf.route.arguments,
        expectsResult: false,
      );
      final approval = (
        intent: intent,
        resolution: resolution,
        extra: token,
        history: false,
      );
      _dispatch = (
        approval: approval,
        token: token,
        operation: operation,
        addressableReplacement: operation == _Operation.replace && !transient,
        settlement: settlement,
      );
      if (operation == _Operation.push) {
        _observeNative(
          _native.push<Object?>(location.toString(), extra: token),
          token,
        );
      } else if (replacingTop) {
        _observeNative(
          _native.pushReplacement<Object?>(location.toString(), extra: token),
          token,
        );
      } else {
        _native.go(location.toString(), extra: token);
      }
      if (!_mountedThroughVf) _watchCommit(token);
      await token.committed.future;
    } on Object catch (error) {
      final failure = error is VfFailure ? error : _engineRejected;
      if (identical(
        _dispatch?.approval.intent.cancellation,
        intent.cancellation,
      )) {
        _finishDispatch(VfNavigationReason.failed, failure: failure);
      }
      if (settlement == null) throw failure;
      settlement.settle(VfNavigationReason.failed, failure: failure);
    } finally {
      _forgetIntent(intent);
    }
  }

  RouteMatchList? _portableBase(_Operation operation) {
    final configuration = currentConfiguration;
    if (operation == _Operation.push) return configuration;
    if (operation == _Operation.replace &&
        configuration.isNotEmpty &&
        !configuration.isError) {
      // The outgoing top cannot supply a required ancestor to its replacement.
      return configuration.remove(configuration.last);
    }
    return null;
  }

  FutureOr<VfNavigationReason> _rejection(_Intent intent) {
    if (intent.stopped.isCompleted) return intent.stopped.future;
    if (!_parent.isOpen) return VfNavigationReason.scopeClosed;
    if (_disposal != null) return VfNavigationReason.routerClosed;
    return intent.cancellation.isCancelled
        ? VfNavigationReason.cancelled
        : VfNavigationReason.denied;
  }

  GlobalKey<NavigatorState> _branchKey(String shellId, String branchId) {
    final identity = '$shellId/$branchId';
    if (_branches.containsValue(identity)) {
      throw ArgumentError('Duplicate navigator $identity.');
    }
    final key = GlobalKey<NavigatorState>(debugLabel: identity);
    _branches[key] = identity;
    return key;
  }

  void _requireMounted() {
    if (!_admitted) {
      throw const VfFailure(
        code: 'router_closed',
        operation: 'navigate',
        message: 'Use a mounted router whose owner admits navigation.',
      );
    }
    if (_root.currentState == null && _routerContext?.mounted != true) {
      throw const VfFailure(
        code: 'router_not_mounted',
        operation: 'navigate',
        message: 'Mount the router configuration before navigating.',
      );
    }
  }

  GlobalKey<NavigatorState> get _root => _native.routerDelegate.navigatorKey;

  List<LocatedMatch> _locate(RouteMatchList configuration) =>
      RouteLifecycleObserver.locate(configuration, _root, _branches);

  GoRouterState _state(RouteMatch match, RouteMatchList matches) =>
      match.buildState(_native.configuration, matches, metadata: const {});

  Future<GuardResolution?> _authorize(
    PreparedDestination to,
    _Intent intent, {
    RouteMatchList? imperativeBase,
    bool useRetainedAncestors = true,
  }) => authorizeNavigation(
    first: to,
    resolve: (route) => _prepare(
      route,
      imperativeBase: imperativeBase,
      useRetainedAncestors: useRetainedAncestors,
    ),
    track: (candidate) {
      if (identical(_pending?.cancellation, intent.cancellation)) {
        _pendingDestination = candidate;
      }
    },
    id: intent.id,
    ticket: intent.cancellation,
    session: _session?.admission,
    legacy: _legacyGuard,
    guard: _admissionGuard,
    record: _lifecycle.record,
  );

  PreparedDestination _prepare(
    VfRoute request, {
    bool fromUrl = false,
    bool useRetainedAncestors = true,
    RouteMatchList? imperativeBase,
    Type resultType = dynamic,
  }) {
    final Uri uri;
    try {
      uri = RouteConfiguration.normalizeUri(
        request.uri ??
            Uri.parse(
              _native.namedLocation(
                request.name ?? (throw _invalidRoute),
                pathParameters: request.pathParameters,
                queryParameters: request.queryParameters,
              ),
            ),
      );
      if (uri.hasScheme || uri.hasAuthority || !uri.path.startsWith('/')) {
        throw _invalidRoute;
      }
    } on Object {
      _lifecycle.record('route_invalid', severity: 'warning');
      throw _invalidRoute;
    }
    final matches = _native.configuration.findMatch(uri);
    final located = _locate(matches);
    if (located.isEmpty || matches.isError) throw _invalidRoute;
    if (request.resultType != dynamic &&
        resultType != dynamic &&
        request.resultType != resultType) {
      throw _wrongResultType;
    }

    final retained = <RouteMatch, RouteInstance>{};
    if (imperativeBase != null && located.length > 1) {
      final ancestors = located
          .take(located.length - 1)
          .map((node) => node.match)
          .toList();
      var owner = _lifecycle.committedParent(
        ancestors,
        located.last.placement,
        _locate(imperativeBase),
      );
      if (owner == null) throw _missingParent;
      for (final ancestor in ancestors.reversed) {
        retained[ancestor] = owner!;
        owner = owner.parent;
      }
    }

    final chain = <PreparedMatch>[];
    for (final (index, node) in located.indexed) {
      final match = node.match;
      final definition = _definitions[match.route]!;
      final isLeaf = index == located.length - 1;
      final state = _state(match, matches);
      final localUri = isLeaf ? uri : Uri.parse(match.matchedLocation);
      final parameters = isLeaf
          ? state.pathParameters
          : _native.configuration.findMatch(localUri).pathParameters;
      if (isLeaf &&
          ((request.name != null && request.name != definition.name) ||
              !_matches(request.pathParameters, parameters) ||
              !_matches(request.queryParameters, uri.queryParameters))) {
        throw _invalidRoute;
      }
      final existing = _lifecycle.pageFor(state);
      final owner =
          retained[match] ??
          (!isLeaf &&
                  useRetainedAncestors &&
                  existing != null &&
                  existing.match == match &&
                  existing.placement == node.placement &&
                  existing.binding.scope.isOpen
              ? existing
              : null);
      final prepared =
          owner?.prepared ??
          definition.prepare(
            VfRoute(
              uri: localUri,
              name: definition.name,
              pathParameters: parameters,
              queryParameters: localUri.queryParameters,
              arguments: isLeaf ? request.arguments : null,
            ),
            fromUrl: !isLeaf || fromUrl,
            resultType: isLeaf
                ? (request.resultType != dynamic
                      ? request.resultType
                      : resultType)
                : dynamic,
            matchedPathParameters: parameters,
          );
      chain.add((
        match: match,
        placement: node.placement,
        ancestorId: owner?.entry.id,
        prepared: prepared,
      ));
    }
    return (
      chain: List.unmodifiable(chain),
      navigatorId: located.last.placement.navigatorId,
    );
  }

  bool _preparedAncestorsLive(PreparedDestination destination) {
    for (final match in destination.chain) {
      final id = match.ancestorId;
      if (id != null && !_sameAncestor(match, _lifecycle.entry(id))) {
        return false;
      }
    }
    return true;
  }

  static bool _sameAncestor(PreparedMatch expected, RouteInstance? actual) =>
      actual != null &&
      expected.ancestorId == actual.entry.id &&
      expected.match.route == actual.match.route &&
      expected.match.matchedLocation == actual.match.matchedLocation &&
      expected.placement == actual.placement &&
      actual.binding.scope.isOpen &&
      RouteLifecycleObserver.sameInputs(expected.prepared, actual.prepared);

  bool _matchesImperativeAncestors(
    PreparedDestination destination,
    RoutePlacement placement,
    Iterable<LocatedMatch> below,
  ) {
    final ancestors = destination.chain
        .take(destination.chain.length - 1)
        .toList();
    if (ancestors.isEmpty) return true;
    var owner = _lifecycle.committedParent(
      ancestors.map((node) => node.match).toList(),
      placement,
      below,
    );
    for (final ancestor in ancestors.reversed) {
      if (!_sameAncestor(ancestor, owner)) return false;
      owner = owner!.parent;
    }
    return true;
  }

  bool _canDispatch(PreparedDestination destination, RouteMatchList? base) =>
      _preparedAncestorsLive(destination) &&
      (base == null ||
          _matchesImperativeAncestors(
            destination,
            destination.chain.last.placement,
            _locate(base),
          ));

  static bool _matches(Map<String, String> given, Map<String, String> actual) =>
      given.entries.every((entry) => actual[entry.key] == entry.value);

  FutureOr<OnEnterResult> _onNativeEnter(
    BuildContext context,
    GoRouterState current,
    GoRouterState target,
    GoRouter router,
  ) {
    _routerContext = context;
    if (!_admitted) return const Block.stop();
    final approval = identical(target.extra, _dispatch?.token)
        ? _dispatch?.approval
        : _nativeApproval;
    if (approval != null &&
        identical(target.extra, approval.extra) &&
        target.extra is NavigationRequest) {
      if (target.error == null &&
          _accepts(approval.intent, approval.resolution.session) &&
          _preparedAncestorsLive(approval.resolution.destination) &&
          _matchesApproval(target, approval)) {
        return const Allow();
      }
      _finishDispatch(VfNavigationReason.failed, failure: _engineRejected);
      return const Block.stop();
    }
    final fromHistory = _history.isPlatformEntry;
    final state = _native.routeInformationProvider.value.state;
    if (target.extra is NavigationRequest &&
        !(state is RouteInformationState &&
            state.type == NavigatingType.restore)) {
      return const Block.stop();
    }
    if (target.error != null) {
      if (_dispatch != null) {
        _finishDispatch(VfNavigationReason.failed, failure: _engineRejected);
      }
      if (fromHistory && _lifecycle.current != null) return const Block.stop();
      return const Allow();
    }
    return _evaluateNative(context, target, fromHistory);
  }

  Future<OnEnterResult> _evaluateNative(
    BuildContext context,
    GoRouterState target,
    bool history,
  ) async {
    final raw = _native.routeInformationProvider.value.state;
    final source = history || raw is! RouteInformationState ? null : raw;
    final intent = _begin(nativeSource: source);
    final restored = source?.type == NavigatingType.restore
        ? source?.baseRouteMatchList
        : null;
    if (restored != null && !_retainsImperativeEntries(restored)) {
      return const Block.stop();
    }
    final restoringMatch = restored == null
        ? null
        : _locate(restored).lastOrNull?.match;
    final incoming = restoringMatch == null
        ? target
        : _state(restoringMatch, restored!);
    final extra = incoming.extra;
    final request = VfRoute(
      uri: incoming.uri,
      arguments: extra is NavigationRequest ? extra.arguments : extra,
    );
    try {
      final base = _nativeBase(source, restoringMatch);
      final prepared = _prepare(
        request,
        fromUrl: history || extra == null,
        useRetainedAncestors: !history,
        imperativeBase: base,
      );
      final resolution = await _authorize(
        prepared,
        intent,
        imperativeBase: base,
        useRetainedAncestors: !history,
      );
      if (!context.mounted || !_accepts(intent, resolution?.session)) {
        _settleNative(intent);
        return const Block.stop();
      }
      if (resolution == null) {
        _settleNative(intent);
        return _stopOrFallback(intent, target.uri);
      }
      if (!_nativeSourceCurrent(source) ||
          !_canDispatch(resolution.destination, base)) {
        _settleNative(intent);
        _forgetIntent(intent);
        return const Block.stop();
      }
      final destination = resolution.destination.chain.last.prepared.route;
      if (incoming.uri != destination.uri ||
          prepared.chain.last.prepared.route.arguments !=
              destination.arguments) {
        _settleNative(intent);
        return Block.then(() {
          if (!context.mounted ||
              !_accepts(intent, resolution.session) ||
              !_preparedAncestorsLive(resolution.destination)) {
            return;
          }
          final token = NavigationRequest(
            destination.arguments,
            expectsResult: false,
          );
          _nativeApproval = (
            intent: intent,
            resolution: resolution,
            extra: token,
            history: history,
          );
          if (history) _history.replaceNext(destination.uri!);
          _native.go(destination.uri.toString(), extra: token);
        });
      }
      _nativeApproval = (
        intent: intent,
        resolution: resolution,
        extra: extra,
        history: history,
      );
      return const Allow();
    } on VfFailure catch (failure) {
      _settleNative(intent);
      if (identical(failure, _missingParent)) {
        _lifecycle.record('navigation_parent_missing', severity: 'warning');
        return const Block.stop();
      }
      return _stopOrFallback(intent, target.uri);
    }
  }

  RouteMatchList? _nativeBase(
    RouteInformationState? source,
    RouteMatch? restoring,
  ) {
    final base = source?.baseRouteMatchList;
    if (source == null || base == null || base.isEmpty || base.isError) {
      return null;
    }
    switch (source.type) {
      case NavigatingType.push:
        return base;
      case NavigatingType.pushReplacement:
      case NavigatingType.replace:
        final below = base.remove(base.last);
        return below.isEmpty ? null : below;
      case NavigatingType.restore:
        return restoring is ImperativeRouteMatch
            ? base.remove(restoring)
            : null;
      case NavigatingType.go:
        return null;
    }
  }

  bool _nativeSourceCurrent(RouteInformationState? source) {
    final base = source?.baseRouteMatchList;
    if (base == null) return true;
    return source!.type == NavigatingType.restore
        ? _retainsImperativeEntries(base)
        : identical(base, currentConfiguration);
  }

  bool _retainsImperativeEntries(RouteMatchList restored) => _locate(restored)
      .every((node) {
        final match = node.match;
        return match is! ImperativeRouteMatch ||
            _lifecycle.ownsImperative(match);
      });

  OnEnterResult _stopOrFallback(_Intent intent, Uri attempted) {
    if (_lifecycle.current != null ||
        attempted.toString() == _fallbackLocation) {
      return const Block.stop();
    }
    return Block.then(() {
      if (!_accepts(intent, null) || _lifecycle.current != null) return;
      _history.replaceNext(Uri.parse(_fallbackLocation));
      _native.go(_fallbackLocation);
    });
  }

  static bool _matchesApproval(GoRouterState target, _Approval approval) =>
      target.uri ==
      approval.resolution.destination.chain.last.prepared.route.uri;

  bool _commitMatchesChain(
    RouteMatchList configuration,
    RouteMatch leaf,
    _Approval approval,
  ) {
    final actual = _locate(
      leaf is ImperativeRouteMatch ? leaf.matches : configuration,
    );
    final expected = approval.resolution.destination.chain;
    if (actual.length != expected.length) return false;
    for (final (index, node) in actual.indexed) {
      final match = expected[index].match;
      if (node.match.route != match.route ||
          node.match.matchedLocation != match.matchedLocation) {
        return false;
      }
    }
    if (leaf is ImperativeRouteMatch) {
      final nodes = _locate(configuration);
      return _matchesImperativeAncestors(
        approval.resolution.destination,
        nodes.last.placement,
        nodes.take(nodes.length - 1),
      );
    }
    for (final (index, node) in actual.indexed) {
      final ancestor = expected[index];
      if (ancestor.ancestorId != null &&
          !_sameAncestor(
            ancestor,
            _lifecycle.pageFor(_state(node.match, configuration)),
          )) {
        return false;
      }
    }
    return true;
  }

  _Approval? _approvalFor(RouteMatchList configuration, LocatedMatch? top) {
    if (top == null) return null;
    final leaf = _state(top.match, configuration);
    final dispatch = _dispatch;
    final candidate = dispatch != null && identical(dispatch.token, leaf.extra)
        ? dispatch.approval
        : _nativeApproval;
    if (candidate == null ||
        !identical(candidate.extra, leaf.extra) ||
        !_accepts(candidate.intent, candidate.resolution.session) ||
        !_preparedAncestorsLive(candidate.resolution.destination) ||
        !_matchesApproval(leaf, candidate) ||
        top.placement.navigatorId !=
            candidate.resolution.destination.navigatorId ||
        !_commitMatchesChain(configuration, top.match, candidate)) {
      return null;
    }
    return candidate;
  }

  void _didCommit() {
    if (!_firstCommit.isCompleted) _firstCommit.complete();
    if (!_admitted) return;
    final configuration = _native.routerDelegate.currentConfiguration;
    if (configuration.isError &&
        _nativeApproval == null &&
        _dispatch == null &&
        _lifecycle.current == null) {
      return;
    }
    final nodes = _locate(configuration);
    final top = nodes.lastOrNull;
    final leaf = top == null ? null : _state(top.match, configuration);
    final dispatch = _dispatch;
    final portable = dispatch != null && identical(dispatch.token, leaf?.extra);
    final approval = _approvalFor(configuration, top);
    _nativeApproval = null;
    final operation = portable ? dispatch.operation : null;
    final removal = switch (operation) {
      _Operation.replace => VfNavigationReason.replaced,
      _Operation.reset || _Operation.go => VfNavigationReason.reset,
      _ =>
        approval?.history == true
            ? VfNavigationReason.historyRemoved
            : VfNavigationReason.closed,
    };
    final leafMatch = approval?.resolution.destination.chain.last.match;
    final freshKey = operation == _Operation.replace
        ? top?.match.pageKey
        : null;
    final resetKeys = operation == _Operation.reset;

    try {
      _lifecycle.reconcile(
        nodes,
        prepare: (node) {
          final chain = approval?.resolution.destination.chain;
          if (chain == null) return null;
          final match = node.match;
          if (match is ImperativeRouteMatch) {
            return identical(match, top?.match) ? chain.last.prepared : null;
          }
          for (final entry in chain) {
            if (entry.match.route == match.route &&
                entry.match.matchedLocation == match.matchedLocation &&
                (leafMatch != entry.match ||
                    identical(node.match, top?.match))) {
              return entry.prepared;
            }
          }
          return null;
        },
        canBind: () =>
            approval != null &&
            _accepts(approval.intent, approval.resolution.session) &&
            _preparedAncestorsLive(approval.resolution.destination),
        extraFor: (match) =>
            identical(match, top?.match) || match is ImperativeRouteMatch
            ? _state(match, configuration).extra
            : null,
        imperativeAncestors: (match) {
          final chain = _locate(match.matches);
          return chain
              .take(chain.length - 1)
              .map((node) => node.match)
              .toList();
        },
        addressableReplacement: portable && dispatch.addressableReplacement
            ? top?.match.pageKey
            : null,
        removal: removal,
        generation: _session?.id,
        freshKey: freshKey,
        resetActive: resetKeys,
        settlement: approval != null && portable ? dispatch.settlement : null,
        settlementToken: dispatch?.token,
      );
    } on Object catch (error) {
      if (identical(_dispatch, dispatch)) {
        _finishDispatch(VfNavigationReason.failed, failure: _engineRejected);
      }
      _lifecycle.retireAll(VfNavigationReason.reset);
      if (error is VfFailure && error.code == 'navigation_admission_closed') {
        _lifecycle.record('route_admission_closed');
      } else {
        _lifecycle.record('route_binding_failed', severity: 'error');
      }
      _cancelInvalidatedIntent();
      return;
    }
    if (approval != null && !portable) {
      // The native engine now owns the result of this committed entry.
      _forgetIntent(approval.intent);
    }
    _cancelInvalidatedIntent();
    if (dispatch != null && identical(_dispatch, dispatch)) {
      if (approval != null &&
          portable &&
          top != null &&
          _lifecycle.current?.match.pageKey == top.match.pageKey) {
        if (dispatch.addressableReplacement) {
          _history.replaceNext(_lifecycle.current!.route.uri!);
        }
        _finishDispatch(null);
      } else {
        _finishDispatch(VfNavigationReason.failed, failure: _engineRejected);
      }
    }
  }

  void _watchCommit(NavigationRequest token) {
    // GoRouter may reject an equal/invalid/vetoed path without notifying its
    // delegate listeners. A dispatched VF ticket has no async redirect or exit
    // callback in the declared tree, so its commit is decided before the frame.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (identical(_dispatch?.token, token)) {
        _finishDispatch(VfNavigationReason.failed, failure: _engineRejected);
      }
    });
    binding.ensureVisualUpdate();
  }

  void _observeNative(Future<Object?> future, NavigationRequest token) {
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {
          if (identical(_dispatch?.token, token)) {
            _finishDispatch(
              VfNavigationReason.failed,
              failure: _engineRejected,
            );
          }
        },
      ),
    );
  }

  void _finishDispatch(VfNavigationReason? reason, {VfFailure? failure}) {
    final dispatch = _dispatch;
    if (dispatch == null) return;
    _dispatch = null;
    if (reason != null) {
      dispatch.approval.intent.cancellation.cancel();
      dispatch.settlement?.settle(reason, failure: failure);
      _lifecycle.record(
        'navigation_${reason.name}',
        severity: failure == null ? 'info' : 'warning',
      );
    }
    if (failure != null && dispatch.settlement == null) {
      dispatch.token.committed.completeError(failure);
    } else {
      dispatch.token.committed.complete();
    }
  }

  Page<Object?> _buildPage(
    BuildContext context,
    GoRouterState state,
    VfRouteDefinition definition,
  ) {
    final instance = _lifecycle.pageFor(state);
    final child = instance == null
        ? _fallback
        : instance.binding.bind(
            VfRouteVisibility(
              visibility: instance.visibility,
              child: Builder(
                builder: (context) {
                  if (!_admitted || (instance.removed && _session != null)) {
                    return _fallback;
                  }
                  return instance.prepared.build(
                    context,
                    instance.binding.scope,
                    instance.entry,
                    _closeEntry,
                  );
                },
              ),
            ),
          );
    final key = instance?.pageKey ?? state.pageKey;
    if (definition.transition == VfRouteTransition.fade) {
      return CustomTransitionPage<Object?>(
        key: key,
        name: state.name,
        child: child,
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      );
    }
    if (definition.transition == VfRouteTransition.none) {
      return NoTransitionPage<Object?>(
        key: key,
        name: state.name,
        child: child,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        context.findAncestorWidgetOfExactType<CupertinoApp>() != null) {
      return CupertinoPage<Object?>(key: key, name: state.name, child: child);
    }
    return MaterialPage<Object?>(key: key, name: state.name, child: child);
  }

  static const _missingParent = VfFailure(
    code: 'navigation_parent_missing',
    operation: 'navigate',
    message: 'Select the declared parent before pushing its nested page.',
  );

  static const _invalidRoute = VfFailure(
    code: 'invalid_route',
    operation: 'navigate',
    message: 'Provide a declared name or a matching absolute app URI.',
  );

  static const _wrongResultType = VfFailure(
    code: 'invalid_route_result',
    operation: 'navigate',
    message: 'Use the result type declared by the destination.',
  );

  static const _engineRejected = VfFailure(
    code: 'navigation_engine_rejected',
    operation: 'navigate',
    message: 'The engine did not commit the authorized route entry.',
  );
}
