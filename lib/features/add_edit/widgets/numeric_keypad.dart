import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Cashew-style 4x3 keypad: 1-9, ",", 0, backspace (long press = clear).
class NumericKeypad extends StatelessWidget {
  const NumericKeypad({
    super.key,
    required this.onDigit,
    required this.onDecimal,
    required this.onBackspace,
    required this.onClear,
  });

  final ValueChanged<int> onDigit;
  final VoidCallback onDecimal;
  final VoidCallback onBackspace;
  final VoidCallback onClear;

  static const double keyHeight = 64;

  @override
  Widget build(BuildContext context) {
    Widget digit(int d) =>
        _Key(label: '$d', keyName: 'key_$d', onTap: () => onDigit(d));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in const [
          [1, 2, 3],
          [4, 5, 6],
          [7, 8, 9],
        ])
          Row(children: [for (final d in row) Expanded(child: digit(d))]),
        Row(
          children: [
            Expanded(
              child: _Key(label: ',', keyName: 'key_decimal', onTap: onDecimal),
            ),
            Expanded(child: digit(0)),
            Expanded(
              child: _Key(
                icon: Icons.backspace_outlined,
                keyName: 'key_backspace',
                semanticLabel: 'Borrar',
                onTap: onBackspace,
                onLongPress: onClear,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({
    this.label,
    this.icon,
    this.semanticLabel,
    required this.keyName,
    required this.onTap,
    this.onLongPress,
  });

  final String? label;
  final IconData? icon;
  final String? semanticLabel;
  final String keyName;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key(keyName),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          onLongPress: onLongPress == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onLongPress!();
                },
          child: Semantics(
            label: semanticLabel,
            child: SizedBox(
              height: NumericKeypad.keyHeight,
              child: Center(
                child: icon != null
                    ? Icon(icon, color: scheme.onSurface)
                    : Text(
                        label!,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(color: scheme.onSurface),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
