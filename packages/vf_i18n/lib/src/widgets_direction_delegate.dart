part of 'translation_catalog.dart';

final class _WidgetsDirectionDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _WidgetsDirectionDelegate(this._directionForLocale);

  final TextDirection Function(Locale) _directionForLocale;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) => SynchronousFuture(
    _DirectionalWidgetsLocalizations(_directionForLocale(locale)),
  );

  @override
  bool shouldReload(_WidgetsDirectionDelegate old) =>
      old._directionForLocale != _directionForLocale;
}
