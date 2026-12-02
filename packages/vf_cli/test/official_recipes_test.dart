import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_cli/src/project/extension_bundle.dart';
import 'package:vf_cli/src/project/generated_file_transaction.dart';
import 'package:vf_cli/src/project/generation_plan.dart';
import 'package:vf_cli/src/project/module_selection.dart';
import 'package:vf_cli/src/project/project_generator.dart';
import 'package:vf_cli/src/project/template_layout.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  test(
    'reviewed feature rolls back an interrupted controller publication',
    () async {
      final root = _managedFixture();
      final plan = GenerationPlan.official(root, 'vf.feature', {
        'name': ['checks'],
        'path': ['/checks'],
      });
      final before = _files(root);
      final transaction = GeneratedFileTransaction(
        rootDirectory: root.path,
        reviewedCheckpoint: (phase, path) async {
          if (phase == ReviewedTransactionPhase.afterPublish &&
              path == 'lib/features/checks/checks_controller.dart') {
            throw const FileSystemException(
              'simulated interruption after controller',
            );
          }
        },
      );
      await expectLater(
        transaction.applyReviewed(
          plan.writes,
          transactionId: plan.id,
          expectedSha256: plan.expectedSha256,
          expectedWitnessSha256: plan.expectedWitnessSha256,
        ),
        throwsA(
          isA<TransactionException>().having(
            (error) => error.rolledBack,
            'rolledBack',
            isTrue,
          ),
        ),
      );
      final rolledBack = _files(root);
      expect(
        rolledBack.keys.any(
          (path) =>
              path.startsWith('.vf/retained-transaction-') &&
              path.endsWith('/rolled-back'),
        ),
        isTrue,
      );
      expect(
        Map.of(rolledBack)..removeWhere(
          (path, _) => path.startsWith('.vf/retained-transaction-'),
        ),
        before,
      );

      _write(root, 'plan.json', jsonEncode(plan.toJson()));
      final applied = await _apply(root, plan.id);
      expect(applied.code, 0, reason: applied.output + applied.error);
      final files = _files(root);
      expect(
        files['lib/framework/generated_routes.dart'],
        contains('checks_route.dart'),
      );
      expect(files['lib/features/checks/checks_controller.dart'], isNotNull);
      expect(
        files['lib/features/checks/checks_route.dart'],
        contains('checks_controller.dart'),
      );
    },
    skip: !_reviewedHost,
  );

  const route = (
    sourcePath: 'lib/features/products/products_route.dart',
    symbol: 'ProductsRoute',
    id: 'products',
    path: '/products/:id',
    codec: 'segments',
    feature: 'products',
    bindingKey: 'products.controller',
    declarationSha256:
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  );
  const guard = (
    sourcePath: 'lib/features/products/shop_guard.dart',
    symbol: 'shopGuard',
    sourceSha256:
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  );

  test('connected typed page owns controller and widget tests', () async {
    final root = _managedFixture(
      template: ExtensionBundle.template(
        id: 'fixture.feature-first',
        layout: TemplateLayout(featureRoot: 'src/areas'),
        targets: const ['web'],
      ),
    );
    const controller =
        'test/src/areas/orders/order_detail_controller_test.dart';
    const widget = 'test/src/areas/orders/order_detail_page_test.dart';
    final before = _files(root);
    final preview = await _invoke(root, [
      ..._typedPageArguments,
      '--dry-run',
      '--json',
    ]);
    expect(preview.code, 0, reason: preview.output + preview.error);
    final plan = _output(preview);
    expect(plan['schemaVersion'], 2);
    final effects = (plan['effects']! as List).cast<Map<String, Object?>>();
    expect(
      effects.map((effect) => effect['path']),
      containsAll([controller, widget]),
    );
    expect(_files(root), before);
    if (!_reviewedHost) return;

    _write(root, 'plan.json', preview.output);
    final applied = await _apply(root, plan['planId']! as String);
    expect(applied.code, 0, reason: applied.output + applied.error);
    final files = _files(root);
    for (final filename in [controller, widget]) {
      expect(files[filename], contains('id: 7'));
      expect(files[filename], contains('tab: null'));
      expect(files[filename], contains('label: '));
      expect(files[filename], contains('preview: true'));
      expect(files[filename], contains('rate: 1.5'));
      expect(files[filename], contains('cap: 2.5'));
      expect(files[filename], contains('draft: null'));
      expect(files[filename], contains('connected_fixture/src/areas/orders/'));
    }
    expect(files[controller], contains('expect(second.count.value, 0)'));
    expect(files[widget], contains('OrderDetailPage(controller: controller)'));
    expect(
      files[widget],
      contains("find.widgetWithText(ElevatedButton, 'Increment')"),
    );
    expect(files[widget], contains("find.text('Count: 1')"));
    expect(
      readManagedRouteDetails(
        files[managedRoutesPath]!,
      )['order_detail']!['generatedTests'],
      {
        'contentVersion': 1,
        'paths': [controller, widget],
      },
    );
  });

  test(
    'typed widget test distinguishes identical title and button labels',
    () async {
      if (!_reviewedHost) return;
      final root = _managedFixture();
      await _reviewChange(root, [
        'generate',
        'page',
        'draft',
        '--route-name',
        'increment',
        '--feature',
        'orders',
      ]);
      final widget = _files(
        root,
      )['test/features/orders/increment_page_test.dart'];
      expect(widget, contains("const title = 'Increment';"));
      expect(widget, contains('find.widgetWithText(AppBar, title)'));
      expect(
        widget,
        contains("find.widgetWithText(ElevatedButton, 'Increment')"),
      );
    },
  );

  test('typed page preview preserves an existing test destination', () async {
    final root = _managedFixture();
    const path = 'test/features/orders/order_detail_controller_test.dart';
    _write(root, path, '// User-authored coverage.\n');
    final before = _files(root);
    final rejected = await _invoke(root, [
      ..._typedPageArguments,
      '--dry-run',
      '--json',
    ]);
    expect(rejected.code, isNot(0));
    expect(rejected.output + rejected.error, contains(path));
    expect(_files(root), before);
  });

  test('rename and removal track exact typed page-owned tests', () async {
    if (!_reviewedHost) return;
    final root = _managedFixture();
    await _reviewChange(root, _typedPageArguments);
    await _reviewChange(root, [
      'project',
      'rename',
      'page',
      'order_detail',
      'order_summary',
    ]);
    final files = _files(root);
    const testRoot = 'test/features/orders';
    expect(files, isNot(contains('$testRoot/order_detail_page_test.dart')));
    expect(
      files,
      isNot(contains('$testRoot/order_detail_controller_test.dart')),
    );
    expect(
      files['$testRoot/order_summary_page_test.dart'],
      contains('OrderSummaryPage'),
    );
    expect(
      files['$testRoot/order_summary_controller_test.dart'],
      contains('OrderSummaryController'),
    );
    expect(
      readManagedRouteEntries(files[managedRoutesPath]!).single.path,
      '/orders/:id',
    );
    await _reviewChange(root, ['project', 'remove', 'page', 'order_summary']);
    final remaining = _files(root);
    expect(
      remaining,
      isNot(contains('$testRoot/order_summary_page_test.dart')),
    );
    expect(
      remaining,
      isNot(contains('$testRoot/order_summary_controller_test.dart')),
    );
  });

  test(
    'edited typed tests stop maintenance and survive controller rebinding',
    () async {
      if (!_reviewedHost) return;
      final root = _managedFixture();
      await _reviewChange(root, _typedPageArguments);
      const path = 'test/features/orders/order_detail_page_test.dart';
      final before = _files(root);
      final metadata = readManagedRouteDetails(
        before[managedRoutesPath]!,
      )['order_detail']!['generatedTests'];
      _write(root, path, '${before[path]}\n// User-authored coverage.\n');
      final edited = _files(root);
      final rejected = await _invoke(root, [
        'project',
        'remove',
        'page',
        'order_detail',
        '--json',
      ]);
      expect(rejected.code, isNot(0));
      expect(rejected.output + rejected.error, contains(path));
      expect(_files(root), edited);

      await _reviewChange(root, [
        'generate',
        'controller',
        'details_counter',
        '--bind',
        'order_detail',
      ]);
      final rebound = _files(root);
      expect(rebound[path], edited[path]);
      expect(
        rebound['test/features/orders/order_detail_controller_test.dart'],
        edited['test/features/orders/order_detail_controller_test.dart'],
      );
      expect(
        readManagedRouteDetails(
          rebound[managedRoutesPath]!,
        )['order_detail']!['generatedTests'],
        metadata,
      );
      expect(metadata, isNotNull);
    },
  );

  test('old route rows retain exact bytes without recipe additions', () {
    final rendered = renderManagedRoutes(ModuleSelection(), [route]);
    expect(readManagedRouteEntries(rendered), [route]);
    expect(rendered, contains('  // vf-route-v1 '));
    expect(rendered, isNot(contains('vfGeneratedGuard')));
    expect(rendered, isNot(contains('vf-route-v2')));
  });

  test('typed replay facts and route guard retain canonical live records', () {
    const details = {
      'products': {
        'parameters': [
          {'type': 'String', 'location': 'path', 'name': 'id'},
        ],
        'result': 'bool',
      },
    };
    final rendered = renderManagedRoutes(
      ModuleSelection(),
      [route],
      routeDetails: details,
      guards: const {'products': guard},
    );
    expect(readManagedRouteEntries(rendered), [route]);
    expect(readManagedRouteDetails(rendered), details);
    expect(readManagedGuardEntries(rendered), {'products': guard});
    expect(rendered, contains("'products' => guard0.shopGuard(request),"));
    expect(rendered, contains('_ => (action: VfGuardAction.allow, to: null)'));
    expect(
      renderManagedRoutes(
        ModuleSelection(),
        readManagedRouteEntries(rendered),
        routeDetails: readManagedRouteDetails(rendered),
        guards: readManagedGuardEntries(rendered),
      ),
      rendered,
    );
  });

  test('malformed or ownerless route effects are refused', () {
    expect(
      () => readManagedGuardEntries('  // vf-guard-v1 {"owner":"products"}'),
      throwsFormatException,
    );
    expect(
      () => renderManagedRoutes(
        ModuleSelection(),
        [route],
        guards: const {'unknown': guard},
      ),
      throwsFormatException,
    );
    const bad = (
      sourcePath: 'lib/../other.dart',
      symbol: 'shopGuard',
      sourceSha256:
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    );
    expect(
      () => renderManagedRoutes(
        ModuleSelection(),
        [route],
        guards: const {'products': bad},
      ),
      throwsFormatException,
    );
  });

  test('nested routes project checked presentation onto their definition', () {
    final renderer = renderManagedRoutes(
      ModuleSelection(),
      [route],
      routeDetails: const {
        'products': {'parent': 'home', 'transition': 'fade'},
      },
    );
    expect(renderer, contains('show VfRouteDefinition, VfRouteTransition;'));
    expect(
      renderer,
      contains(
        "definition.withPresentation(parentName: 'home', "
        'transition: VfRouteTransition.fade),',
      ),
    );
    expect(
      () => renderManagedRoutes(
        ModuleSelection(),
        [route],
        routeDetails: const {
          'products': {'parent': 'products', 'transition': 'none'},
        },
      ),
      throwsFormatException,
    );
    expect(
      () => renderManagedRoutes(
        ModuleSelection(),
        [route],
        routeDetails: const {
          'products': {'transition': 'unknown'},
        },
      ),
      throwsFormatException,
    );
  });

  test('disabled installed modules keep dependencies and omit UI helpers', () {
    final manifest = EnvironmentManifest.defaults(projectName: 'marketplace');
    final fullyEnabled = ModuleSelection();
    final disabled = ModuleSelection.fromComposition(
      'full',
      fullyEnabled.modules,
      disabledModules: const ['router', 'i18n'],
    );
    expect(disabled.packages, fullyEnabled.packages);
    expect(disabled.installedProviders, fullyEnabled.installedProviders);
    final rendered = renderStarterSources(manifest, disabled);
    final facade = rendered['lib/framework/vf.dart']!;
    expect(facade, contains("disabledModules: const {'router', 'i18n'},"));
    expect(facade, isNot(contains('requireRouterMount')));
    expect(facade, isNot(contains('generated_routes.dart')));
    expect(facade, isNot(contains('TranslationCatalog')));
    expect(rendered['lib/main.dart'], isNot(contains('VfLocalizationModule')));
    expect(rendered['lib/main.dart'], isNot(contains('routerMount')));
    expect(
      (jsonDecode(renderStarterSelection(manifest, disabled))
          as Map)['disabledModules'],
      disabled.disabledModules,
    );
    expect(
      () => renderStarterSources(
        manifest,
        disabled,
        extensions: const {'guards'},
      ),
      throwsFormatException,
    );
  });

  test('a typed route opts the custom facade into public navigation types', () {
    final manifest = EnvironmentManifest.defaults(projectName: 'marketplace');
    final selection = ModuleSelection(include: const ['state', 'router']);
    final legacy = renderStarterSources(
      manifest,
      selection,
    )['lib/framework/vf.dart']!;
    expect(legacy, isNot(contains('VfRouteTransition')));
    expect(legacy, isNot(contains('VfTypedNavigation')));
    final optedIn = renderStarterSources(
      manifest,
      selection,
      extensions: const {'typedRoutes'},
    )['lib/framework/vf.dart']!;
    expect(optedIn, contains('VfRouteTransition'));
    expect(optedIn, contains('VfTypedNavigation'));
    expect(
      () => renderStarterSources(
        manifest,
        ModuleSelection(minimal: true),
        extensions: const {'typedRoutes'},
      ),
      throwsFormatException,
    );
  });

  test('starter opt-ins wire modular locale, module and guard at startup', () {
    final manifest = EnvironmentManifest.defaults(projectName: 'marketplace');
    final selection = ModuleSelection();
    final old = renderStarterSelection(manifest, selection);
    expect(jsonDecode(old), isNot(contains(officialStarterExtensionsKey)));
    final oldSources = renderStarterSources(manifest, selection);
    expect(
      oldSources['lib/framework/vf.dart'],
      isNot(contains('generated_modules')),
    );
    const extensions = {'modules', 'localization', 'guards'};
    final selected = jsonDecode(
      renderStarterSelection(manifest, selection, extensions: extensions),
    ) as Map<String, Object?>;
    expect(selected[officialStarterExtensionsKey], [
      'guards',
      'localization',
      'modules',
    ]);
    expect(
      readOfficialStarterExtensions(selected[officialStarterExtensionsKey]),
      extensions,
    );
    final files = renderStarterSources(
      manifest,
      selection,
      extensions: extensions,
    );
    final facade = files['lib/framework/vf.dart']!;
    expect(facade, contains("import 'generated_modules.dart';"));
    expect(facade, contains('...vfGeneratedModules(),'));
    expect(facade, contains('guard: vfGeneratedGuard,'));
    expect(facade, contains('TranslationCatalog.modular('));
    expect(facade, contains('modules: vfGeneratedTranslations,'));
    expect(
      files['lib/main.dart'],
      contains('KeyedLocalization.widgetsDirectionDelegate(),'),
    );
    expect(files['lib/main.dart'], isNot(oldSources['lib/main.dart']));
    expect(
      () => readOfficialStarterExtensions(['modules', 'modules']),
      throwsFormatException,
    );
  });
  group('reviewed recipe correction', () {
    test(
      'exclusions can remove a previously staged canonical dependency',
      () async {
        final root = _managedFixture();
        await _reviewChange(root, [
          'capability',
          'disable',
          'cache',
          '--exclude',
        ]);
        await _reviewChange(root, [
          'capability',
          'disable',
          'http',
          '--exclude',
        ]);
        final pubspec = _files(root)['pubspec.yaml']!;
        expect(pubspec, isNot(contains('vf_cache:')));
        expect(pubspec, isNot(contains('vf_dio:')));
        expect(pubspec, contains('vf_router:'));
      },
      skip: !_reviewedHost,
    );

    test('config validates after a runtime disable', () async {
      final root = _managedFixture();
      final pubspec = _files(root)['pubspec.yaml'];
      await _reviewChange(root, ['capability', 'disable', 'cache']);
      final validation = await _invoke(root, ['config', 'validate', '--json']);
      expect(validation.code, 0, reason: validation.output + validation.error);
      expect(_files(root)['pubspec.yaml'], pubspec);
    }, skip: !_reviewedHost);

    test(
      'module dependencies require active and target-compatible providers',
      () async {
        final root = _managedFixture();
        await _reviewChange(root, ['capability', 'disable', 'cache']);
        final before = _files(root);
        for (final dependency in ['cache', 'storage.native_secure']) {
          final declined = await _invoke(root, [
            'generate',
            'module',
            'bad_dependency',
            '--depends-on',
            dependency,
            '--dry-run',
            '--json',
          ]);
          expect(declined.code, isNonZero, reason: declined.output);
          expect(_files(root), before);
        }
      },
      skip: !_reviewedHost,
    );

    test(
      'provider exclusion keeps a long legacy route import canonical',
      () async {
        final root = _managedFixture();
        const target = 'order_summary_confirmation';
        const feature = 'customer_checkout_billing';
        await _reviewChange(root, [
          'generate',
          'page',
          target,
          '--feature',
          feature,
        ]);
        await _reviewChange(root, [
          'capability',
          'disable',
          'cache',
          '--exclude',
        ]);
        final before = _files(root);
        final next = await _invoke(root, [
          'generate',
          'page',
          'next_item',
          '--dry-run',
          '--json',
        ]);
        expect(next.code, 0, reason: next.output + next.error);
        expect(_output(next)['schemaVersion'], 1);
        expect(_files(root), before);
      },
      skip: !_reviewedHost,
    );

    test(
      'author-kit parents refuse reserved package names and case aliases',
      () async {
        final root = _fixture();
        _write(root, 'Existing_Kit/marker.txt', 'Developer-owned');
        final before = _files(root);
        for (final name in [
          'class',
          'default',
          'return',
          'void',
          'existing_kit',
        ]) {
          final declined = await _invoke(root, [
            'generate',
            'inspector',
            name,
            '--dry-run',
            '--json',
          ]);
          expect(declined.code, isNonZero, reason: declined.output);
          expect(_files(root), before);
        }
      },
    );
  });

  group('official recipe commands', () {
    test('model preview is deterministic and rejects a stale sample', () async {
      final root = _fixture();
      _write(root, 'pubspec.yaml', '''name: model_fixture
environment:
  sdk: '>=3.14.0 <4.0.0'
''');
      _write(root, 'sample.json', '{"name":"example-value","numbers":[1,2.5]}');
      final before = _files(root);
      const args = [
        'generate',
        'model',
        'order',
        '--from',
        'sample.json',
        '--dry-run',
        '--json',
      ];
      final first = await _invoke(root, args);
      final second = await _invoke(root, args);
      expect(first.code, 0, reason: first.output + first.error);
      expect(second.code, 0, reason: second.output + second.error);
      expect(second.output, first.output);
      expect(_files(root), before);
      final plan = _output(first);
      expect(plan['schemaVersion'], 2);
      expect(first.output, isNot(contains('example-value')));
      if (!_reviewedHost) return;
      _write(root, 'plan.json', first.output);
      _write(root, 'sample.json', '{"name":12,"numbers":[1,2.5]}');
      final changed = _files(root);
      final result = await _apply(root, plan['planId']! as String);
      expect(result.code, isNonZero);
      expect(_files(root), changed);

      final replacement = await _invoke(root, args);
      expect(
        replacement.code,
        0,
        reason: replacement.output + replacement.error,
      );
      expect(replacement.output, isNot(first.output));
      _write(root, 'plan.json', replacement.output);
      final applied = await _apply(
        root,
        _output(replacement)['planId']! as String,
      );
      expect(applied.code, 0, reason: applied.output + applied.error);
      expect(
        _files(root).keys,
        containsAll(['lib/models/order.dart', 'test/models/order_test.dart']),
      );
    });

    test('unknown or repeated selectors leave the package unchanged', () async {
      final root = _fixture();
      _write(root, 'pubspec.yaml', '''name: model_fixture
environment:
  sdk: '>=3.14.0 <4.0.0'
''');
      _write(root, 'one.json', '{"value":3}');
      _write(root, 'two.json', '{"value":4}');
      final before = _files(root);
      final repeated = await _invoke(root, [
        'generate',
        'model',
        'order',
        '--from',
        'one.json',
        '--from',
        'two.json',
        '--dry-run',
        '--json',
      ]);
      expect(repeated.code, isNonZero);
      final alias = await _invoke(root, [
        'generate',
        'model',
        'order',
        '--from',
        'one.json',
        '--type',
        'value=int',
        '--type',
        '/value=num',
        '--dry-run',
        '--json',
      ]);
      expect(alias.code, isNonZero);
      expect(_files(root), before);
    });

    test('official option discovery describes checked input arity', () async {
      final root = _fixture();
      final response = await _invoke(root, [
        'commands',
        'generate',
        'page',
        '--json',
      ]);
      expect(response.code, 0, reason: response.output + response.error);
      final commands = (_output(response)['commands']! as List)
          .cast<Map<String, Object?>>();
      expect(commands.single['path'], ['generate', 'page']);
      final options = (commands.single['options']! as List)
          .cast<Map<String, Object?>>();
      final param = options.singleWhere((option) => option['name'] == 'param');
      expect(param['repeatable'], isTrue);
      expect(param['splitCommas'], isFalse);
      expect(commands.single['access'], 'project_write');
    });

    test(
      'typed route, guard, and public environment edits share the same proof',
      () async {
        final root = _managedFixture();
        final untouched = _files(root);
        final page = await _invoke(root, [
          'generate',
          'page',
          'details',
          '--path',
          '/details/:id',
          '--parent',
          'home',
          '--transition',
          'none',
          '--param',
          'path:id:int',
          '--param',
          'query:tab:String?',
          '--result',
          'void',
          '--dry-run',
          '--json',
        ]);
        expect(page.code, 0, reason: page.output + page.error);
        expect(_output(page)['schemaVersion'], 2);
        expect(_files(root), untouched);
        if (!_reviewedHost) return;

        _write(root, 'plan.json', page.output);
        final added = await _apply(root, _output(page)['planId']! as String);
        expect(added.code, 0, reason: added.output + added.error);
        final existing = _files(root);
        final guard = await _invoke(root, [
          'generate',
          'guard',
          'check_details',
          '--attach',
          'details',
          '--async',
          '--dry-run',
          '--json',
        ]);
        expect(guard.code, 0, reason: guard.output + guard.error);
        expect(_files(root), existing);
        _write(root, 'plan.json', guard.output);
        final attached = await _apply(
          root,
          _output(guard)['planId']! as String,
        );
        expect(attached.code, 0, reason: attached.output + attached.error);
        final current = _files(root);
        final routes = current[managedRoutesPath]!;
        expect(readManagedGuardEntries(routes).keys, contains('details'));
        expect(readManagedRouteDetails(routes)['details']!['parent'], 'home');
        expect(
          current['lib/framework/vf.dart'],
          contains('guard: vfGeneratedGuard'),
        );
        final environment = await _invoke(root, [
          'config',
          'set',
          'environments.dev.log_level',
          'warning',
          '--dry-run',
          '--json',
        ]);
        expect(
          environment.code,
          0,
          reason: environment.output + environment.error,
        );
        expect(_files(root), current);
        final legacy = await _invoke(root, [
          'generate',
          'page',
          'catalog',
          '--dry-run',
          '--json',
        ]);
        expect(legacy.code, 0, reason: legacy.output + legacy.error);
        expect(_output(legacy)['schemaVersion'], 1);
        expect(_files(root), current);
      },
    );

    test(
      'author kit preview plans one checked child without writing',
      () async {
        final root = _fixture();
        final before = _files(root);
        final response = await _invoke(root, [
          'generate',
          'inspector',
          'example_provider',
          '--dry-run',
          '--json',
        ]);
        expect(response.code, 0, reason: response.output + response.error);
        final effects = (_output(response)['effects']! as List)
            .cast<Map<String, Object?>>();
        expect(
          effects.map((effect) => effect['path']),
          containsAll([
            'example_provider/pubspec.yaml',
            'example_provider/README.md',
          ]),
        );
        expect(
          effects.every(
            (effect) =>
                (effect['path']! as String).startsWith('example_provider/'),
          ),
          isTrue,
        );
        expect(_files(root), before);
      },
    );
  });
}

