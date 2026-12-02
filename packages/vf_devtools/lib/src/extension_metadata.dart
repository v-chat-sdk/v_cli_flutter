/// Protocol and asset-carrier constants for the VF DevTools extension.
const int vfDevtoolsProtocolVersion = 1;

/// Debug service extension method for session handshake.
const String vfDevtoolsSessionMethod = 'ext.vf.session';

/// Debug service extension method for bounded snapshot reads.
const String vfDevtoolsSnapshotMethod = 'ext.vf.snapshot';

/// Debug service extension method for bounded event pagination.
const String vfDevtoolsEventsMethod = 'ext.vf.events';

/// Default page size for bounded event reads.
const int vfDevtoolsDefaultEventsLimit = 50;

/// Maximum page size enforced by the runtime dispatcher and DevTools UI.
const int vfDevtoolsMaxEventsLimit = 100;

/// Canonical VF runtime snapshot namespaces recognized by DevTools alongside
/// any additional module namespaces surfaced by the runtime.
const List<String> vfDevtoolsCanonicalNamespaces = <String>[
  'vf.flutter',
  'vf.scopes',
  'vf.dependencies',
  'vf.controllers',
  'vf.state',
];

/// Static metadata describing the `vf_devtools` development-only asset carrier.
final class VfDevtoolsExtensionMetadata {
  const VfDevtoolsExtensionMetadata({
    required this.name,
    required this.version,
    required this.issueTracker,
    required this.materialIconCodePoint,
    required this.requiresConnection,
    required this.configRelativePath,
    required this.buildRelativePath,
    required this.htmlMarker,
  });

  final String name;
  final String version;
  final String issueTracker;
  final int materialIconCodePoint;
  final bool requiresConnection;
  final String configRelativePath;
  final String buildRelativePath;
  final String htmlMarker;

  String get identifier => '${name.toLowerCase()}_$version';
}

/// Canonical metadata for the `vf_devtools` extension carrier.
const VfDevtoolsExtensionMetadata vfDevtoolsExtensionMetadata =
    VfDevtoolsExtensionMetadata(
      name: 'vf_devtools',
      version: '0.1.0-dev.1',
      issueTracker: 'https://github.com/v-chat-sdk/v_cli_flutter/issues',
      materialIconCodePoint: 0xe86f,
      requiresConnection: true,
      configRelativePath: 'extension/devtools/config.yaml',
      buildRelativePath: 'extension/devtools/build',
      htmlMarker: 'VF-DEVTOOLS-EXTENSION-v1',
    );
