abstract interface class VfLocalization {
  String get locale;
  String translate(String key, {Map<String, Object?> values = const {}});
}
