part of 'translation_catalog.dart';

final class _KeyedLocalizationsDelegate
    extends LocalizationsDelegate<VfLocalization> {
  const _KeyedLocalizationsDelegate(this._catalog);

  final TranslationCatalog _catalog;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<VfLocalization> load(Locale locale) =>
      SynchronousFuture(_catalog.forLocale(locale));

  @override
  bool shouldReload(_KeyedLocalizationsDelegate old) =>
      old._catalog != _catalog;
}
