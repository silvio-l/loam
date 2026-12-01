// Real duplicates: domain logic, copied once into order_history.dart (with
// renamed identifiers). They must stay reported.
import 'package:flutter/material.dart';

/// A line of the shopping cart.
class CartLine {
  /// Creates a line.
  const CartLine(this.sku, this.quantity, this.unitPriceCents);

  /// Stock keeping unit.
  final String sku;

  /// Ordered quantity.
  final int quantity;

  /// Unit price in cents.
  final int unitPriceCents;
}

/// Widget with its own logic: totals, discount and a summary label.
Widget cartSummary(BuildContext context, List<CartLine> lines) {
  var totalCents = 0;
  var bulkItems = 0;
  for (final line in lines) {
    totalCents += line.quantity * line.unitPriceCents;
    if (line.quantity >= 10) bulkItems += line.quantity;
  }
  if (bulkItems > 20) {
    totalCents -= totalCents ~/ 20;
  }
  final euros = totalCents ~/ 100;
  final cents = (totalCents % 100).toString().padLeft(2, '0');
  return Text('$euros,$cents EUR', style: Theme.bodyOf(context));
}

/// Pure domain logic.
int shippingCostCents(List<CartLine> lines, String country) {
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
