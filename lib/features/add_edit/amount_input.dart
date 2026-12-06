import 'package:flutter/foundation.dart';
import 'package:gastos/core/utils/money.dart';

/// Immutable model of the amount being typed on the keypad, in cents.
///
/// Rules: comma is the decimal separator, at most 2 decimals, no leading
/// zeros, capped at 999.999.999,99.
@immutable
class AmountInput {
  const AmountInput._(this._pesos, this._decimals, this._hasComma);

  const AmountInput.empty() : this._(0, '', false);

  /// Starts from an existing amount (e.g. when editing a transaction).
  factory AmountInput.fromCents(int cents) {
    final abs = cents.abs().clamp(0, maxCents);
    final pesos = abs ~/ 100;
    final c = abs % 100;
    if (c == 0) return AmountInput._(pesos, '', false);
    final dec = c.toString().padLeft(2, '0');
    return AmountInput._(pesos, dec.endsWith('0') ? dec[0] : dec, true);
  }

  static const int maxPesos = 999999999;
  static const int maxCents = maxPesos * 100 + 99;

  final int _pesos;
  final String _decimals;
  final bool _hasComma;

  int get cents =>
      _pesos * 100 +
      (_decimals.isEmpty ? 0 : int.parse(_decimals.padRight(2, '0')));

  bool get isEmpty => _pesos == 0 && !_hasComma;

  AmountInput pressDigit(int d) {
    assert(d >= 0 && d <= 9);
    if (d < 0 || d > 9) return this;
    if (_hasComma) {
      if (_decimals.length >= 2) return this;
      return AmountInput._(_pesos, '$_decimals$d', true);
    }
    final next = _pesos * 10 + d;
    if (next > maxPesos) return this;
    return AmountInput._(next, '', false);
  }

  AmountInput pressDecimal() =>
      _hasComma ? this : AmountInput._(_pesos, '', true);

  AmountInput backspace() {
    if (_hasComma) {
      if (_decimals.isNotEmpty) {
        return AmountInput._(
          _pesos,
          _decimals.substring(0, _decimals.length - 1),
          true,
        );
      }
      return AmountInput._(_pesos, '', false);
    }
    return AmountInput._(_pesos ~/ 10, '', false);
  }

  AmountInput clear() => const AmountInput.empty();

  /// Text without the `$` symbol: "0", "1.234,", "1.234,5", "1.234,56".
  String get display {
    // Reuse the central formatter for the integer part: "$ 1.234,00".
    final formatted = formatCents(_pesos * 100);
    // Drop "$" + (non-breaking) space and the trailing ",00".
    final pesos = formatted.substring(2, formatted.length - 3);
    return _hasComma ? '$pesos,$_decimals' : pesos;
  }

  @override
  bool operator ==(Object other) =>
      other is AmountInput &&
      other.cents == cents &&
      other._hasComma == _hasComma &&
      other._decimals == _decimals;

  @override
  int get hashCode => Object.hash(cents, _hasComma, _decimals);

  @override
  String toString() => 'AmountInput($display)';
}
