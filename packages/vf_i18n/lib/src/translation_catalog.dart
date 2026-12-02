import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show Bidi, Intl;
import 'package:vf_contracts/vf_contracts.dart';

part 'keyed_localization.dart';
part 'keyed_localizations_delegate.dart';
part 'widgets_direction_delegate.dart';
part 'directional_widgets_localizations.dart';

typedef _PluralMessage = ({Map<String, String> plural});

/// Immutable translations indexed by language, optional script, and region.
final class TranslationCatalog {
  factory TranslationCatalog({
    required Map<String, Map<String, String>> translations,
    required String fallbackLocale,
  }) => TranslationCatalog._(
    _normalizeLocales(translations),
    _parseLocale(fallbackLocale),
  );

  /// Composes independent [modules] with distinct namespaces.
  ///
  /// Nested segments flatten to dotted keys such as `shop.cart.title`.
  /// Namespaces and segments must be nonempty, trimmed, and contain no dots.
  /// Legacy [translations] retain their literal keys. Duplicate keys in the
  /// same normalized locale, duplicate module namespaces, and cyclic maps
  /// are rejected.
  ///
  /// A leaf is a string or a `(plural: <String, String>{...})` record.
  /// Plurals use CLDR categories and require an `other` form. Supply a finite
  /// numeric `count` to [KeyedLocalization.translate] to select a form.
  factory TranslationCatalog.modular({
    required String fallbackLocale,
    required Iterable<
      ({String namespace, Map<String, Map<String, Object?>> translations})
    >
    modules,
    Map<String, Map<String, String>> translations = const {},
  }) {
    final catalogs = _normalizeLocales(translations).map(
      (locale, messages) => MapEntry(locale, Map<String, Object>.of(messages)),
    );
    final namespaces = <String>{};
    for (final module in modules) {
      final namespace = module.namespace;
      _validateSegment(namespace);
      if (!namespaces.add(namespace)) {
        throw ArgumentError('Duplicate translation namespace: $namespace');
      }
      for (final entry in _normalizeLocales(module.translations).entries) {
        final messages = catalogs.putIfAbsent(entry.key, () => {});
        _flatten(
          namespace,
          entry.value,
          messages,
          entry.key,
          Set<Map<String, Object?>>.identity(),
        );
      }
    }
    return TranslationCatalog._(catalogs, _parseLocale(fallbackLocale));
  }

  TranslationCatalog._(
    Map<Locale, Map<String, Object>> translations,
    this.fallbackLocale,
  ) : _translations = Map.unmodifiable(
        translations.map(
          (locale, messages) =>
              MapEntry(locale, Map<String, Object>.unmodifiable(messages)),
        ),
      ),
      supportedLocales = List.unmodifiable(translations.keys) {
    if (!_translations.containsKey(fallbackLocale)) {
      throw ArgumentError(
        'The fallback locale ${fallbackLocale.toLanguageTag()} needs a catalog.',
      );
    }
  }

  static const _pluralCategories = {
    'zero',
    'one',
    'two',
    'few',
    'many',
    'other',
  };

  static final _localePattern = RegExp(
    r'^([a-zA-Z]{2,8})(?:[-_]([a-zA-Z]{4}))?(?:[-_]([a-zA-Z]{2}|[0-9]{3}))?$',
  );

  final Map<Locale, Map<String, Object>> _translations;

  /// The exact configured locale used when all requested locales are unknown.
  final Locale fallbackLocale;

  /// The catalog locales, in declaration order.
  final List<Locale> supportedLocales;

  /// Registers the portable [VfLocalization] resource with Flutter.
  late final LocalizationsDelegate<VfLocalization> delegate =
      _KeyedLocalizationsDelegate(this);

  /// Resolves Flutter's preferred locales with the catalog's fallback rules.
  ///
  /// Use this callback together with [supportedLocales].
  LocaleListResolutionCallback get localeListResolutionCallback =>
      (preferredLocales, _) => _resolve(preferredLocales ?? const []);

