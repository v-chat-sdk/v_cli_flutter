import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

import '../features/orders/orders_module.dart';
import '../features/session/session_module.dart';

final class CommerceOrdersPage extends StatelessWidget {
  const CommerceOrdersPage({
    super.key,
    required this.session,
    required this.router,
  });

  final CommerceSession session;
  final VfRouter router;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final locale = Localizations.of<VfLocalization>(context, VfLocalization);
      String label(String key) => locale?.translate(key) ?? key;
      final orders = session.signedIn
          ? commerceOrders(session.data['orders'])
          : const <CommerceOrder>[];
      return Scaffold(
        appBar: AppBar(
          leading: BackButton(
            onPressed: () =>
                unawaited(router.go(const VfRoute<void>(name: 'catalog'))),
          ),
          title: Text(label('orders')),
        ),
        body: orders.isEmpty
            ? Center(child: Text(label('empty')))
            : ListView(
                children: [
                  for (final order in orders)
                    ListTile(
                      title: Text('${label('orders')} #${order.number}'),
                      subtitle: Text('${label('cart')}: ${order.items}'),
                    ),
                ],
              ),
      );
    },
  );
}
