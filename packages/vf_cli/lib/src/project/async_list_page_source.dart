part of 'page_recipe.dart';

/// Renders the async-list replacements for a new typed page and its tests.
List<PlannedFileWrite> renderAsyncListPageFiles({
  required String packageName,
  required RouteRegistration route,
  required TemplateLayout layout,
}) {
  final id = route.id;
  final name = _pascalCase(id);
  final title = id.split('_').map(_pascalCase).join(' ');
  final feature = '${layout.featureRoot}/${route.feature}';
  final facade = 'package:$packageName/framework/vf.dart';
  final controller = '${name}Controller';
  final controllerFile = '${id}_controller.dart';
  final page = '${name}Page';
  final pageFile = '${id}_page.dart';
  final loaderType = '${name}ListLoader';
  final tests = typedRouteTestPaths(route, layout);

  // All typed route inputs keep their names, including names used by this pattern.
  final members = {for (final parameter in route.parameters) parameter.name};
  String availableName(String base) {
    var name = base;
    var suffix = 1;
    while (!members.add(name)) {
      name = '$base${++suffix}';
    }
    return name;
  }

  final loader = availableName('loader');
  final loaderKey = availableName('loaderKey');
  final results = availableName('results');
  final search = availableName('search');
  final refresh = availableName('refresh');
  final retry = availableName('retry');
  final constructorArgs = [
    for (final parameter in route.parameters)
      '    required this.${parameter.name},\n',
  ].join();
  final routeFields = [
    for (final parameter in route.parameters)
      '  final ${_fieldType(parameter)} ${parameter.name};\n',
    if (route.parameters.isNotEmpty) '\n',
  ].join();
  final testArgs = [
    for (final parameter in route.parameters)
      '      ${parameter.name}: ${_typedTestSample(parameter)},\n',
  ].join();

  return [
    PlannedFileWrite(
      relativePath: 'lib/$feature/$controllerFile',
      content:
          '''import 'dart:async';

import '$facade';

/// Loads items matching the query. Producers may honor cancellation to stop work.
typedef $loaderType = Future<List<String>> Function(
  String query,
  VfCancellationSignal cancellation,
);

final class $controller extends VfController {
  $controller({
$constructorArgs    this._$loader,
  });

  /// Optional synchronous loader binding inherited by this route.
  static const $loaderKey = VfKey<$loaderType>(
    qualifier: '$id.async-list.loader',
  );

$routeFields  $loaderType? _$loader;
  String _query = '';
  late final VfOwnedAsyncState<List<String>> _results =
      VfAsyncStateOwnership(this).ownedAsyncState<List<String>>();

  ReadonlySignal<AsyncState<List<String>>> get $results => _results.state;

  @override
  void onInit() {
    final owner = scope;
    if (_$loader == null && owner != null && owner.isRegistered($loaderKey)) {
      _$loader = owner.find($loaderKey);
    }
    unawaited($refresh());
  }

  Future<bool> $search(String query) {
    _query = query.trim();
    return $refresh();
  }

  Future<bool> $refresh() {
    final query = _query;
    final load = _$loader ?? _loadSampleItems;
    return _results.runLatest((cancellation) async {
      final items = await load(query, cancellation);
      return List<String>.unmodifiable(items);
    });
  }

  Future<bool> $retry() => _results.retry();
}

Future<List<String>> _loadSampleItems(
  String query,
  VfCancellationSignal _,
) async {
  const items = ['Alpha', 'Beta', 'Gamma'];
  final filter = query.toLowerCase();
  return [
    for (final item in items)
      if (item.toLowerCase().contains(filter)) item,
  ];
}
''',
    ),
    PlannedFileWrite(
      relativePath: 'lib/$feature/$pageFile',
      content:
          '''import 'package:material_ui/material_ui.dart';

import '$facade';

import '$controllerFile';

final class $page extends StatelessWidget {
  const $page({super.key, required this.controller});

  final $controller controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('$title'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: controller.$refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              decoration: const InputDecoration(labelText: 'Search items'),
              onChanged: controller.$search,
            ),
          ),
          Expanded(child: VfWatch(builder: (_) => _buildResults())),
        ],
      ),
    );
  }

  Widget _buildResults() {
    final state = controller.$results.value;
    final items = state.value;
    if (items != null) {
      return Column(
        children: [
          if (state.isRefreshing) const LinearProgressIndicator(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: controller.$refresh,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: items.isEmpty ? 1 : items.length,
                itemBuilder: (_, index) {
                  if (items.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('No items found.')),
                    );
                  }
                  return ListTile(title: Text(items[index]));
                },
              ),
            ),
          ),
        ],
      );
    }
    if (state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Could not load items.'),
          TextButton(onPressed: controller.$retry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
''',
    ),
    PlannedFileWrite(
      relativePath: tests.controller,
      content:
          '''import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:$packageName/$feature/$controllerFile';
import '$facade';

void main() {
  test('retries a failed load and ignores a superseded result', () async {
    final slow = Completer<List<String>>();
    late VfCancellationSignal slowCancellation;
    var shouldFail = true;
    final controller = $controller(
$testArgs      $loader: (query, cancellation) async {
        if (shouldFail) throw StateError('Load failed.');
        if (query == 'old') {
          slowCancellation = cancellation;
          return slow.future;
        }
        return [query.isEmpty ? 'Current' : query];
      },
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(await controller.$refresh(), isFalse);
    expect(controller.$results.value.hasError, isTrue);

    shouldFail = false;
    expect(await controller.$retry(), isTrue);
    expect(controller.$results.value.value, ['Current']);

    final previous = controller.$search('old');
    expect(controller.$results.value.isRefreshing, isTrue);
    expect(controller.$results.value.value, ['Current']);

    expect(await controller.$search('  new  '), isTrue);
    expect(slowCancellation.isCancelled, isTrue);
    expect(await previous, isFalse);
    slow.complete(['old']);
    await pumpEventQueue(times: 1);
    expect(controller.$results.value.value, ['new']);
  });
}
''',
    ),
    PlannedFileWrite(
      relativePath: tests.page,
      content:
          '''import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:$packageName/$feature/$controllerFile';
import 'package:$packageName/$feature/$pageFile';

void main() {
  testWidgets('renders results, retries failures and refreshes an empty list', (tester) async {
    final initial = Completer<List<String>>();
    final retried = Completer<List<String>>();
    final search = Completer<List<String>>();
    final requests = [initial, retried, search].iterator;
    final controller = $controller(
$testArgs      $loader: (_, _) => requests.moveNext()
          ? requests.current.future
          : Future.value(['Refreshed']),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(MaterialApp(home: $page(controller: controller)));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    initial.completeError(StateError('Load failed.'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load items.'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    retried.complete(['Beta']);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Beta'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump();
    expect(find.widgetWithText(ListTile, 'Beta'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    search.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('No items found.'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.widgetWithText(ListTile, 'Refreshed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
''',
    ),
  ];
}