const _typedPageArguments = [
  'generate',
  'page',
  'order_detail',
  '--feature',
  'orders',
  '--path',
  '/orders/:id',
  '--param',
  'path:id:int',
  '--param',
  'query:tab:String?',
  '--param',
  'query:label:String',
  '--param',
  'query:preview:bool',
  '--param',
  'query:rate:double',
  '--param',
  'query:cap:num',
  '--param',
  'local:draft:String?',
];

final _reviewedHost = Abi.current() == Abi.macosArm64;

typedef _Invocation = ({int code, String output, String error});

Directory _fixture() {
  final temporary = Directory.systemTemp.createTempSync('vf_official_recipes_');
  addTearDown(() => temporary.deleteSync(recursive: true));
  return Directory(temporary.resolveSymbolicLinksSync());
}

void _write(Directory root, String relative, String content) {
  final file = File.fromUri(root.uri.resolve(relative));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

Map<String, String> _files(Directory root) => {
  for (final file in root.listSync(recursive: true).whereType<File>())
    file.path.substring(root.path.length + 1): file.readAsStringSync(),
};

Future<_Invocation> _invoke(Directory root, List<String> arguments) async {
  final output = StringBuffer();
  final errors = StringBuffer();
  final code = await runVf(
    arguments,
    context: _context(root, output: output.writeln, error: errors.writeln),
  );
  return (code: code, output: output.toString(), error: errors.toString());
}

Map<String, Object?> _output(_Invocation response) =>
    jsonDecode(response.output) as Map<String, Object?>;

Future<_Invocation> _apply(Directory root, String planId) => _invoke(root, [
  'plan',
  'apply',
  'plan.json',
  '--approve',
  planId,
  '--json',
]);

Directory _managedFixture({ExtensionBundle? template}) {
  final root = _fixture();
  final preview = ProjectGenerator(_context(root)).buildOverlayWrites(
    EnvironmentManifest.defaults(projectName: 'connected_fixture'),
    selection: ModuleSelection(),
    platforms: const ['web'],
    template: template,
    existingPubspec: '''
name: connected_fixture
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^0.0.1
dev_dependencies:
  flutter_test:
    sdk: flutter
''',
  );
  for (final file in preview) {
    _write(root, file.relativePath, file.content);
  }
  return root;
}

CommandContext _context(
  Directory root, {
  void Function(String)? output,
  void Function(String)? error,
}) => CommandContext(
  workingDirectory: root.path,
  writeOut: output ?? (_) {},
  writeError: error ?? (_) {},
  directoryExists: (path) async => Directory(path).existsSync(),
  runProcess: (
    executable,
    arguments, {
    required workingDirectory,
    required timeout,
  }) async => throw StateError('An inert recipe tried to launch $executable.'),
);

Future<void> _reviewChange(Directory root, List<String> arguments) async {
  final before = _files(root);
  final preview = await _invoke(root, [...arguments, '--dry-run', '--json']);
  expect(preview.code, 0, reason: preview.output + preview.error);
  expect(_files(root), before);
  _write(root, 'plan.json', preview.output);
  final applied = await _apply(root, _output(preview)['planId']! as String);
  expect(applied.code, 0, reason: applied.output + applied.error);
}
