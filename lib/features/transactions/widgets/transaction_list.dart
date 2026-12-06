import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show toBeginningOfSentenceCase;

import '../../../core/utils/category_icons.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../data/database.dart';
import '../../../data/providers.dart';
import '../selection.dart';

/// Day header + card of rows, one pair per day. Shared by Home and the
/// wallet screen. [txs] must already be sorted date desc; [hidden] are rows
/// just deleted (see [hiddenTxProvider]).
List<Widget> groupedTransactionRows(
  BuildContext context,
  List<TransactionWithDetails> txs,
  DateTime now, {
  Set<int> hidden = const {},
}) {
  final widgets = <Widget>[];
  DateTime? currentDay;
  var group = <TransactionWithDetails>[];

  void flush() {
    if (group.isEmpty) return;
    widgets
      ..add(_DayHeader(day: currentDay!, now: now, items: group))
      ..add(
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final t in group)
                TxRow(key: ValueKey('tx-${t.transaction.id}'), details: t),
            ],
          ),
        ),
      );
    group = [];
  }

  for (final t in txs) {
    if (hidden.contains(t.transaction.id)) continue;
    final day = dayOf(t.transaction.date);
    if (currentDay != day) {
      flush();
      currentDay = day;
    }
    group.add(t);
  }
  flush();
  return widgets;
}

/// "Miércoles 28 de octubre  -$ 15.000". While selecting, it selects or
/// unselects the whole day.
class _DayHeader extends ConsumerWidget {
  const _DayHeader({required this.day, required this.now, required this.items});

  final DateTime day;
  final DateTime now;
  final List<TransactionWithDetails> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selection = ref.watch(selectionProvider);
    final ids = [for (final t in items) t.transaction.id];
    final rate = ref.watch(usdRateProvider).value;
    final daySpent = items
        .where((t) => t.transaction.kind == TxKind.expense)
        .fold<int>(
          0,
          (sum, t) =>
              sum +
              (toArsCents(
                    t.transaction.amountCents,
                    t.transaction.currency,
                    rate,
                  ) ??
                  0),
        );
    final style = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final label = toBeginningOfSentenceCase(dayHeader(day, now));

    if (selection.isNotEmpty) {
      final all = ids.every(selection.contains);
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => ref.read(selectionProvider.notifier).toggleAll(ids),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: style?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(all ? 'Quitar día' : 'Seleccionar día', style: style),
              const SizedBox(width: 4),
              Icon(
                all ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 22,
                color: theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: style?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          // With one movement the total would just repeat its amount.
          if (daySpent > 0 && items.length > 1)
            Text('-${formatCents(daySpent)}', style: style),
        ],
      ),
    );
  }
}

/// One movement. Tap edits; swipe left deletes (with Deshacer); long press
/// starts selecting several. Screen readers get the same as named actions.
class TxRow extends ConsumerWidget {
  const TxRow({super.key, required this.details});

  final TransactionWithDetails details;

  static String? _nonEmpty(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tx = details.transaction;
    final selection = ref.watch(selectionProvider);
    final selecting = selection.isNotEmpty;
    final selected = selection.contains(tx.id);
    void toggle() => ref.read(selectionProvider.notifier).toggle(tx.id);
    void delete() => deleteTransactions(context, {tx.id});

    final String title;
    final String subtitle;
    final String amountText;
    final Color? amountColor;
    final Widget icon;
    if (tx.kind == TxKind.transfer) {
      title = _nonEmpty(tx.description) ?? 'Transferencia';
      final to = details.toAccount;
      final received = tx.transferAmountCents;
      subtitle =
          '${details.account.name} → ${to?.name ?? '?'}'
          '${received != null && to != null ? ' · entró ${formatMoney(received, to.currency)}' : ''}';
      amountText = formatMoney(tx.amountCents, tx.currency);
      amountColor = scheme.primary;
      icon = TxIcon(icon: Icons.swap_horiz, color: scheme.primary);
    } else {
      final cat = details.category;
      final catName = cat?.name ?? 'Sin categoría';
      title =
          _nonEmpty(tx.description) ?? _nonEmpty(tx.counterparty) ?? catName;
      // Mercado Pago is where almost everything happens: name only the
      // other wallets, so the category is not cut off.
      subtitle = details.account.type == AccountType.mercadoPago
          ? catName
          : '$catName · ${details.account.name}';
      final isIncome = tx.kind == TxKind.income;
      final amount = formatMoney(tx.amountCents, tx.currency);
      amountText = isIncome ? '+$amount' : '-$amount';
      amountColor = isIncome ? const Color(0xFF2E9E5B) : null;
      icon = TxIcon(
        icon: cat != null ? categoryIcon(cat.icon) : Icons.label_outline,
        color: cat != null ? Color(cat.color) : scheme.onSurfaceVariant,
      );
    }

    final tile = ListTile(
      selected: selected,
      selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.55),
      selectedColor: scheme.onSurface,
      onTap: selecting ? toggle : () => context.push('/edit/${tx.id}'),
      onLongPress: toggle,
      leading: AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: selected
            ? Container(
                key: const ValueKey('check'),
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.check, color: scheme.onPrimary),
              )
            : KeyedSubtree(key: const ValueKey('icon'), child: icon),
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text(
        amountText,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: amountColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    return Semantics(
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Borrar'): delete,
        CustomSemanticsAction(
          label: selected ? 'Quitar de la selección' : 'Seleccionar',
        ): toggle,
      },
      child: Dismissible(
        key: ValueKey('dismiss-${tx.id}'),
        direction: selecting
            ? DismissDirection.none
            : DismissDirection.endToStart,
        background: Container(
          color: scheme.error,
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Borrar',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onError,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.delete_outline, color: scheme.onError),
            ],
          ),
        ),
        onDismissed: (_) => delete(),
        child: tile,
      ),
    );
  }
}

/// Rounded-square tinted icon used in movement rows and pickers.
class TxIcon extends StatelessWidget {
  const TxIcon({super.key, required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(icon, color: color, size: 22),
    );
  }
}
