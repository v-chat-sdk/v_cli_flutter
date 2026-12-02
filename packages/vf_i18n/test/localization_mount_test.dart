import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_i18n/vf_i18n.dart';

void main() {
  final catalog = TranslationCatalog(
    fallbackLocale: 'en',
    translations: {
      'en': {'greeting': 'Hello'},
      'ar': {'greeting': 'مرحبًا'},
    },
  );

  testWidgets('the official mount uses the catalog and optional direction', (
    tester,
  ) async {
    final runtime = await VfRuntime.start(
      target: 'web',
      modules: [VfLocalizationModule.declare(catalog: catalog)],
    );
    addTearDown(runtime.close);

    final VfLocalizationMount defaultMount =
        await VfLocalizationModule.resolveMount(runtime);
    expect(defaultMount.localizationsDelegates.single, same(catalog.delegate));

    final mount = await VfLocalizationModule.resolveMount(
      runtime,
      includeWidgetsDirection: true,
    );
    expect(mount.localizationsDelegates, [
      isA<LocalizationsDelegate<WidgetsLocalizations>>(),
      same(catalog.delegate),
    ]);
    expect(mount.supportedLocales, same(catalog.supportedLocales));
    expect(
      mount.localeListResolutionCallback!(const [
        Locale('de'),
        Locale('ar', 'EG'),
      ], mount.supportedLocales),
      const Locale('ar'),
    );

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xff202020),
        locale: const Locale('ar', 'EG'),
        localizationsDelegates: mount.localizationsDelegates,
        supportedLocales: mount.supportedLocales,
        localeListResolutionCallback: mount.localeListResolutionCallback,
        builder: (context, _) => Text(
          '${KeyedLocalization.of(context).translate('greeting')} '
          '${Directionality.of(context).name}',
        ),
      ),
    );
    expect(find.text('مرحبًا rtl'), findsOneWidget);
  });

  test(
    'resolves the selected async capability before the async catalog',
    () async {
      final resolutionOrder = <String>[];
      final runtime = await VfRuntime.start(
        target: 'web',
        modules: [
          _replacementModule((_) async {
            resolutionOrder.add('capability');
            return catalog.forLocale(const Locale('en'));
          }),
        ],
        registrations: [
          VfRegistration<TranslationCatalog>.lazyAsync(
            VfLocalizationModule.catalogKey,
            (_) async {
              resolutionOrder.add('catalog');
              return catalog;
            },
          ),
        ],
      );
      addTearDown(runtime.close);

      final mount = await VfLocalizationModule.resolveMount(runtime);
      expect(resolutionOrder, ['capability', 'catalog']);
      expect(mount.localizationsDelegates.single, same(catalog.delegate));
    },
  );

  test(
    'requires a selected capability even when a catalog is registered',
    () async {
      final runtime = await VfRuntime.start(
        target: 'web',
        registrations: [
          VfRegistration<TranslationCatalog>.value(
            VfLocalizationModule.catalogKey,
            catalog,
          ),
        ],
      );
      addTearDown(runtime.close);

      await expectLater(
        VfLocalizationModule.resolveMount(runtime),
        throwsA(
          isA<VfFailure>().having(
            (error) => error.code,
            'code',
            'capability_missing',
          ),
        ),
      );
    },
  );

  test('mounts a replacement lookup synchronously with only English', () async {
    final lookup = catalog.forLocale(const Locale('ar'));
    final runtime = await VfRuntime.start(
      target: 'web',
      modules: [_replacementModule((_) async => lookup)],
    );
    addTearDown(runtime.close);

    final mount = await VfLocalizationModule.resolveMount(runtime);
    expect(mount.supportedLocales, const [Locale('en')]);
    expect(mount.localeListResolutionCallback, isNull);
    final delegate =
        mount.localizationsDelegates.single
            as LocalizationsDelegate<VfLocalization>;
    expect(delegate.isSupported(const Locale('en')), isTrue);
    expect(delegate.isSupported(const Locale('en', 'US')), isFalse);
    expect(delegate.isSupported(const Locale('ar')), isFalse);
    final loaded = delegate.load(const Locale('en'));
    expect(loaded, isA<SynchronousFuture<VfLocalization>>());
    expect(await loaded, same(lookup));

    final withDirection = await VfLocalizationModule.resolveMount(
      runtime,
      includeWidgetsDirection: true,
    );
    expect(withDirection.localizationsDelegates, [
      isA<LocalizationsDelegate<WidgetsLocalizations>>(),
      isA<LocalizationsDelegate<VfLocalization>>(),
    ]);
    final nextDelegate =
        withDirection.localizationsDelegates.last
            as LocalizationsDelegate<VfLocalization>;
    expect(nextDelegate.shouldReload(delegate), isFalse);

    final otherRuntime = await VfRuntime.start(
      target: 'web',
      modules: [
        _replacementModule((_) async => catalog.forLocale(const Locale('ar'))),
      ],
    );
    addTearDown(otherRuntime.close);
    final otherMount = await VfLocalizationModule.resolveMount(otherRuntime);
    final otherDelegate =
        otherMount.localizationsDelegates.single
            as LocalizationsDelegate<VfLocalization>;
    expect(otherDelegate.shouldReload(delegate), isTrue);
  });
}

VfModule _replacementModule(
  Future<VfLocalization> Function(VfResolution) create,
) {
  const key = VfKey<VfLocalization>(qualifier: 'replacement');
  return VfModule(
    'test.localization',
    providedCapabilities: {VfLocalizationModule.capability: key},
    registrations: [
      VfRegistration<VfLocalization>.lazyAsync(
        key,
        create,
        bindingId: 'test.localization.lookup',
      ),
    ],
  );
}
