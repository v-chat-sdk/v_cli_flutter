import 'package:vf_contracts/vf_contracts.dart';

import '../catalog/catalog_module.dart';

/// The fixture uses the same pure reducer for optimistic and acknowledged data.
abstract final class CommerceCart {
  static Map<String, Object?> apply(Object? base, VfSyncCommand command) {
    final current = base is Map<String, Object?>
        ? base
        : const <String, Object?>{};
    final cart = Map<String, int>.from((current['cart'] as Map?) ?? {});
    final favorites = ((current['favorites'] as List?) ?? [])
        .cast<String>()
        .toSet();
    final payload = command.payload;
    if (payload is! Map<String, Object?> ||
        !commerceCatalog.any((item) => item.sku == payload['sku'])) {
      throw const FormatException('Unknown demo product.');
    }
    final sku = payload['sku'] as String;
    switch (command.type) {
      case 'commerce.add':
        cart[sku] = ((cart[sku] ?? 0) + 1).clamp(1, 20);
      case 'commerce.favorite':
        if (!favorites.remove(sku)) favorites.add(sku);
      default:
        throw const FormatException('Unknown demo command.');
    }
    return {...current, 'cart': cart, 'favorites': favorites.toList()..sort()};
  }

  /// Computes the synthetic server's direct online checkout response.
  static Map<String, Object?> checkout(Object? base, int number) {
    final current = base is Map<String, Object?>
        ? base
        : const <String, Object?>{};
    final cart = Map<String, int>.from((current['cart'] as Map?) ?? {});
    final items = cart.values.fold(0, (sum, value) => sum + value);
    if (items == 0) return current;
    return {
      ...current,
      'cart': <String, int>{},
      'orders': [
        ...?current['orders'] as List?,
        {'number': number, 'items': items},
      ],
    };
  }

  static Map<String, Object?> projection(VfSyncJournalSnapshot state) {
    Map<String, Object?> result = Map<String, Object?>.from(
      (state.base.data as Map?) ?? {},
    );
    for (final row in state.records) {
      final command = row.command;
      if (command != null &&
          (row.status == VfSyncStatus.pending ||
              row.status == VfSyncStatus.syncing) &&
          command.type != 'commerce.checkout') {
        result = apply(result, command);
      }
    }
    return result;
  }
}
