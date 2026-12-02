import 'package:dio/dio.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

import 'dio_http_client.dart';
import 'http_auth_policy.dart';
import 'session_http_refresh.dart';

/// Canonical declaration for the Dio-backed HTTP client.
abstract final class VfHttpModule {
  static const id = 'http';
  static const key = VfKey<VfHttpClient>();
  static const capability = vfHttpCapability;
  static const downloadProgressKey = VfKey<VfHttpProgressClient>();

  /// The progress binding for the given named client.
  static VfKey<VfHttpProgressClient> downloadProgressKeyFor(String qualifier) {
    _validateQualifier(qualifier);
    return VfKey<VfHttpProgressClient>(qualifier: qualifier);
  }

  /// The download progress capability for the given named client.
  static VfCapabilityKey<VfHttpProgressClient> downloadProgressCapabilityFor(
    String qualifier,
  ) {
    _validateQualifier(qualifier);
    return VfCapabilityKey<VfHttpProgressClient>(
      '${vfHttpDownloadProgressCapability.id}.$qualifier',
    );
  }

  /// The session HTTP capability for the given named client.
  static VfCapabilityKey<VfHttpClient> sessionCapabilityFor(String qualifier) {
    _validateQualifier(qualifier);
    return VfCapabilityKey<VfHttpClient>(
      '${vfHttpSessionCapability.id}.$qualifier',
    );
  }

  static final _invalidQualifierCharacter = RegExp(r'[\s\x00-\x1f\x7f-\x9f]');

  /// The DI key for a named client.
  static VfKey<VfHttpClient> keyFor(String qualifier) {
    _validateQualifier(qualifier);
    return VfKey<VfHttpClient>(qualifier: qualifier);
  }

  /// The capability key for the same named client.
  static VfCapabilityKey<VfHttpClient> capabilityFor(String qualifier) {
    _validateQualifier(qualifier);
    return VfCapabilityKey<VfHttpClient>('$id.$qualifier');
  }

  /// Declares a runtime-owned HTTP client at [baseUri].
  ///
  /// A non-null [qualifier] is an exact, nonempty token without whitespace
  /// or control characters. It identifies the same client in DI and capability
  /// resolution.
  ///
  /// Set [exposeDownloadProgress] to declare download progress as part of this
  /// activation unit. Supplying session authority and auth policy similarly
  /// declares session HTTP for the same client.
  static VfModule declare({
    required Uri baseUri,
    String? qualifier,
    VfDiagnosticWriter? diagnostics,
    VfSessionHttpRefresh? session,
    VfHttpAuthPolicy? authPolicy,
    Iterable<Interceptor> interceptors = const [],
    bool exposeDownloadProgress = false,
  }) {
    final capabilityKey = qualifier == null
        ? capability
        : capabilityFor(qualifier);
    final bindingKey = qualifier == null
        ? key
        : VfKey<VfHttpClient>(qualifier: qualifier);
    final moduleId = capabilityKey.id;
    final progressBinding = qualifier == null
        ? downloadProgressKey
        : downloadProgressKeyFor(qualifier);
    final progressCapability = qualifier == null
        ? vfHttpDownloadProgressCapability
        : downloadProgressCapabilityFor(qualifier);
    final sessionCapability = qualifier == null
        ? vfHttpSessionCapability
        : sessionCapabilityFor(qualifier);
    return VfModule(
      moduleId,
      providedCapabilities: {
        capabilityKey: bindingKey,
        if (exposeDownloadProgress) progressCapability: progressBinding,
        if (session != null && authPolicy != null)
          sessionCapability: bindingKey,
      },
      registrations: [
        VfRegistration<VfHttpClient>.singleton(
          bindingKey,
          (context) => VfDioHttpClient(
            baseOptions: BaseOptions(baseUrl: baseUri.toString()),
            ownerCancellation: context.scope.cancellation,
            diagnostics: diagnostics,
            moduleId: moduleId,
            session: session,
            authPolicy: authPolicy,
            interceptors: interceptors,
          ),
          bindingId: moduleId,
          dispose: (client) => (client as VfDioHttpClient).close(force: true),
        ),
        if (exposeDownloadProgress)
          VfRegistration<VfHttpProgressClient>.singleton(
            progressBinding,
            (context) async =>
                await context.resolve(bindingKey) as VfHttpProgressClient,
            bindingId: progressCapability.id,
          ),
      ],
      // A valid client acquires its transport on first use. Retain startup
      // rejection for a partial authentication declaration on active modules.
      initialize: (session == null) == (authPolicy == null)
          ? null
          : (_) => throw ArgumentError(
              'Session HTTP requires both authority and policy.',
            ),
    );
  }

  static void _validateQualifier(String qualifier) {
    if (qualifier.isEmpty || _invalidQualifierCharacter.hasMatch(qualifier)) {
      throw ArgumentError(
        'Use a nonempty HTTP qualifier without whitespace or control characters.',
      );
    }
  }
}
