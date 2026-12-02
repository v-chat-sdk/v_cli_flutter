import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart' show VfStorage;
import 'package:vf_i18n/vf_i18n.dart';

void main() {
  final catalog = TranslationCatalog.modular(
    fallbackLocale: 'en-US',
    translations: {
      'en': {'app.title': 'Shop'},
      'en-US': {},
    },
    modules: [
      (
        namespace: 'shop',
        translations: {
          'en': {
            'cart': {
              'title': 'Cart',
              'items': (
                plural: {'one': '{count} item', 'other': '{count} items'},
              ),
            },
          },
          'ar': {
            'cart': {
              'title': 'السلة',
              'items': (
                plural: {
                  'zero': 'السلة فارغة',
                  'one': 'عنصر واحد',
                  'two': 'عنصران',
                  'few': '{count} عناصر',
                  'many': '{count} عنصرًا',
                  'other': '{count} عنصر',
                },
              ),
            },
          },
          'zh': {'common': '中文'},
          'zh-Hant': {'script': '繁體', 'onlyTraditional': '專用'},
          'zh-Hant-TW': {'region': '臺灣'},
          'zh-Hans-CN': {'region': '中国'},
        },
      ),
      (
        namespace: 'account',
        translations: {
          'EN_us': {'title': 'Account'},
          'ar': {'title': 'الحساب'},
        },
      ),
    ],
  );

  test('merges namespaces and retains legacy flat keys and key fallback', () {
    final arabic = catalog.forLocale(const Locale('ar', 'EG'));
    expect(arabic.locale, 'ar');
    expect(arabic.translate('shop.cart.title'), 'السلة');
    expect(arabic.translate('account.title'), 'الحساب');
    expect(arabic.translate('app.title'), 'Shop');
    expect(arabic.translate('shop.absent'), 'shop.absent');
    expect(
      catalog.forLocale(const Locale('en', 'US')).translate('account.title'),
      'Account',
    );
  });

  test('uses the message locale for plurals and supports six Arabic forms', () {
    final arabic = catalog.forLocale(const Locale('ar'));
    for (final (count, expected) in [
      (0, 'السلة فارغة'),
      (1, 'عنصر واحد'),
      (2, 'عنصران'),
      (3, '3 عناصر'),
      (11, '11 عنصرًا'),
      (100, '100 عنصر'),
    ]) {
      expect(
        arabic.translate('shop.cart.items', values: {'count': count}),
        expected,
      );
    }

    final traditional = catalog.forLocale(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      ),
    );
    expect(
      traditional.translate('shop.cart.items', values: {'count': 1}),
      '1 item',
    );
    expect(
      traditional.translate('shop.cart.items', values: {'count': 2}),
      '2 items',
    );
    expect(() => arabic.translate('shop.cart.items'), throwsArgumentError);
    expect(
      () => arabic.translate('shop.cart.items', values: {'count': double.nan}),
      throwsArgumentError,
    );
  });

  test('checks the CLDR category, falling back to other when absent', () {
    final local = TranslationCatalog.modular(
      fallbackLocale: 'ar',
      modules: [
        (
          namespace: 'cart',
          translations: {
            'ar': {
              'items': (plural: {'few': 'few', 'other': 'other'}),
            },
            'fr': {
              'items': (
                plural: {'zero': 'zero', 'one': 'one', 'other': 'other'},
              ),
            },
          },
        ),
      ],
    );
    expect(
      local
          .forLocale(const Locale('ar'))
          .translate('cart.items', values: {'count': 2}),
      'other',
    );
    expect(
      local
          .forLocale(const Locale('fr'))
          .translate('cart.items', values: {'count': 0}),
      'one',
    );
  });

  test('snapshots nested module maps and plural forms', () {
    final forms = {'other': '{count} items'};
    final cart = <String, Object?>{'items': (plural: forms)};
    final local = TranslationCatalog.modular(
      fallbackLocale: 'en',
      modules: [
        (
          namespace: 'shop',
          translations: {
            'en': {'cart': cart},
          },
        ),
      ],
    );
    forms['other'] = 'changed';
    cart.clear();
    expect(
      local
          .forLocale(const Locale('en'))
          .translate('shop.cart.items', values: {'count': 3}),
      '3 items',
    );
  });

  test(
    'rejects collisions after normalization and rejects dotted segments',
    () {
      const english = {
        'en': {'item': 'Apple'},
      };
      expect(
        () => TranslationCatalog.modular(
          fallbackLocale: 'en',
          modules: [
            (namespace: 'shop', translations: english),
            (
              namespace: 'shop',
              translations: const {
                'ar': {'other': 'تفاحة'},
              },
            ),
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => TranslationCatalog.modular(
          fallbackLocale: 'en',
          translations: const {
            'EN': {'shop.item': 'Flat'},
          },
          modules: [(namespace: 'shop', translations: english)],
        ),
        throwsArgumentError,
      );
      expect(
        () => TranslationCatalog.modular(
          fallbackLocale: 'en',
          modules: [
            (namespace: 'shop', translations: const {'en': {}, 'EN': {}}),
          ],
        ),
        throwsArgumentError,
      );
      for (final (namespace, values) in [
        ('shop.cart', <String, Object?>{'item': 'Apple'}),
        (
          'shop',
          <String, Object?>{
            'cart': {'item.name': 'Apple'},
          },
        ),
        ('shop', <String, Object?>{'': 'Apple'}),
      ]) {
        expect(
          () => TranslationCatalog.modular(
            fallbackLocale: 'en',
            modules: [
              (namespace: namespace, translations: {'en': values}),
            ],
          ),
          throwsArgumentError,
        );
      }
    },
  );

  test('rejects malformed message leaves and plural forms', () {
    for (final value in [
      null,
      1,
      ['first'],
      (plural: {'one': 'one'}),
      (plural: {'other': 'other', 'some': 'invalid'}),
    ]) {
      expect(
        () => TranslationCatalog.modular(
          fallbackLocale: 'en',
          modules: [
            (
              namespace: 'shop',
              translations: {
                'en': {'item': value},
              },
            ),
          ],
        ),
        throwsArgumentError,
      );
    }
  });

  test('rejects cyclic resource trees', () {
    final tree = <String, Object?>{};
    tree['self'] = tree;
    expect(
      () => TranslationCatalog.modular(
        fallbackLocale: 'en',
        modules: [
          (namespace: 'shop', translations: {'en': tree}),
        ],
      ),
      throwsArgumentError,
    );
  });

  testWidgets(
    'a live keyed locale switch inherits English and Arabic direction',
    (tester) async {
      final locale = ValueNotifier(const Locale('en', 'US'));
      addTearDown(locale.dispose);
      final directionDelegate = KeyedLocalization.widgetsDirectionDelegate();
      final content = Builder(
        builder: (context) =>
            Text(KeyedLocalization.of(context).translate('shop.cart.title')),
      );
      await tester.pumpWidget(
        ValueListenableBuilder(
          valueListenable: locale,
          builder: (_, selected, _) => WidgetsApp(
            color: const Color(0xFF000000),
            locale: selected,
            supportedLocales: catalog.supportedLocales,
            localeListResolutionCallback: catalog.localeListResolutionCallback,
            localizationsDelegates: [catalog.delegate, directionDelegate],
            builder: (_, _) => content,
          ),
        ),
      );
      expect(
        Directionality.of(tester.element(find.text('Cart'))),
        TextDirection.ltr,
      );
      locale.value = const Locale('ar', 'EG');
      await tester.pump();
      expect(
        Directionality.of(tester.element(find.text('السلة'))),
        TextDirection.rtl,
      );
    },
  );

  testWidgets(
    'restores the selected script and region independently of theme',
    (tester) async {
      final storage = _MemoryPreferences();
      const localeKey = 'settings.locale';
      const themeKey = 'settings.theme';
      const traditional = Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      );
      const simplified = Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hans',
        countryCode: 'CN',
      );

      Future<void> mountFromPreferences() async {
        final selected = await KeyedLocalization.restoreLocale(
          storage,
          key: localeKey,
        );
        final dark = storage.read(themeKey) == 'dark';
        await tester.pumpWidget(
          WidgetsApp(
            color: const Color(0xFF000000),
            locale: selected,
            supportedLocales: catalog.supportedLocales,
            localeListResolutionCallback: catalog.localeListResolutionCallback,
            localizationsDelegates: [
              catalog.delegate,
              KeyedLocalization.widgetsDirectionDelegate(),
            ],
            builder: (context, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                platformBrightness: dark ? Brightness.dark : Brightness.light,
              ),
              child: Builder(
                builder: (context) {
                  final localization = KeyedLocalization.of(context);
                  return Text(
                    [
                      Localizations.localeOf(context).toLanguageTag(),
                      MediaQuery.platformBrightnessOf(context).name,
                      localization.translate('shop.region'),
                      localization.translate('shop.common'),
                      localization.translate('shop.onlyTraditional'),
                      localization.translate('account.title'),
                    ].join('/'),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await KeyedLocalization.saveLocale(
        storage,
        key: localeKey,
        locale: traditional,
      );
      storage.write(themeKey, 'light');
      await mountFromPreferences();
      expect(find.text('zh-Hant-TW/light/臺灣/中文/專用/Account'), findsOneWidget);

      storage.write(themeKey, 'dark');
      await mountFromPreferences();
      expect(find.text('zh-Hant-TW/dark/臺灣/中文/專用/Account'), findsOneWidget);
      expect(storage.read(localeKey), 'zh-Hant-TW');

      await KeyedLocalization.saveLocale(
        storage,
        key: localeKey,
        locale: simplified,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await mountFromPreferences();
      expect(
        find.text('zh-Hans-CN/dark/中国/中文/shop.onlyTraditional/Account'),
        findsOneWidget,
      );
      expect(storage.read(localeKey), 'zh-Hans-CN');
      expect(storage.read(themeKey), 'dark');
    },
  );

  test(
    'persists the requested locale rather than its catalog parent',
    () async {
      final storage = _MemoryPreferences();
      const key = 'settings.locale';
      const locale = Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'HK',
      );
      await KeyedLocalization.saveLocale(storage, key: key, locale: locale);
      expect(storage.read(key), 'zh-Hant-HK');
      final restored = await KeyedLocalization.restoreLocale(storage, key: key);
      expect(restored, locale);
      expect(catalog.forLocale(restored!).locale, 'zh-Hant');

      await KeyedLocalization.saveLocale(storage, key: key, locale: null);
      expect(await KeyedLocalization.restoreLocale(storage, key: key), isNull);
      storage.write(key, 'zh-Hant--TW');
      await expectLater(
        KeyedLocalization.restoreLocale(storage, key: key),
        throwsFormatException,
      );
    },
  );
}

final class _MemoryPreferences implements VfStorage {
  final _values = <String, Object?>{};

  @override
  Object? read(String key) => _values[key];

  @override
  void write(String key, Object? value) => _values[key] = value;

  @override
  void remove(String key) => _values.remove(key);
}
