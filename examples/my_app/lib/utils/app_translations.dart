const _english = {
  'starter.environment': 'Environment',
  'starter.storageNamespace': 'Namespace',
  'increment': 'Increment',
  'appearance.theme': 'Theme',
  'appearance.theme.system': 'System theme',
  'appearance.theme.light': 'Light',
  'appearance.theme.dark': 'Dark',
  'appearance.language': 'Language',
  'appearance.language.system': 'System language',
  'appearance.saveError': 'Could not save preference.',
};

const appTranslations = <String, Map<String, String>>{
  'en': _english,
  'ar': {
    'starter.environment': 'البيئة',
    'starter.storageNamespace': 'مساحة التخزين',
    'increment': 'زيادة',
    'appearance.theme': 'المظهر',
    'appearance.theme.system': 'مظهر النظام',
    'appearance.theme.light': 'فاتح',
    'appearance.theme.dark': 'داكن',
    'appearance.language': 'اللغة',
    'appearance.language.system': 'لغة النظام',
    'appearance.saveError': 'تعذر حفظ التفضيل.',
  },
};

String appDefaultLabel(String key) => _english[key] ?? key;

String appLocalizedLabel(String key, {String? languageTag}) {
  if (languageTag != null && languageTag.isNotEmpty) {
    final normalized = languageTag.replaceAll('_', '-').toLowerCase();
    final parts = normalized.split('-');
    for (var length = parts.length; length > 0; length--) {
      final candidate = parts.sublist(0, length).join('-');
      for (final entry in appTranslations.entries) {
        if (entry.key.replaceAll('_', '-').toLowerCase() == candidate) {
          final translated = entry.value[key];
          if (translated != null) return translated;
        }
      }
    }
  }
  return appDefaultLabel(key);
}
