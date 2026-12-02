import 'dart:async';

import 'package:vf_cli_demo/framework/vf.dart';

/// Loads items matching the query. Producers may honor cancellation to stop work.
typedef ProductsListLoader = Future<List<String>> Function(
  String query,
  VfCancellationSignal cancellation,
);

final class ProductsController extends VfController {
  ProductsController({this._loader});

  /// Optional synchronous loader binding inherited by this route.
  static const loaderKey = VfKey<ProductsListLoader>(
    qualifier: 'products.async-list.loader',
  );

  ProductsListLoader? _loader;
  String _query = '';
  late final VfOwnedAsyncState<List<String>> _results = VfAsyncStateOwnership(
    this,
  ).ownedAsyncState<List<String>>();

  ReadonlySignal<AsyncState<List<String>>> get results => _results.state;

  @override
  void onInit() {
    final owner = scope;
    if (_loader == null && owner != null && owner.isRegistered(loaderKey)) {
      _loader = owner.find(loaderKey);
    }
    unawaited(refresh());
  }

  Future<bool> search(String query) {
    _query = query.trim();
    return refresh();
  }

  Future<bool> refresh() {
    final query = _query;
    final load = _loader ?? _loadSampleItems;
    return _results.runLatest((cancellation) async {
      final items = await load(query, cancellation);
      return List<String>.unmodifiable(items);
    });
  }

  Future<bool> retry() => _results.retry();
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
