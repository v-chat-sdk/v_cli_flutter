/// Validated project-relative location for generated feature sources and tests.
final class TemplateLayout {
  factory TemplateLayout({String featureRoot = 'features'}) {
    final segments = featureRoot.split('/');
    final segment = RegExp(r'^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$');
    final windowsDevice = RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])$');
    if (featureRoot.length > 80 ||
        segments.length > 4 ||
        segments.any(
          (part) =>
              part.length > 40 ||
              !segment.hasMatch(part) ||
              windowsDevice.hasMatch(part),
        ) ||
        const {
          'framework',
          'lib',
          'test',
          'integration_test',
        }.contains(segments.first)) {
      throw const FormatException(
        'Use a safe relative feature root, such as src/areas.',
      );
    }
    return TemplateLayout._(featureRoot);
  }

  const TemplateLayout._(this.featureRoot);

  static const standard = TemplateLayout._('features');

  factory TemplateLayout.fromJson(Object? value) {
    if (value is! Map || value.length != 1 || value['featureRoot'] is! String) {
      throw const FormatException(
        'A template layout requires only featureRoot.',
      );
    }
    return TemplateLayout(featureRoot: value['featureRoot'] as String);
  }

  final String featureRoot;

  String get sourceRoot => 'lib/$featureRoot';
  String get testRoot => 'test/$featureRoot';

  Map<String, Object?> toJson() => {'featureRoot': featureRoot};
}
