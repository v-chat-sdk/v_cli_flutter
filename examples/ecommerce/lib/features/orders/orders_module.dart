typedef CommerceOrder = ({int number, int items});

List<CommerceOrder> commerceOrders(Object? value) {
  if (value is! List<Object?>) return const [];
  return List.unmodifiable([
    for (final row in value)
      if (row case {'number': final int number, 'items': final int items})
        (number: number, items: items),
  ]);
}
