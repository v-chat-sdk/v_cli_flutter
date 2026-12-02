import 'dart:convert';

import 'diagnostic_field_policy.dart';

/// Application-approved previews for local HTTP debugging.
final class VfHttpTracePolicy {
  VfHttpTracePolicy({
    Set<String> pathSegments = const {},
    Set<String> parameterNames = const {},
    Set<String> fieldNames = const {},
    Set<String> labels = const {},
  }) : _pathSegments = _approved(pathSegments, isVfDiagnosticId),
       _parameterNames = _approved(parameterNames, isVfDiagnosticFieldName),
       _fieldNames = _approved(fieldNames, isVfDiagnosticFieldName),
       _labels = _approved(labels, isVfDiagnosticId);

  static const namespace = 'vf.http_trace';
  static const requestEvent = 'http_request_trace';
  static const responseEvent = 'http_response_trace';
  static const maxBodyBytes = 1024;
  static const maxFields = 8;
  static const requestKeys = {
    'adapter',
    'requestId',
    'method',
    'pathSegments',
    'parameters',
    'requestType',
    'requestBytes',
    'requestFields',
    'truncated',
  };
  static const responseKeys = {
    'adapter',
    'requestId',
    'method',
    'statusCode',
    'responseType',
    'responseBytes',
    'responseFields',
    'truncated',
  };

  final Set<String> _pathSegments;
  final Set<String> _parameterNames;
  final Set<String> _fieldNames;
  final Set<String> _labels;

  /// Reads public launch defines only when tracing was explicitly enabled.
  static VfHttpTracePolicy? fromEnvironment() {
    if (!const bool.fromEnvironment('VF_HTTP_TRACE')) return null;
    return VfHttpTracePolicy(
      pathSegments: _list(const String.fromEnvironment('VF_HTTP_TRACE_PATHS')),
      parameterNames: _list(
        const String.fromEnvironment('VF_HTTP_TRACE_PARAMS'),
      ),
      fieldNames: _list(const String.fromEnvironment('VF_HTTP_TRACE_FIELDS')),
      labels: _list(const String.fromEnvironment('VF_HTTP_TRACE_LABELS')),
    );
  }

  List<String> pathPreview(Uri uri) => uri.path.length > 2048
      ? const []
      : [
          for (final segment in uri.pathSegments.take(maxFields))
            _pathSegments.contains(segment) ? segment : 'redacted',
        ];

  List<Map<String, Object?>> parameterPreview(Uri uri) {
    if (_parameterNames.isEmpty || uri.query.length > 2048) return const [];
    final values = uri.queryParametersAll;
    return [
      for (final name in _parameterNames)
        for (final value in (values[name] ?? const <String>[]).take(maxFields))
          ?_row(name, _parameterValue(value)),
    ].take(maxFields).toList(growable: false);
  }

  List<Map<String, Object?>> bodyPreview(List<int> bytes, String? contentType) {
    if (!canPreviewBody(bytes.length, contentType)) {
      return const [];
    }
    try {
      final Object? decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) return const [];
      return [for (final name in _fieldNames) ?_row(name, decoded[name])];
    } on FormatException {
      return const [];
    }
  }

  bool canPreviewBody(int? length, String? contentType) =>
      _fieldNames.isNotEmpty &&
      (length == null || (length > 0 && length <= maxBodyBytes)) &&
      mediaType(contentType) == 'json';

  /// Reduces a media type to a fixed public label.
  static String mediaType(String? header) {
    final type = header?.split(';').first.trim().toLowerCase();
    if (type == null || type.isEmpty) return 'none';
    if (type == 'application/json' || type.endsWith('+json')) return 'json';
    if (type == 'application/x-www-form-urlencoded' ||
        type.startsWith('multipart/')) {
      return 'form';
    }
    if (type.startsWith('text/')) return 'text';
    return type == 'application/octet-stream' ? 'binary' : 'other';
  }

  static Object _parameterValue(String value) => switch (value) {
    'true' => true,
    'false' => false,
    _ => value.length <= 16 ? int.tryParse(value, radix: 10) ?? value : value,
  };

  Map<String, Object?>? _row(String name, Object? value) => switch (value) {
    int() when value >= 0 && value <= 9007199254740991 => {
      'name': name,
      'count': value,
    },
    bool() => {'name': name, 'enabled': value},
    String() when _labels.contains(value) => {'name': name, 'label': value},
    _ => null,
  };

  static Set<String> _approved(
    Set<String> values,
    bool Function(String) accepts,
  ) => Set.unmodifiable(values.take(32).where(accepts).take(maxFields));

  static Set<String> _list(String value) =>
      value.split(',').take(32).map((item) => item.trim()).toSet();
}
