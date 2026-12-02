import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart' show Locale, LocalizationsDelegate;
import 'package:vf_contracts/vf_contracts.dart' show VfLocalization;
import 'package:vf_flutter/vf_flutter.dart'
    show VfCapabilityKey, VfKey, VfModule, VfRegistration, VfRuntime;

import 'localization_mount.dart';
import 'translation_catalog.dart';

part 'fallback_localization_delegate.dart';

/// Canonical declaration for keyed translation lookups.
abstract final class VfLocalizationModule {
  static const id = 'i18n';
  static const key = VfKey<VfLocalization>();
  static const catalogKey = VfKey<TranslationCatalog>();
  static const capability = VfCapabilityKey<VfLocalization>('localization');

  /// Resolves the selected localization capability for a Flutter app.
  ///
  /// Uses the registered [TranslationCatalog] when available. Otherwise, the
  /// selected lookup is mounted as a synchronous English delegate. Set
  /// [includeWidgetsDirection] to supply direction for apps using Flutter's
  /// default English widget localizations.
  static Future<VfLocalizationMount> resolveMount(
    VfRuntime runtime, {
    bool includeWidgetsDirection = false,
  }) async {
    final localization = await runtime.require(capability);
    final root = runtime.root;
    final catalog = root.isRegistered(catalogKey)
        ? await root.findAsync(catalogKey)
        : null;

    return VfLocalizationMount(
      localizationsDelegates: [
        if (includeWidgetsDirection)
          KeyedLocalization.widgetsDirectionDelegate(),
        catalog?.delegate ?? _FallbackLocalizationDelegate(localization),
      ],
      supportedLocales: catalog?.supportedLocales ?? const [Locale('en')],
      localeListResolutionCallback: catalog?.localeListResolutionCallback,
    );
  }

  /// Registers [catalog] and its fallback-locale lookup for non-widget callers.
  ///
  /// Widgets can use [KeyedLocalization.of] to follow Flutter locale changes.
  static VfModule declare({required TranslationCatalog catalog}) => VfModule(
    id,
    providedCapabilities: {capability: key},
    registrations: [
      VfRegistration<TranslationCatalog>.value(
        catalogKey,
        catalog,
        bindingId: 'i18n.catalog',
      ),
      VfRegistration<VfLocalization>.value(
        key,
        catalog.forLocale(catalog.fallbackLocale),
        bindingId: capability.id,
      ),
    ],
  );
}
