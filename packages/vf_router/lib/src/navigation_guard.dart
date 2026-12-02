import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_flutter/navigation_adapter.dart';

import 'route_instance.dart';

typedef PreparedMatch = ({
  RouteMatch match,
  RoutePlacement placement,
  VfRouteEntryId? ancestorId,
  VfPreparedRoute prepared,
});

typedef PreparedDestination = ({List<PreparedMatch> chain, String navigatorId});

typedef GuardResolution = ({
  PreparedDestination destination,
  VfSessionAdmission? session,
  bool keepsResult,
});

Future<GuardResolution?> authorizeNavigation({
  required PreparedDestination first,
  required PreparedDestination Function(VfRoute) resolve,
  required void Function(PreparedDestination) track,
  required VfNavigationIntentId id,
  required VfCancellationSignal ticket,
  required VfSessionAdmission? session,
  required VfNavigationGuard? legacy,
  required VfAsyncNavigationGuard? guard,
  required void Function(String) record,
}) async {
  var candidate = first;
  var keepsResult = true;
  final visited = <Uri?>{};
  while (!ticket.isCancelled && (session?.isOpen ?? true)) {
    track(candidate);
    final leaf = candidate.chain.last.prepared.route;
    if (visited.length == 6 || !visited.add(leaf.uri)) {
      record('guard_redirect_loop');
      throw const VfFailure(
        code: 'guard_redirect_loop',
        operation: 'navigate',
        message: 'A navigation guard repeated a location or exceeded five redirects.',
      );
    }

    final VfGuardDecision? decision;
    try {
      decision = await _untilCancelled(
        guard?.call(
              VfGuardRequest(
                id: id,
                navigatorId: candidate.navigatorId,
                chain: candidate.chain.map((match) => match.prepared.route),
                session: session,
                cancellation: ticket,
              ),
            ) ??
            const VfGuardDecision.allow(),
        ticket,
      );
    } on Object {
      if (ticket.isCancelled || !(session?.isOpen ?? true)) return null;
      record('guard_failed');
      throw _guardFailed;
    }
    if (decision == null || ticket.isCancelled || !(session?.isOpen ?? true)) {
      break;
    }

    var evaluated = decision;
    if (evaluated.action == VfGuardAction.allow && legacy != null) {
      for (final match in candidate.chain) {
        try {
          final verdict = await _untilCancelled(
            legacy(match.prepared.route),
            ticket,
          );
          if (verdict == null ||
              ticket.isCancelled ||
              !(session?.isOpen ?? true)) {
            record('guard_superseded');
            return null;
          }
          evaluated = switch (verdict.action) {
            VfGuardAction.allow => const VfGuardDecision.allow(),
            VfGuardAction.deny => const VfGuardDecision.deny(),
            VfGuardAction.redirect => VfGuardDecision.redirect(
              verdict.to ?? (throw _missingDestination),
              preservesResult: true,
            ),
          };
        } on Object catch (failure) {
          if (ticket.isCancelled || !(session?.isOpen ?? true)) return null;
          if (identical(failure, _missingDestination)) {
            throw _missingDestination;
          }
          record('guard_failed');
          throw _guardFailed;
        }
        if (evaluated.action != VfGuardAction.allow) break;
      }
    }

    switch (evaluated.action) {
      case VfGuardAction.allow:
        return (
          destination: candidate,
          session: session,
          keepsResult: keepsResult,
        );
      case VfGuardAction.deny:
        record('guard_denied');
        return null;
      case VfGuardAction.redirect:
        record('guard_redirected');
        keepsResult = keepsResult && evaluated.preservesResult;
        candidate = resolve(evaluated.to ?? (throw _missingDestination));
    }
  }
  record('guard_superseded');
  return null;
}

FutureOr<T?> _untilCancelled<T>(
  FutureOr<T> response,
  VfCancellationSignal ticket,
) {
  if (response is! Future<T>) return response;
  return Future.any<T?>([response, ticket.cancelled.then((_) => null)]);
}

const _guardFailed = VfFailure(
  code: 'guard_failed',
  operation: 'navigate',
  message: 'The navigation guard could not complete.',
);

const _missingDestination = VfFailure(
  code: 'guard_destination_missing',
  operation: 'navigate',
  message: 'Provide a destination when redirecting navigation.',
);

/// Keeps browser history on the authorized addressable base. The GoRouter
/// delegate and parser still own matching, native commands and Flutter Back.
final class RouteHistory extends RouteInformationProvider {
  RouteHistory(this._source, this._base);

  final GoRouteInformationProvider _source;
  final Uri Function() _base;
  Uri? _reported;
  Uri? _replace;
  RouteInformation? _lastPlatformInput;

  bool get isPlatformEntry => identical(_source.value, _lastPlatformInput);

  void replaceNext(Uri uri) => _replace = uri;

  @override
  RouteInformation get value {
    final input = _source.value;
    if (!kIsWeb || input.state is RouteInformationState) return input;
    _lastPlatformInput = input;
    _reported = input.uri;
    // A restored engine match list may contain transient entries and memory.
    // Feed only the address to the same parser and admission pipeline.
    return RouteInformation(uri: input.uri);
  }

  @override
  void addListener(VoidCallback listener) => _source.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _source.removeListener(listener);

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    if (!kIsWeb) {
      _source.routerReportsNewRouteInformation(routeInformation, type: type);
      return;
    }

    final uri = _base();
    final replace =
        _reported == null ||
        _replace == uri ||
        isPlatformEntry ||
        type == RouteInformationReportingType.neglect;
    _replace = null;
    if (_reported == uri) return;
    _reported = uri;
    unawaited(SystemNavigator.selectMultiEntryHistory());
    unawaited(
      SystemNavigator.routeInformationUpdated(
        uri: uri,
        state: const {'vf': 1},
        replace: replace,
      ),
    );
  }
}
