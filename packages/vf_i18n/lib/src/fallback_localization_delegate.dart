part of 'localization_module.dart';

final class _FallbackLocalizationDelegate
    extends LocalizationsDelegate<VfLocalization> {
  const _FallbackLocalizationDelegate(this._localization);

  final VfLocalization _localization;

  @override
  bool isSupported(Locale locale) => locale == const Locale('en');

  @override
  Future<VfLocalization> load(Locale locale) =>
      SynchronousFuture(_localization);

  @override
  bool shouldReload(_FallbackLocalizationDelegate old) =>
      !identical(old._localization, _localization);
}
