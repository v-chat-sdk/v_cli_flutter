# v_cli_flutter

`v_cli_flutter` selects the official feature providers through the
`vf_flutter` bootstrap and exports their common APIs from one import.

## Start a full application

Provide the application's `VfAppConfig`, route definitions, and translation
catalog. Keep the catalog's delegates on the Flutter app so locale changes reach
widgets. The main entry point can await startup and transfer runtime ownership to
`VfApp` when mounting the application.

```dart
import 'package:flutter/widgets.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

Future<void> runFullApp(VfAppConfig config) async {
  final catalog = TranslationCatalog(
    fallbackLocale: 'en',
    translations: const {
      'en': {'home.title': 'Home'},
    },
  );
  final app = await VfFullApp.start(
    config: config,
    requireRouterMount: true,
    modules: VfOfficialModuleSet(
      catalog: catalog,
      routes: [
        VfRouteDefinition(
          path: '/',
          builder: (context, _) => Text(
            KeyedLocalization.of(context).translate('home.title'),
          ),
        ),
      ],
    ),
  );
  final mount = await app.runtime.require(VfFlutterCapabilities.routerMount);

  runApp(VfApp.runtime(
    runtime: app.runtime,
    transferOwnership: true,
    builder: (_) => WidgetsApp.router(
      color: const Color(0xff202020),
      routerConfig: mount.routerConfig,
      supportedLocales: catalog.supportedLocales,
      localeListResolutionCallback: catalog.localeListResolutionCallback,
      localizationsDelegates: [catalog.delegate],
    ),
  ));
}
```

`VfApp(start: ..., builder: ...)` also supports widget-owned startup,
including a loading and error builder. For headless usage, close the returned
`VfFlutterBootstrap` explicitly. Each start owns an independent root. Mount the
official router once for that root.

## Modules and keys

Resolve a selected service through its typed capability or use the owning
package’s DI key on the relevant `VfScope`.

| ID | Capability | Keys and behavior |
| --- | --- | --- |
| `state` | `state` | `VfStateModule.controllerKey` creates an initialized Signals-backed controller. The requesting scope disposes it. |
| `router` | `navigation`, `navigation.flutter_mount` | `VfRouterModule.routerKey` provides the root-owned `VfRouter`. `VfFlutterCapabilities.routerMount` supplies its Flutter `RouterConfig`. Both services come from the same selected provider. |
| `http` | `http` | `VfHttpModule.key` provides the root-owned `VfHttpClient`. The base URL comes from validated environment configuration. `VfDioHttpClient.dio` exposes the native client. |
| `storage.preferences` | `storage.preferences` | `VfPreferencesModule.key` provides preferences under the validated app and environment namespace. |
| `storage.native_secure` | `storage.native_secure` | `VfSecureStorageModule.key` provides raw secure storage on Android and iOS. Session credential custody has a separate eligibility contract in [vf_storage](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/packages/vf_storage/README.md). |
| `cache` | `cache` | `VfCacheModule.cacheKey` provides one in-memory `VfCache` per root. `cacheMaxEntries` defaults to 128. |
| `i18n` | `localization` | `VfLocalizationModule.key` provides the portable lookup. The official provider also registers the Flutter catalog under `VfLocalizationModule.catalogKey`. |

The existing diagnostics policy controls event retention. Router, storage, and
cache snapshot providers expose route counts and opaque IDs, adapter status and
operation counts, and cache counters. They omit URLs, route arguments, storage
keys and values, and cache contents. When customizing `VfDiagnosticsConfig`,
use `allowedNamespaces` to select from `vf.flutter`, `vf.router`,
`vf.storage.preferences`, `vf.storage.native_secure`, and `vf.cache`. Allow
one inspector slot per selected, active namespace.

## Disable or replace at startup

- Pass official IDs to `disabledModules`. Options for a disabled official
  module may be omitted. The `storage` alias disables both storage providers.
- Pass replacements in `additionalModules`. An HTTP replacement uses
  `providedCapabilities: {vfHttpCapability: const VfKey<VfHttpClient>()}`
  and `replaces: {'http': 'http'}`. Its registration binds a `VfHttpClient`
  with a stable binding ID under that key. See the
  [package:http reference](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/compatibility_tests/reference_http).
- Replacement displaces the entire original module. A router replacement
  supplies both portable navigation and the Flutter mount from one provider.
  Preferences and secure storage are separately replaceable.
- The bootstrap validates app config and the runtime validates the declarations
  before any readiness callbacks. Missing options for selected official modules
  also fail before startup.

Disabling and replacing change runtime selection. For dependency exclusion, build
the application on `vf_flutter` and depend directly on its selected feature
packages or community adapters. The graph matrix solves generated full, minimal,
custom, and replacement consumers outside the workspace. [Composition verification](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/implementation-plan.md#vf1-104--official-and-external-declarations-and-dependency-exclusion)

## Verification

The full-composition widget test injects system locale events while an
officially routed page is open. It checks follow-system and explicit locale
selection, text direction, retained route state, and the route's eventual
result. [Locale test](test/full_composition_test.dart#L576)

The profile session test mounts a retained tab with a draft, switches account
generations, and checks that queued data, errors and a late load from the
retired owner stay out of the new profile. It uses a controlled stream and
session store. [Profile session test](test/profile_session_retirement_test.dart#L22)

```sh
dart fix --apply
dart format .
flutter analyze --no-pub
flutter test --no-pub test/profile_session_retirement_test.dart test/full_composition_test.dart
```

The focused suite uses Flutter's host test harness. Native platform plugins,
browser navigation, and release builds require their respective acceptance
checks.
