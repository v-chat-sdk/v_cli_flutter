import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_i18n/vf_i18n.dart';

void main() {
  final catalog = TranslationCatalog(
    fallbackLocale: 'en-US',
    translations: {
      'en': {'fallbackParent': 'English parent'},
      'en-US': {'fallback': 'Default', 'order': 'Default first'},
      'zh': {'language': 'Chinese', 'order': 'Language'},
      'zh-Hant': {'script': 'Traditional', 'order': 'Script'},
      'zh-Hant-TW': {'order': 'Exact', 'blank': ''},
      'zh-Hans': {'script': 'Simplified'},
      'ar': {'order': 'ترجمة'},
    },
  );

  test('uses exact, script, language, and default keys in order', () {
    final VfLocalization localization = catalog.forLocale(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      ),
    );

    expect(localization.locale, 'zh-Hant-TW');
    expect(localization.translate('order'), 'Exact');
    expect(localization.translate('script'), 'Traditional');
    expect(localization.translate('language'), 'Chinese');
    expect(localization.translate('fallback'), 'Default');
    expect(localization.translate('fallbackParent'), 'English parent');
    expect(localization.translate('blank'), '');
    expect(localization.translate('missing'), 'missing');
  });

  test('selects script and language parents without borrowing siblings', () {
    final traditional = catalog.forLocale(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'HK',
      ),
    );
    final chinese = catalog.forLocale(const Locale('zh', 'HK'));
    final unsupported = catalog.forLocale(const Locale('fr', 'CA'));

    expect(traditional.locale, 'zh-Hant');
    expect(traditional.translate('order'), 'Script');
    expect(chinese.locale, 'zh');
    expect(chinese.translate('order'), 'Language');
    expect(chinese.translate('script'), 'script');
    expect(unsupported.locale, 'en-US');
    expect(unsupported.translate('order'), 'Default first');
  });

  test('resolves preferred locales in order and has a fixed default', () {
    final resolve = catalog.localeListResolutionCallback;
    final supported = catalog.supportedLocales;

    expect(resolve(null, supported), const Locale('en', 'US'));
    expect(resolve(const [], supported), const Locale('en', 'US'));
    expect(
      resolve(const [Locale('fr'), Locale('ar', 'EG')], supported),
      const Locale('ar'),
    );
    expect(
      resolve(const [Locale('zh', 'HK'), Locale('en', 'US')], supported),
      const Locale('zh'),
    );
  });

  test('interpolates literal values once and preserves unresolved tokens', () {
    final localization = TranslationCatalog(
      fallbackLocale: 'en',
      translations: {
        'en': {
          'message': '{name} {score} {missing} {nullValue} {{name}} {0}',
          'repeated': '{name}/{name}',
        },
      },
    ).forLocale(const Locale('en'));
    const values = {'name': r'$1 {score}', 'score': 0, 'nullValue': null};

    expect(
      localization.translate('message', values: values),
      r'$1 {score} 0 {missing} {nullValue} {name} {0}',
    );
    expect(
      localization.translate('repeated', values: values),
      r'$1 {score}/$1 {score}',
    );
    expect(
      localization.translate('missing-{name}', values: values),
      'missing-{name}',
    );
  });

  test('normalizes locale tags and owns an immutable catalog snapshot', () {
    final messages = {'greeting': 'Hello'};
    final translations = {'EN_us': messages};
    final immutable = TranslationCatalog(
      fallbackLocale: 'en-US',
      translations: translations,
    );
    messages['greeting'] = 'Changed';
    translations.clear();

    expect(immutable.supportedLocales, const [Locale('en', 'US')]);
    expect(
      immutable.forLocale(const Locale('en', 'US')).translate('greeting'),
      'Hello',
    );
    expect(() => immutable.supportedLocales.clear(), throwsUnsupportedError);
  });

  test('rejects malformed, duplicate, and absent default locale tags', () {
    TranslationCatalog make(Map<String, Map<String, String>> translations) =>
        TranslationCatalog(fallbackLocale: 'en', translations: translations);

    for (final tag in ['en--US', 'en-US-extra', 'en_US.UTF-8', ' en', 'e']) {
      expect(() => make({'en': {}, tag: {}}), throwsFormatException);
    }
    expect(
      () => make({'en': {}, 'en-us': {}, 'EN_US': {}}),
      throwsArgumentError,
    );
    expect(() => make({'en': {}, 'iw': {}, 'he': {}}), throwsArgumentError);
    expect(() => make({'ar': {}}), throwsArgumentError);
  });

  testWidgets('changes translations and inherited direction on locale change', (
    tester,
  ) async {
    var selectedLocale = const Locale('en', 'US');
    var activeCatalog = catalog;
    late StateSetter update;
    final directionDelegate = KeyedLocalization.widgetsDirectionDelegate(
      (locale) =>
          locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
    );
    final content = Builder(
      builder: (context) =>
          Text(KeyedLocalization.of(context).translate('order')),
    );

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return WidgetsApp(
            color: const Color(0xFF000000),
            locale: selectedLocale,
            supportedLocales: activeCatalog.supportedLocales,
            localeListResolutionCallback:
                activeCatalog.localeListResolutionCallback,
            localizationsDelegates: [activeCatalog.delegate, directionDelegate],
            builder: (context, _) => content,
          );
        },
      ),
    );

    BuildContext expectTranslation(String message, TextDirection direction) {
      final text = find.text(message);
      expect(text, findsOneWidget);
      final context = tester.element(text);
      expect(Directionality.of(context), direction);
      expect(tester.widget<Text>(text).textDirection, isNull);
      return context;
    }

    final context = expectTranslation('Default first', TextDirection.ltr);
    expect(KeyedLocalization.of(context).locale, 'en-US');

    update(() => selectedLocale = const Locale('ar', 'EG'));
    await tester.pump();
    final arabicContext = expectTranslation('ترجمة', TextDirection.rtl);
    expect(KeyedLocalization.of(arabicContext).locale, 'ar');
    expect(Localizations.localeOf(arabicContext), const Locale('ar'));

    update(() {
      activeCatalog = TranslationCatalog(
        fallbackLocale: 'ar',
        translations: {
          'ar': {'order': 'ترجمة جديدة'},
        },
      );
    });
    await tester.pump();
    expectTranslation('ترجمة جديدة', TextDirection.rtl);

    update(() {
      activeCatalog = catalog;
      selectedLocale = const Locale('en', 'US');
    });
    await tester.pump();
    expectTranslation('Default first', TextDirection.ltr);
  });
}
