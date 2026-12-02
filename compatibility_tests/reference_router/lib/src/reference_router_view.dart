import 'package:flutter/widgets.dart';

import 'reference_route_entry.dart';
import 'reference_router_adapter.dart';

/// Simple Flutter widget rendering [ReferenceRouterAdapter]'s in-memory stack.
final class ReferenceRouterView extends StatelessWidget {
  const ReferenceRouterView({required this.router, super.key});

  final ReferenceRouterAdapter router;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<ReferenceRouteEntry>>(
        valueListenable: router.stackListenable,
        builder: (context, entries, _) {
          if (entries.isEmpty) return const SizedBox.shrink();
          return Stack(
            fit: StackFit.expand,
            children: [
              for (final entry in entries)
                Offstage(
                  key: ValueKey<String>(entry.instanceId),
                  offstage: !entry.visible,
                  child: entry.binding.bind(
                    Builder(
                      builder: (routeContext) =>
                          entry.definition.builder(routeContext, entry.route),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}
