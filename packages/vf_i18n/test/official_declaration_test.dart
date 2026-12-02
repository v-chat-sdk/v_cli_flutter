import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';
import 'package:vf_i18n/vf_i18n.dart';

void main() {
  test(
    'canonical localization shares the catalog and binds its fallback',
    () async {
      final catalog = TranslationCatalog(
        fallbackLocale: 'en',
        translations: {
          'en': {'greeting': 'Hello, {name}!'},
          'ar': {'greeting': 'مرحبًا، {name}!'},
        },
      );
      final module = VfLocalizationModule.declare(catalog: catalog);
      final capability = VfLocalizationModule.capability;
      expect(module.id, 'i18n');
      expect(capability, const VfCapabilityKey<VfLocalization>('localization'));
      expect(module.providedCapabilities, {
        capability: const VfKey<VfLocalization>(),
      });
      final descriptor = module.projectDescriptor();
      expect(descriptor.providerId, 'i18n');
      expect(descriptor.targets, unorderedEquals(VfTarget.values));
      expect(descriptor.provides, [
        (id: 'localization', bindingId: 'localization'),
      ]);

      final runtime = await VfRuntime.start(target: 'web', modules: [module]);
      addTearDown(runtime.close);
      final localization = await runtime.require(capability);
      expect(localization, same(runtime.root.find(VfLocalizationModule.key)));
      expect(runtime.root.find(VfLocalizationModule.catalogKey), same(catalog));
      expect(
        localization.translate('greeting', values: {'name': 'Noor'}),
        'Hello, Noor!',
      );
      expect(
        catalog
            .forLocale(const Locale('ar'))
            .translate('greeting', values: {'name': 'نور'}),
        'مرحبًا، نور!',
      );
    },
  );
}
