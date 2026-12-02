import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

import '../features/catalog/catalog_module.dart';
import '../features/session/session_module.dart';
import 'commerce_product_image.dart';

final class CommerceCatalogPage extends StatelessWidget {
  const CommerceCatalogPage({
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
      final quantities = (session.data['cart'] as Map?) ?? {};
      final favorites = (session.data['favorites'] as List?) ?? [];
      final count = quantities.values.whereType<int>().fold(
        0,
        (sum, n) => sum + n,
      );
      return Scaffold(
        appBar: AppBar(
          title: Text(label('catalog')),
          actions: [
            TextButton(
              onPressed: session.isBusy ? null : session.swapLocale,
              child: Text(session.locale == 'en' ? 'العربية' : 'English'),
            ),
            IconButton(
              tooltip: 'Theme',
              onPressed: session.isBusy ? null : session.toggleTheme,
              icon: Icon(session.isDark ? Icons.light_mode : Icons.dark_mode),
            ),
            TextButton(
              onPressed: () =>
                  unawaited(router.go(const VfRoute<void>(name: 'orders'))),
              child: Text(label('orders')),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Wrap(
              spacing: 18,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (index, account) in CommerceSession.accounts.indexed)
                  OutlinedButton(
                    onPressed: session.isBusy || session.account == account
                        ? null
                        : () => session.signIn(account),
                    child: Text('${label('signIn')} ${index == 0 ? 'A' : 'B'}'),
                  ),
                if (session.signedIn)
                  OutlinedButton(
                    onPressed: session.isBusy ? null : session.signOut,
                    child: Text(label('signOut')),
                  ),
                FilterChip(
                  label: Text(label(session.isOnline ? 'online' : 'offline')),
                  selected: session.isOnline,
                  onSelected: session.isBusy ? null : session.changeOnline,
                ),
                Text('${label('cart')}: $count'),
                if (session.pendingCount != 0)
                  Text('${session.pendingCount} ${label('queued')}'),
              ],
            ),
            if (session.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(error),
              ),
            const SizedBox(height: 16),
            for (final product in commerceCatalog)
              ListTile(
                title: Text(label(product.nameKey)),
                subtitle: Text(
                  'USD ${(product.cents / 100).toStringAsFixed(2)}',
                ),
                leading: CommerceProductImage(
                  sku: product.sku,
                  label: label(product.nameKey),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: label('favorite'),
                      icon: Icon(
                        favorites.contains(product.sku)
                            ? Icons.favorite
                            : Icons.favorite_border,
                      ),
                      onPressed: !session.signedIn || session.isBusy
                          ? null
                          : () => session.submit(
                              'commerce.favorite',
                              product.sku,
                            ),
                    ),
                    FilledButton(
                      onPressed: !session.signedIn || session.isBusy
                          ? null
                          : () => session.submit('commerce.add', product.sku),
                      child: Text(label('add')),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: !session.signedIn || count == 0 || session.isBusy
                  ? null
                  : () => session.submit('commerce.checkout'),
              child: Text(label('checkout')),
            ),
          ],
        ),
      );
    },
  );
}
