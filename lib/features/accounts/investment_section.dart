import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/utils/money.dart';
import '../../data/providers.dart';
import '../../domain/iol_snapshot.dart';
import 'accounts_screen.dart';
import 'iol_sync_sheet.dart';

const _gainColor = Color(0xFF2E9E5B);

String _pct(double v) =>
    '${v >= 0 ? '+' : ''}${NumberFormat('0.0', 'es_AR').format(v)}%';

String _signed(int cents, String currency) =>
    '${cents > 0 ? '+' : ''}${formatMoney(cents, currency)}';

/// Gain card, "Actualizar valor" and value history of an investment wallet.
class InvestmentSection extends ConsumerWidget {
  const InvestmentSection({
    super.key,
    required this.accountId,
    this.currency = kArs,
  });

  final int accountId;
  final String currency;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final perf = ref.watch(performanceProvider(accountId)).value;
    final history = ref.watch(valuationsProvider(accountId)).value ?? const [];
    final snapshot = ref.watch(iolSnapshotProvider(accountId)).value;
    if (perf == null) return const SizedBox.shrink();
    final gain = perf.gainCents;
    final color = gain < 0 ? theme.colorScheme.error : _gainColor;
    final stepGain = {for (final s in perf.steps) s.to: s.gainCents};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ganancia', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      _signed(gain, currency),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                    if (perf.returnPct case final pct?) ...[
                      const SizedBox(width: 8),
                      Text(
                        _pct(pct),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: color,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Pusiste ${formatMoney(perf.contributedCents, currency)}'
                  '${perf.since == null ? '' : ' desde el ${DateFormat('d/M/yy').format(perf.since!)}'}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          showIolSyncSheet(context, accountId, currency),
                      icon: const Icon(Icons.sync),
                      label: const Text('Actualizar desde IOL'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          updateInvestmentValue(context, accountId, currency),
                      icon: const Icon(Icons.edit_note),
                      label: const Text('A mano'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => consultInvestments(context),
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('Consultar a Claude'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (snapshot != null) _Holdings(snapshot: snapshot),
        if (history.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
            child: Text(
              'Historial de valores',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final v in history.take(12))
                  ListTile(
                    dense: true,
                    title: Text(formatMoney(v.valueCents, currency)),
                    subtitle: Text(DateFormat('d MMM yyyy').format(v.date)),
                    trailing: stepGain[v.date] == null
                        ? const Text('Inicio')
                        : Text(
                            _signed(stepGain[v.date]!, currency),
                            style: TextStyle(
                              color: stepGain[v.date]! < 0
                                  ? theme.colorScheme.error
                                  : _gainColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Asks for today's value of the investment and records it.
Future<void> updateInvestmentValue(
  BuildContext context,
  int accountId, [
  String currency = kArs,
]) async {
  final container = ProviderScope.containerOf(context);
  final current = await container
      .read(accountsDaoProvider)
      .balanceOf(accountId);
  if (!context.mounted) return;
  final value = await showDialog<int>(
    context: context,
    builder: (_) => _ValueDialog(current: current, currency: currency),
  );
  if (value == null) return;
  final dao = container.read(investmentsDaoProvider);
  await dao.ensureBaseline(accountId);
  await dao.addValuation(accountId, value);
}

class _ValueDialog extends StatefulWidget {
  const _ValueDialog({required this.current, required this.currency});

  final int current;
  final String currency;

  @override
  State<_ValueDialog> createState() => _ValueDialogState();
}

class _ValueDialogState extends State<_ValueDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int? get _value => parseSignedAmount(_controller.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('¿Cuánto vale hoy?'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]'))],
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          prefixText: '${currencySymbol(widget.currency)} ',
          helperText:
              'Antes: ${formatMoney(widget.current, widget.currency)}. '
              'Mirá el total en tu broker.',
          helperMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _value == null
              ? null
              : () => Navigator.pop(context, _value),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Last portfolio read from IOL: positions biggest first, then cash.
class _Holdings extends StatelessWidget {
  const _Holdings({required this.snapshot});

  final IolSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget? change(double? pct) {
      if (pct == null) return null;
      return Text(
        _pct(pct),
        style: theme.textTheme.bodySmall?.copyWith(
          color: pct < 0 ? theme.colorScheme.error : _gainColor,
          fontWeight: FontWeight.w600,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
          child: Text(
            'Tenencias · ${DateFormat('d/M HH:mm').format(snapshot.date)}',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final h in snapshot.sortedHoldings)
                ListTile(
                  dense: true,
                  title: Text(h.ticker),
                  subtitle: Text(
                    [
                      if (h.name.isNotEmpty) h.name,
                      '${NumberFormat.decimalPattern('es_AR').format(h.quantity)} u.',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(formatMoney(h.valueCents, h.currency)),
                      ?change(h.dayChangePct),
                    ],
                  ),
                ),
              if (snapshot.cashArsCents != 0)
                ListTile(
                  dense: true,
                  title: const Text('Efectivo en pesos'),
                  trailing: Text(formatMoney(snapshot.cashArsCents, kArs)),
                ),
              if (snapshot.cashUsdCents != 0)
                ListTile(
                  dense: true,
                  title: const Text('Efectivo en dólares'),
                  trailing: Text(formatMoney(snapshot.cashUsdCents, kUsd)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
