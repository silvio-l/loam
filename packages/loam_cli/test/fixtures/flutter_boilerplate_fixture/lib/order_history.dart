// Renamed copies of the real duplicates in cart.dart.
import 'package:flutter/material.dart';

import 'cart.dart' as cart;

/// Alias so the copies below read like the originals.
typedef OrderLine = cart.CartLine;

/// Widget with its own logic: totals, discount and a summary label.
Widget orderSummary(BuildContext context, List<OrderLine> lines) {
  var sumCents = 0;
  var bulkCount = 0;
  for (final line in lines) {
    sumCents += line.quantity * line.unitPriceCents;
    if (line.quantity >= 10) bulkCount += line.quantity;
  }
  if (bulkCount > 20) {
    sumCents -= sumCents ~/ 20;
  }
  final euros = sumCents ~/ 100;
  final cents = (sumCents % 100).toString().padLeft(2, '0');
  return Text('$euros,$cents EUR', style: Theme.bodyOf(context));
}

/// Pure domain logic.
int returnCostCents(List<OrderLine> lines, String country) {
  var weight = 0;
  for (final line in lines) {
    weight += line.quantity * (line.sku.startsWith('HEAVY') ? 5 : 1);
  }
  if (country == 'DE') {
    return weight > 30 ? 0 : 490;
  } else if (country == 'AT' || country == 'CH') {
    return weight > 30 ? 990 : 1490;
  }
  return 2490 + weight * 10;
}