  /// Creates an immutable translation lookup for the resolved [locale].
  KeyedLocalization forLocale(Locale locale) =>
      KeyedLocalization._(this, _resolve([locale]));

  Locale _resolve(Iterable<Locale> preferredLocales) {
    for (final preferred in preferredLocales) {
      for (final candidate in _localeChain(preferred)) {
        if (_translations.containsKey(candidate)) return candidate;
      }
    }
    return fallbackLocale;
  }

  ({Locale locale, Object message})? _lookup(Locale locale, String key) {
    final candidates = {
      ..._localeChain(locale),
      ..._localeChain(fallbackLocale),
    };
    for (final candidate in candidates) {
      final message = _translations[candidate]?[key];
      if (message != null) return (locale: candidate, message: message);
    }
    return null;
  }

  static Map<Locale, T> _normalizeLocales<T>(Map<String, T> translations) {
    final normalized = <Locale, T>{};
    for (final entry in translations.entries) {
      final locale = _parseLocale(entry.key);
      if (normalized.containsKey(locale)) {
        throw ArgumentError(
          'Duplicate catalog locale: ${locale.toLanguageTag()}',
        );
      }
      normalized[locale] = entry.value;
    }
    return normalized;
  }

  static void _flatten(
    String prefix,
    Map<String, Object?> tree,
    Map<String, Object> messages,
    Locale locale,
    Set<Map<String, Object?>> ancestors,
  ) {
    if (!ancestors.add(tree)) {
      throw ArgumentError(
        'Cyclic translations at "$prefix" for ${locale.toLanguageTag()}.',
      );
    }
    for (final entry in tree.entries) {
      _validateSegment(entry.key);
      final key = '$prefix.${entry.key}';
      final value = entry.value;
      if (value is Map<String, Object?>) {
        _flatten(key, value, messages, locale, ancestors);
        continue;
      }
      if (messages.containsKey(key)) {
        throw ArgumentError(
          'Duplicate translation "$key" for ${locale.toLanguageTag()}.',
        );
      }
      messages[key] = switch (value) {
        String text => text,
        (plural: final Map<String, String> forms) => _snapshotPlural(
          key,
          forms,
        ),
        _ => throw ArgumentError(
          'Translation "$key" must be a string, nested map, or plural record.',
        ),
      };
    }
    ancestors.remove(tree);
  }

  static void _validateSegment(String segment) {
    if (segment.isEmpty || segment.trim() != segment || segment.contains('.')) {
      throw ArgumentError.value(
        segment,
        'segment',
        'Use a nonempty trimmed namespace or key segment without dots.',
      );
    }
  }

  static _PluralMessage _snapshotPlural(String key, Map<String, String> forms) {
    if (!forms.containsKey('other') ||
        forms.keys.any((category) => !_pluralCategories.contains(category))) {
      throw ArgumentError(
        'Plural "$key" requires other and accepts only CLDR plural categories.',
      );
    }
    return (plural: Map.unmodifiable(forms));
  }

  static Iterable<Locale> _localeChain(Locale locale) sync* {
    yield locale;
    final language = locale.languageCode;
    final script = locale.scriptCode;
    if (script != null && locale.countryCode != null) {
      yield Locale.fromSubtags(languageCode: language, scriptCode: script);
    }
    if (script != null || locale.countryCode != null) {
      yield Locale(language);
    }
  }

  static Locale _parseLocale(String tag) {
    final match = _localePattern.firstMatch(tag);
    if (match == null || match.end != tag.length) {
      throw FormatException(
        'Expected a language, optional script and region.',
        tag,
      );
    }

    final script = match[2];
    return Locale.fromSubtags(
      languageCode: match[1]!.toLowerCase(),
      scriptCode: script == null
          ? null
          : script[0].toUpperCase() + script.substring(1).toLowerCase(),
      countryCode: match[3]?.toUpperCase(),
    );
  }
}
