/// Explicit, credential-free target selection for `ext.vf.session`.
final class VfSessionTarget {
  const VfSessionTarget({
    required this.appId,
    required this.environment,
    this.expectedInstanceId,
    this.expectedSessionId,
  });

  final String appId;
  final String environment;
  final String? expectedInstanceId;
  final String? expectedSessionId;

  bool get isValid => appId.trim().isNotEmpty && environment.trim().isNotEmpty;

  /// Parses optional non-credential selection hints from a URL query string.
  ///
  /// Transport endpoints and tokens are intentionally ignored; DevTools owns
  /// the authorized VM Service connection.
  static VfSessionTarget? tryFromUri(Uri uri) {
    final appId = uri.queryParameters['appId']?.trim() ?? '';
    final environment = uri.queryParameters['environment']?.trim() ?? '';
    if (appId.isEmpty || environment.isEmpty) {
      return null;
    }
    final instanceId = uri.queryParameters['instanceId']?.trim();
    final sessionId = uri.queryParameters['sessionId']?.trim();
    return VfSessionTarget(
      appId: appId,
      environment: environment,
      expectedInstanceId: instanceId == null || instanceId.isEmpty
          ? null
          : instanceId,
      expectedSessionId: sessionId == null || sessionId.isEmpty
          ? null
          : sessionId,
    );
  }
}
