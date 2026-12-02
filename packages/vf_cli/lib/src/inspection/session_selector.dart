import 'inspection_exception.dart';
import 'session_descriptor.dart';
import 'session_store.dart';
import 'session_summary.dart';

/// Filter criteria for selecting one local VF diagnostic session.
final class SessionFilter {
  const SessionFilter({
    this.appId,
    this.environment,
    this.instanceId,
    this.sessionId,
  });

  final String? appId;
  final String? environment;
  final String? instanceId;
  final String? sessionId;

  bool matches(SessionDescriptor descriptor) {
    final id = descriptor.identity;
    if (appId != null && id.appId != appId) return false;
    if (environment != null && id.environment != environment) return false;
    if (instanceId != null && id.instanceId != instanceId) return false;
    if (sessionId != null && id.sessionId != sessionId) return false;
    return true;
  }
}

/// Discovers and selects local `.vf/sessions` descriptors without exposing
/// debug endpoints or authentication tokens in public listings.
final class SessionSelector {
  const SessionSelector(this.store);

  final SessionStore store;

  /// Lists active, non-expired session summaries matching [filter].
  Future<List<SessionSummary>> list({
    SessionFilter filter = const SessionFilter(),
  }) async {
    final scan = await store.scan();
    return scan.active
        .where(filter.matches)
        .map((descriptor) => descriptor.toSummary())
        .toList(growable: false);
  }

  /// Resolves exactly one active descriptor matching [filter].
  ///
  /// Throws [InspectionErrorCode.staleSession] when an explicit filter matches
  /// only expired descriptors, [InspectionErrorCode.ambiguousSession] when
  /// multiple active descriptors match, or [InspectionErrorCode.sessionNotFound]
  /// when no active descriptor matches.
  Future<SessionDescriptor> select({
    SessionFilter filter = const SessionFilter(),
  }) async {
    final scan = await store.scan();
    final activeMatches = scan.active.where(filter.matches).toList();
    if (activeMatches.length == 1) {
      return activeMatches.single;
    }
    if (activeMatches.length > 1) {
      throw const InspectionException(
        InspectionErrorCode.ambiguousSession,
        'Multiple active VF sessions matched. Specify --session, --instance, or --env.',
      );
    }
    final expiredMatches = scan.expired.where(filter.matches);
    if (expiredMatches.isNotEmpty) {
      throw const InspectionException(
        InspectionErrorCode.staleSession,
        'The requested VF session descriptor has expired.',
      );
    }
    throw const InspectionException(
      InspectionErrorCode.sessionNotFound,
      'No active VF session matched the selection.',
    );
  }
}
