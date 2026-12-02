import 'package:flutter/widgets.dart';

/// Localization options to pass to a Flutter application widget.
final class VfLocalizationMount {
  const VfLocalizationMount({
    required this.localizationsDelegates,
    required this.supportedLocales,
    this.localeListResolutionCallback,
  });

  /// The delegates in the order Flutter should consider them.
  final Iterable<LocalizationsDelegate<dynamic>> localizationsDelegates;

  /// The locales the app can resolve to.
  final Iterable<Locale> supportedLocales;

  /// Custom locale selection, when provided by a translation catalog.
  final LocaleListResolutionCallback? localeListResolutionCallback;
}
