import 'package:flutter/material.dart';

import '../../../core/utils/money.dart';

/// Big amount with a smaller currency symbol ("$" or "US$"); scales down to
/// fit the available width. [text] is the output of `AmountInput.display`
/// (no currency symbol).
class AmountDisplay extends StatelessWidget {
  const AmountDisplay({
    super.key,
    required this.text,
    this.color,
    this.currency = kArs,
  });

  final String text;
  final Color? color;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = color ?? theme.colorScheme.onSurface;
    final big = theme.textTheme.displayMedium?.copyWith(
      color: c,
      fontWeight: FontWeight.w600,
    );
    final small = theme.textTheme.headlineMedium?.copyWith(
      color: c.withValues(alpha: 0.6),
    );
    return Semantics(
      label: 'Monto $text ${currency == kUsd ? 'dólares' : 'pesos'}',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(currencySymbol(currency), style: small),
            const SizedBox(width: 6),
            Text(text, key: const Key('amount_text'), style: big),
          ],
        ),
      ),
    );
  }
}
