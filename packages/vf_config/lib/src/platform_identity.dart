import 'package:vf_contracts/vf_contracts.dart' show VfTarget;

export 'package:vf_contracts/vf_contracts.dart' show VfTarget;

/// Compatibility name for the canonical six application targets.
typedef VfPlatformTarget = VfTarget;

/// Returns the origin (`scheme://host[:port]`) for an `http` or `https` [uri],
/// omitting userinfo, path, query, and fragment, or `null` if invalid.
/// Numeric IPv6 hosts are normalized to a bracketed Web origin.
String? safeUriOrigin(Uri uri) {
  final host = uri.host;
  if (!uri.hasScheme || host.isEmpty) {
    return null;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    return null;
  }
  final originHost = host.contains(':') || host.startsWith('[')
      ? _canonicalIpv6Host(host)
      : host.toLowerCase();
  if (originHost == null) return null;
  final isDefaultPort =
      !uri.hasPort ||
      (scheme == 'http' && uri.port == 80) ||
      (scheme == 'https' && uri.port == 443);
  return isDefaultPort
      ? '$scheme://$originHost'
      : '$scheme://$originHost:${uri.port}';
}

String? _canonicalIpv6Host(String host) {
  final List<int> bytes;
  try {
    bytes = Uri.parseIPv6Address(host);
  } on FormatException {
    return null;
  }

  final words = [
    for (var i = 0; i < bytes.length; i += 2) (bytes[i] << 8) | bytes[i + 1],
  ];
  var zeroStart = 0;
  var longestStart = 0;
  var longestLength = 1;
  for (var i = 0; i < words.length; i++) {
    if (words[i] != 0) {
      zeroStart = i + 1;
      continue;
    }
    final length = i - zeroStart + 1;
    if (length > longestLength) {
      longestStart = zeroStart;
      longestLength = length;
    }
  }

  // Hexadecimal words also match browser serialization of IPv4-mapped IPv6.
  final hex = words.map((word) => word.toRadixString(16));
  if (longestLength == 1) return '[${hex.join(':')}]';
  final left = hex.take(longestStart).join(':');
  final right = hex.skip(longestStart + longestLength).join(':');
  return '[$left::$right]';
}

/// Immutable native or Web identity associated with an app environment.
final class VfPlatformIdentity {
  const VfPlatformIdentity({
    required this.target,
    this.applicationId,
    this.displayName,
    this.flavor,
    this.webOrigin,
    this.keychainAccessGroup,
  });

  final VfTarget target;
  final String? applicationId;
  final String? displayName;
  final String? flavor;
  final Uri? webOrigin;
  final String? keychainAccessGroup;

  /// Normalized primary identifier for uniqueness checks.
  String get canonicalId {
    if (target == VfTarget.web) {
      return normalizedWebOrigin ?? '';
    }
    return applicationId?.trim() ?? '';
  }

  /// Normalized Web origin (`scheme://host[:port]`) when [webOrigin] is valid.
  String? get normalizedWebOrigin =>
      webOrigin == null ? null : safeUriOrigin(webOrigin!);

  VfPlatformIdentity copyWith({
    VfTarget? target,
    String? applicationId,
    String? displayName,
    String? flavor,
    Uri? webOrigin,
    String? keychainAccessGroup,
  }) => VfPlatformIdentity(
    target: target ?? this.target,
    applicationId: applicationId ?? this.applicationId,
    displayName: displayName ?? this.displayName,
    flavor: flavor ?? this.flavor,
    webOrigin: webOrigin ?? this.webOrigin,
    keychainAccessGroup: keychainAccessGroup ?? this.keychainAccessGroup,
  );

  /// Returns a safe, non-secret diagnostic representation using known metadata.
  Map<String, Object?> toSafeMap() {
    final origin = normalizedWebOrigin;
    return Map<String, Object?>.unmodifiable({
      'target': target.name,
      if (applicationId != null) 'applicationId': applicationId!.trim(),
      if (displayName != null) 'displayName': displayName!.trim(),
      if (flavor != null) 'flavor': flavor!.trim(),
      'webOrigin': ?origin,
    });
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VfPlatformIdentity &&
          target == other.target &&
          applicationId == other.applicationId &&
          displayName == other.displayName &&
          flavor == other.flavor &&
          webOrigin == other.webOrigin &&
          keychainAccessGroup == other.keychainAccessGroup;

  @override
  int get hashCode => Object.hash(
    target,
    applicationId,
    displayName,
    flavor,
    webOrigin,
    keychainAccessGroup,
  );

  @override
  String toString() =>
      'VfPlatformIdentity(target: ${target.name}, applicationId: $applicationId, flavor: $flavor, webOrigin: $normalizedWebOrigin)';
}
