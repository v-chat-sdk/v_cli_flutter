import 'package:flutter/widgets.dart';
import 'package:vf_flutter/vf_flutter.dart';

/// Root banner registration key overridden by the feature route scope.
const minimalBannerKey = VfKey<String>(qualifier: 'banner');

/// Feature-only registration key visible only inside the feature route scope.
const minimalFeatureTagKey = VfKey<String>(qualifier: 'feature_tag');

/// Builds the default development configuration for the minimal consumer.
VfAppConfig createMinimalVfConfig({
  String selectedEnvironment = 'dev',
  VfBuildMode buildMode = VfBuildMode.debug,
}) => VfAppConfig(
  appId: 'dev.example.minimal_flutter',
  selectedEnvironment: selectedEnvironment,
  buildMode: buildMode,
  environments: {
    'dev': VfEnvironmentConfig(
      name: 'dev',
      apiBaseUrl: Uri.parse('https://dev.minimal.example'),
    ),
  },
);

/// Starts the engine-free VF Flutter foundation with root app registrations.
Future<VfFlutterBootstrap> startMinimalBootstrap({
  VfAppConfig? config,
  VfDiagnosticWriter? observer,
  Iterable<VfLogSink> logSinks = const [],
}) => VfFlutterBootstrap.start(
  config: config ?? createMinimalVfConfig(),
  observer: observer,
  logSinks: logSinks,
  registrations: const [
    VfRegistration<String>.value(minimalBannerKey, 'Root Scope Banner'),
  ],
);

void main() {
  runApp(const MinimalVfApp());
}

/// Engine-free Flutter app using [VfApp], [VfScopeBinding], and native [Navigator].
final class MinimalVfApp extends StatelessWidget {
  const MinimalVfApp({
    super.key,
    this.start,
    this.navigatorKey,
    this.onRootScopeBound,
    this.onFeatureScopeBound,
    this.onFeatureResourceDisposed,
    this.onLifecycleChanged,
  });

  final Future<VfFlutterBootstrap> Function()? start;
  final GlobalKey<NavigatorState>? navigatorKey;
  final void Function(VfScope rootScope)? onRootScopeBound;
  final void Function(VfScope featureScope)? onFeatureScopeBound;
  final VoidCallback? onFeatureResourceDisposed;
  final void Function(AppLifecycleState state)? onLifecycleChanged;

  @override
  Widget build(BuildContext context) => VfApp(
    start: start ?? startMinimalBootstrap,
    onLifecycleChanged: onLifecycleChanged,
    loading: const Directionality(
      textDirection: TextDirection.ltr,
      child: Text('Bootstrapping VF...'),
    ),
    errorBuilder: (_, error, _) => Directionality(
      textDirection: TextDirection.ltr,
      child: Text('Bootstrap failed: $error'),
    ),
    builder: _buildRootApp,
  );

  Widget _buildRootApp(BuildContext context) {
    final rootScope = VfScopeBinding.of(context);
    onRootScopeBound?.call(rootScope);
    return WidgetsApp(
      color: const Color(0xFF000000),
      navigatorKey: navigatorKey,
      pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
          PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (context, _, _) => builder(context),
          ),
      home: _buildHomeScreen(context),
    );
  }

  Widget _buildHomeScreen(BuildContext context) => Builder(
    builder: (context) {
      final scope = VfScopeBinding.of(context);
      return FutureBuilder<List<Object>>(
        future: Future.wait<Object>([
          scope.resolve(minimalBannerKey),
          scope.resolve(const VfKey<VfValidatedConfig>()),
        ]),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Text('Loading home...');
          final banner = snapshot.data![0] as String;
          final config = snapshot.data![1] as VfValidatedConfig;
          return Column(
            children: [
              Text('Banner: $banner'),
              Text('Env: ${config.appConfig.selectedEnvironment}'),
              GestureDetector(
                key: const Key('open_feature_button'),
                onTap: () => _openFeatureRoute(context),
                child: const Text('Open Feature'),
              ),
            ],
          );
        },
      );
    },
  );

  void _openFeatureRoute(BuildContext context) {
    Navigator.of(context).push<void>(
      PageRouteBuilder<void>(pageBuilder: (_, _, _) => _buildFeatureRoute()),
    );
  }

  Widget _buildFeatureRoute() => VfScopeBinding.child(
    registrations: const [
      VfRegistration<String>.value(
        minimalBannerKey,
        'Feature Scope Banner',
        overrideInherited: true,
      ),
      VfRegistration<String>.value(minimalFeatureTagKey, 'feature-detail'),
    ],
    child: Builder(
      builder: (context) {
        final featureScope = VfScopeBinding.of(context);
        onFeatureScopeBound?.call(featureScope);
        if (featureScope.snapshot().activeResourceCount == 0) {
          featureScope.own(
            Object(),
            dispose: (_) => onFeatureResourceDisposed?.call(),
          );
        }
        return FutureBuilder<List<String>>(
          future: Future.wait<String>([
            featureScope.resolve(minimalBannerKey),
            featureScope.resolve(minimalFeatureTagKey),
          ]),
          builder: (context, snapshot) {
            if (!snapshot.hasData) return const Text('Loading feature...');
            return Column(
              children: [
                Text('Feature Banner: ${snapshot.data![0]}'),
                Text('Feature Tag: ${snapshot.data![1]}'),
                GestureDetector(
                  key: const Key('close_feature_button'),
                  onTap: () => Navigator.of(context).pop(),
                  child: const Text('Back'),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}
