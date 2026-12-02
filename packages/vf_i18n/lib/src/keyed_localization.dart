part of 'translation_catalog.dart';

/// A translation lookup bound to one resolved catalog locale.
final class KeyedLocalization implements VfLocalization {
  const KeyedLocalization._(this._catalog, this._locale);

  static final _tokens = RegExp(r'\{\{|\}\}|\{([a-zA-Z_][a-zA-Z0-9_]*)\}');

  final TranslationCatalog _catalog;
  final Locale _locale;

  /// Reads the nearest portable localization resource and tracks its updates.
  static VfLocalization of(BuildContext context) =>
      Localizations.of<VfLocalization>(context, VfLocalization) ??
      (throw StateError(
        'Register a VfLocalization delegate above this widget.',
      ));

  /// Supplies direction for apps using Flutter's default English widget labels.
  ///
  /// Uses Intl's script-sensitive direction unless [directionForLocale]
  /// overrides it. Apps with Flutter's global widgets localizations can use
  /// that delegate directly.
  static LocalizationsDelegate<WidgetsLocalizations> widgetsDirectionDelegate([
    TextDirection Function(Locale)? directionForLocale,
  ]) => _WidgetsDirectionDelegate(directionForLocale ?? _localeDirection);

  static TextDirection _localeDirection(Locale locale) =>
      Bidi.isRtlLanguage(locale.toLanguageTag())
      ? TextDirection.rtl
      : TextDirection.ltr;

  /// Reads the app's explicit selection from [preferences].
  ///
  /// An absent value returns null so Flutter can follow platform preferences.
  /// A malformed stored value throws [FormatException].
  static Future<Locale?> restoreLocale(
    VfStorage preferences, {
    required String key,
  }) async {
    final value = await preferences.read(key);
    if (value == null) return null;
    if (value is! String) {
      throw const FormatException('Expected a stored locale tag.');
    }
    return TranslationCatalog._parseLocale(value);
  }

  /// Persists the app's exact selection, including script and region.
  ///
  /// The caller owns the preference key and app state. Pass null to remove the
  /// preference and follow platform locales.
  static Future<void> saveLocale(
    VfStorage preferences, {
    required String key,
    required Locale? locale,
  }) async {
    if (locale == null) {
      await preferences.remove(key);
    } else {
      final canonical = TranslationCatalog._parseLocale(locale.toLanguageTag());
      await preferences.write(key, canonical.toLanguageTag());
    }
  }

  @override
  String get locale => _locale.toLanguageTag();

  /// Translates [key], returning the original key if every catalog misses.
  ///
  /// Named `{tokens}` with non-null values are replaced literally in one pass.
  /// Doubled braces render a literal brace. Plural messages require a finite
  /// numeric `count` and use the locale that supplied the message.
  @override
  String translate(String key, {Map<String, Object?> values = const {}}) {
    final match = _catalog._lookup(_locale, key);
    if (match == null) return key;

    final message = match.message;
    final template = message is String
        ? message
        : _selectPlural(key, message as _PluralMessage, match.locale, values);
    return template.replaceAllMapped(_tokens, (match) {
      final name = match[1];
      if (name == null) return match[0]![0];
      return values[name]?.toString() ?? match[0]!;
    });
  }

  static String _selectPlural(
    String key,
    _PluralMessage message,
    Locale locale,
    Map<String, Object?> values,
  ) {
    final count = values['count'];
    if (count is! num || !count.isFinite) {
      throw ArgumentError.value(
        count,
        'count',
        'Plural "$key" needs a finite count.',
      );
    }
    final category = Intl.pluralLogic(
      count,
      zero: 'zero',
      one: 'one',
      two: 'two',
      few: 'few',
      many: 'many',
      other: 'other',
      locale: locale.toLanguageTag(),
      useExplicitNumberCases: false,
    );
    return message.plural[category] ?? message.plural['other']!;
  }
}
