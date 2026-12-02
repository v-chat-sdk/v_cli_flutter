import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';
import 'package:vf_storage/vf_storage.dart';

import 'app/commerce_catalog_page.dart';
import 'app/commerce_orders_page.dart';
import 'app/vf_commerce_app.dart';
import 'features/catalog/catalog_module.dart';
import 'features/session/session_module.dart';

void main() => runApp(createCommerce());

Widget createCommerce() {
  CommerceSession? session;
  late VfRouter router;
  late RouterConfig<Object> routeConfig;

  return VfApp(
    start: () async {
      const environment = String.fromEnvironment('VF_ENV', defaultValue: 'dev');
      final role = switch (environment) {
        'dev' => VfEnvironmentRole.development,
        'staging' => VfEnvironmentRole.staging,
        'prod' => VfEnvironmentRole.production,
        _ => throw StateError('Select a declared Commerce environment.'),
      };
      final storeName = 'vf-commerce-$environment';
      final store = kIsWeb
          ? openVfIndexedDbFencedStore(storeName)
          : openVfSqliteFencedStore(
              '${(await getApplicationSupportDirectory()).path}/$storeName',
            );
      final boot = await VfFullApp.start(
        config: VfAppConfig(
          appId: 'com.example.vf_commerce',
          selectedEnvironment: environment,
          environments: {
            environment: VfEnvironmentConfig(
              name: environment,
              role: role,
              apiBaseUrl: Uri.parse('https://commerce.example.invalid'),
              inspectionEnabled: role != VfEnvironmentRole.production,
              mcpEnabled: role != VfEnvironmentRole.production,
            ),
          },
        ),
        modules: VfOfficialModuleSet(
          catalog: commerceTranslations,
          guard: (route) {
            final protected =
                route.name == 'orders' || route.uri?.path == '/orders';
            if (protected && session?.signedIn != true) {
              return (
                action: VfGuardAction.redirect,
                to: const VfRoute<void>(name: 'catalog'),
              );
            }
            return (action: VfGuardAction.allow, to: null);
          },
          routes: [
            VfRouteDefinition(
              path: '/',
              name: 'catalog',
              builder: (_, _) =>
                  CommerceCatalogPage(session: session!, router: router),
            ),
            VfRouteDefinition(
              path: '/orders',
              name: 'orders',
              builder: (_, _) =>
                  CommerceOrdersPage(session: session!, router: router),
            ),
          ],
        ),
        // The fixture uses no production secure-storage adapter.
        disabledModules: const {VfSecureStorageModule.id},
        requireRouterMount: true,
      );
      try {
        final preferences = await boot.runtime.root.resolve(
          VfOfficialModuleSet.preferencesKey,
        );
        router = await boot.runtime.root.resolve(VfOfficialModuleSet.routerKey);
        routeConfig = (await boot.runtime.require(
          VfFlutterCapabilities.routerMount,
        )).routerConfig;
        session = CommerceSession(
          runtime: boot.runtime,
          store: store,
          environment: environment,
          preferences: preferences,
          diagnostics: boot.diagnostics,
        );
        await session!.initialize();
        return boot;
      } on Object {
        await boot.close();
        rethrow;
      }
    },
    builder: (_) => VfCommerceApp(session: session!, config: routeConfig),
  );
}
