part of 'project_generator.dart';

bool _hasTemplateHome(ExtensionBundle? template) =>
    template != null &&
    template.files.containsKey(
      'lib/${template.templateLayout!.featureRoot}/home/home_page.dart',
    );

String _renderResolvedMain(
  EnvironmentManifest manifest,
  ModuleSelection selection, {
  bool generatedLocalization = false,
  ExtensionBundle? template,
  bool appearance = false,
  bool helpers = false,
  bool observability = false,
}) {
  final router = selection.hasActiveRouter;
  final localization = selection.hasActiveI18n;
  final home = _hasTemplateHome(template);
  final start =
      '''
    start: () => startVf(
      settings: config,
      additionalModules: ${appearance ? '[AppPreferences.module(), ...additionalModules]' : 'additionalModules'},
${observability ? '      eventSinks: eventSinks,\n' : ''}    ),''';
  final preparation = [
    if (router)
      '''      final mount = await app.runtime.require(
        VfFlutterCapabilities.routerMount,
      );''',
    if (localization)
      '''      final localization = await VfLocalizationModule.resolveMount(
        app.runtime,
${generatedLocalization ? '        includeWidgetsDirection: true,\n' : ''}      );''',
    if (appearance)
      '      final preferences = app.runtime.root.find(AppPreferences.key);',
    if (appearance && localization)
      '      preferences.configureLocales(localization.supportedLocales);',
    if (helpers && selection.isModuleActive('storage.preferences'))
      '''      if (persistPreferences) {
        final storage = await app.runtime.require(VfPreferencesModule.capability);
        await preferences.restore(
          read: (key) async => storage.read(key),
          write: (key, value) async => storage.write(key, value),
        );
      }''',
  ].join('\n');
  final shellArguments = [
    'config: config',
    if (router) 'router: mount.routerConfig',
    if (localization) 'localization: localization',
    if (appearance) 'preferences: preferences',
  ].join(', ');
  final constructorArguments = [
    'super.key',
    'required this.config',
    if (router) 'required this.router',
    if (localization) 'required this.localization',
    if (appearance) 'required this.preferences',
  ].join(', ');
  final shell = router ? 'MaterialApp.router' : 'MaterialApp';
  final homeWidget = home ? 'vfTemplateHome()' : 'VfStarterApp(config: config)';
  final app =
      '''
$shell(
      title: config.appName,
${appearance ? '''      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: preferences.themeMode,
''' : '      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo)),\n'}${router ? '      routerConfig: router,\n' : '      home: $homeWidget,\n'}${localization ? '''${appearance ? '''      locale: preferences.locale,
      localizationsDelegates: [
        ...localization.localizationsDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
''' : '      localizationsDelegates: localization.localizationsDelegates,\n'}      supportedLocales: localization.supportedLocales,
      localeListResolutionCallback: localization.localeListResolutionCallback,
''' : ''}    )''';

  return '''
import 'package:material_ui/material_ui.dart';

${home && !router ? "import '${template!.templateLayout!.featureRoot}/home/home_page.dart';\n" : ''}import 'framework/vf.dart';
${appearance ? "import 'utils/app_preferences.dart';\nimport 'utils/app_theme.dart';\n" : ''}

void main() => runApp(createApp());

/// Creates the starter widget with optional application modules.
Widget createApp({
  VfStarterConfig? settings,
  Iterable<VfModule> additionalModules = const [],
${observability ? '  Iterable<VfEventSink> eventSinks = const [],\n' : ''}${helpers ? '  bool persistPreferences = true,\n' : ''}}) {
  final config = settings ?? VfStarterConfig.fromEnvironment();
${router || localization || appearance ? '''  return VfApp.prepared(
$start
    prepare: (app) async {
$preparation
      return (_) => MyApp($shellArguments);
    },
  );''' : '''  return VfApp(
$start
    builder: (_) => MyApp($shellArguments),
  );'''}
}

/// Root widget for the generated ${manifest.displayName} application.
class MyApp extends StatelessWidget {
  const MyApp({$constructorArguments});

  final VfStarterConfig config;
${router ? '  final RouterConfig<Object> router;\n' : ''}${localization ? '  final VfLocalizationMount localization;\n' : ''}${appearance ? '  final AppPreferences preferences;\n' : ''}
  @override
${appearance ? '''  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (_, _) => $app,
  );''' : '''  Widget build(BuildContext context) {
    return $app;
  }'''}
}
''';
}

String renderResolvedStarterSmokeTest(
  String projectName,
  ExtensionBundle? template, {
  bool helpers = false,
}) => _starterDartFormatter.format(
  helpers
      ? '''
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app_test_harness.dart';

void main() {
  testWidgets('Starts the generated app', (tester) async {
    await withTestApp(tester, (scope) async {
      expect(scope.isOpen, isTrue);
      expect(find.byType(MaterialApp), findsOneWidget);
${_hasTemplateHome(template) ? '' : '''
      expect(find.text('0'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
'''}    }${_hasTemplateHome(template) ? '' : ', ready: find.byIcon(Icons.add)'});
  });
}
'''
      : '''
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:$projectName/main.dart';

void main() {
  testWidgets('Starts the generated app', (tester) async {
    await tester.pumpWidget(createApp());
    await tester.pumpAndSettle();
    expect(find.byType(MaterialApp), findsOneWidget);
${_hasTemplateHome(template) ? '' : '''
    expect(find.text('0'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
'''}
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
''',
);

const starterTestHarnessPath = 'test/support/app_test_harness.dart';

String renderStarterTestHarness(String projectName) =>
    _starterDartFormatter.format('''
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:$projectName/framework/vf.dart';
import 'package:$projectName/main.dart';

/// Mounts the generated app and closes it even if an assertion fails.
Future<void> withTestApp(
  WidgetTester tester,
  Future<void> Function(VfScope scope) body, {
  Iterable<VfModule> additionalModules = const [],
  VfStarterConfig? settings,
  bool persistPreferences = false,
  Finder? ready,
}) async {
  try {
    await tester.pumpWidget(
      createApp(
        settings: settings,
        additionalModules: additionalModules,
        persistPreferences: persistPreferences,
      ),
    );
    final app = find.byType(MaterialApp);
    final startup = ready ?? app;
    for (var frame = 0; frame < 60 && startup.evaluate().isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(app, findsOneWidget, reason: 'The VF app did not finish starting.');
    if (ready != null) {
      expect(ready, findsWidgets, reason: 'The requested VF screen did not mount.');
    }
    await body(VfScopeBinding.of(tester.element(app)));
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
}
''');
