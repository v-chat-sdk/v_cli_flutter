# vf_i18n

`vf_i18n` provides keyed localization through the portable `VfLocalization` API. Supply flat string maps or compose independently maintained catalogs by namespace. Flutter owns locale and widget updates, and Intl supplies locale-specific plural rules.

## Create a catalog

```dart
import 'package:flutter/widgets.dart';
import 'package:vf_i18n/vf_i18n.dart';

final catalog = TranslationCatalog(
  fallbackLocale: 'en',
  translations: {
    'en': {'greeting': 'Hello, {name}!', 'continue': 'Continue'},
    'ar': {'greeting': 'مرحبًا، {name}!'},
  },
);

final VfLocalization localization = catalog.forLocale(const Locale('ar', 'EG'));
final greeting = localization.translate('greeting', values: {'name': 'نور'});
final continueLabel = localization.translate('continue'); // Continue
```

Locale tags accept a language, an optional script, and an optional region. Matching normalizes case and accepts hyphens or underscores. Variants and extensions are outside this catalog format. Construction rejects malformed tags, duplicate normalized locales, and a fallback locale without its own catalog. The catalog copies the maps so a later caller mutation cannot change a lookup.

Each requested locale tries its exact tag, then its language and script, then its language. Explicitly configured default locale selection happens after the requested locales have been tried in preference order. A missing translation key checks the same parent chain for the selected locale, then the default locale and its parents. Sibling regions and scripts are skipped. An empty translation is valid. When every catalog misses a key, `translate` returns that key unchanged.

Interpolation replaces `{name}`-style tokens with non-null values using `toString()`. Token names start with an ASCII letter or underscore and may also contain digits. Substitution runs once, so braces and dollar signs in values stay literal. Missing and null values leave their tokens visible. Use doubled braces such as `{{name}}` to display literal braces. Results are plain strings suitable for Flutter `Text`.

## Compose catalogs and translate plurals

```dart
final shopCatalog = TranslationCatalog.modular(
  fallbackLocale: 'en',
  modules: [
    (
      namespace: 'shop',
      translations: {
        'en': {
          'cart': {
            'items': (plural: {'one': '{count} item', 'other': '{count} items'}),
          },
        },
      },
    ),
  ],
);

final itemLabel = shopCatalog.forLocale(const Locale('en')).translate(
  'shop.cart.items',
  values: {'count': 2},
);
```

The modular constructor combines namespaces and nested segments into dotted keys. It rejects duplicate namespaces, colliding keys within a locale, and cyclic maps. Pass existing flat messages through its optional `translations` argument. Plural messages require an `other` form and a finite numeric `count`. Intl selects the form using the locale that supplied the message, including fallback translations. `VfLocalizationModule.declare(catalog: shopCatalog)` installs the catalog through the canonical provider declaration.

## Use Flutter locales and text direction

When assembling a Flutter shell from a started VF runtime, call
`VfLocalizationModule.resolveMount(runtime)` for the delegates, supported
locales, and locale resolution callback. A registered catalog supplies these
values. A replacement that supplies only `VfLocalization` gets the English
fallback delegate. Pass `includeWidgetsDirection: true` to include VF's widgets
direction delegate before the translation delegate.

```dart
final widgetsDirection = KeyedLocalization.widgetsDirectionDelegate(
  (locale) => locale.languageCode == 'ar'
      ? TextDirection.rtl
      : TextDirection.ltr,
);

Widget localizedApp(Locale? selectedLocale) => WidgetsApp(
  color: const Color(0xFF202020),
  locale: selectedLocale,
  supportedLocales: catalog.supportedLocales,
  localeListResolutionCallback: catalog.localeListResolutionCallback,
  localizationsDelegates: [catalog.delegate, widgetsDirection],
  builder: (context, _) => Text(
    KeyedLocalization.of(context).translate(
      'greeting',
      values: {'name': 'نور'},
    ),
  ),
);
```

Pass the selected locale from app-owned state and rebuild the app to switch it at runtime. Pass `null` to follow platform preferences. `KeyedLocalization.of(context)` subscribes to the nearest Flutter localization scope and returns the portable resource. It throws a `StateError` if the delegate is missing. To replace a catalog, rebuild with the new catalog's delegates, supported locales, and resolution callback. Each lookup obtained with `forLocale` stays bound to its original catalog and locale.

Flutter supplies inherited `Directionality` through its widgets localization delegate. If your app already uses Flutter's global localization delegates, pair them with `catalog.delegate`. For apps that use Flutter's default English widget labels, the optional `widgetsDirectionDelegate` lets the app supply a stable direction mapping for its resolved locales. Framework labels and application translations have their own delegates.

Use `KeyedLocalization.saveLocale` and `KeyedLocalization.restoreLocale` with app-owned `VfStorage` and a preference key. They preserve the exact requested language, script, and region independently of theme. Pass `null` to `saveLocale` to remove the preference and follow the platform again.

## Verification

The host tests exercise flat and modular catalogs, collision and cycle rejection, script-aware fallback, all six Arabic plural forms, and live English/Arabic direction changes. The locale restoration test uses an in-memory `VfStorage` across fresh widget mounts. [GetX-inspired coverage](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/regression_tests/getx/README.md)

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/keyed_localization_test.dart test/modular_catalog_test.dart
```

