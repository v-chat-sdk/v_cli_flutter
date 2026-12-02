import 'package:material_ui/material_ui.dart';

import 'package:vf_cli_demo/framework/vf.dart';

import 'products_controller.dart';

final class ProductsPage extends StatelessWidget {
  const ProductsPage({super.key, required this.controller});

  final ProductsController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Products'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: controller.refresh,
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
              onChanged: controller.search,
            ),
          ),
          Expanded(child: VfWatch(builder: (_) => _buildResults())),
        ],
      ),
    );
  }

  Widget _buildResults() {
    final state = controller.results.value;
    final items = state.value;
    if (items != null) {
      return Column(
        children: [
          if (state.isRefreshing) const LinearProgressIndicator(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: controller.refresh,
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
          TextButton(onPressed: controller.retry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
