import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/money.dart';
import '../../data/daos/settings_dao.dart';
import '../../data/providers.dart';
import '../../domain/iol_snapshot.dart';

/// Opens a new Claude chat with [prompt] (the Claude app if installed). The
/// prompt is also copied, in case the link does not fill it in. A text too
/// long for a link goes with [prefill] off: it only travels copied.
Future<void> openClaude(
  BuildContext context,
  String prompt, {
  bool prefill = true,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: prompt));
  var opened = false;
  try {
    opened = await launchUrl(
      Uri.https('claude.ai', '/new', prefill ? {'q': prompt} : null),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {}
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        opened && !prefill
            ? 'Ya está copiado: pegalo en la charla nueva.'
            : opened
            ? 'Si el pedido no aparece escrito, pegalo: ya está copiado.'
            : 'No pude abrir Claude. El pedido quedó copiado: pegalo en una '
                  'charla nueva.',
      ),
    ),
  );
}

/// "Actualizar desde IOL": Claude reads the portfolio with its IOL connector
/// and the answer comes back by the clipboard.
Future<void> showIolSyncSheet(
  BuildContext context,
  int accountId,
  String currency,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => IolSyncSheet(accountId: accountId, currency: currency),
);

class IolSyncSheet extends ConsumerStatefulWidget {
  const IolSyncSheet({
    super.key,
    required this.accountId,
    required this.currency,
  });

  final int accountId;
  final String currency;

  @override
  ConsumerState<IolSyncSheet> createState() => _IolSyncSheetState();
}

class _IolSyncSheetState extends ConsumerState<IolSyncSheet>
    with WidgetsBindingObserver {
  IolSnapshot? _found;
  bool _missing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readClipboard(quiet: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Claude with the answer copied.
    if (state == AppLifecycleState.resumed) _readClipboard(quiet: true);
  }

  Future<void> _readClipboard({bool quiet = false}) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final snapshot = parseIolSnapshot(
      data?.text ?? '',
      usdRateCents: ref.read(usdRateProvider).value,
    );
    if (!mounted) return;
    setState(() {
      if (snapshot != null) _found = snapshot;
      _missing = !quiet && snapshot == null;
    });
  }

  Future<void> _apply(IolSnapshot snapshot) async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final accounts = ref.read(accountsDaoProvider);
    final investments = ref.read(investmentsDaoProvider);
    final settings = ref.read(settingsDaoProvider);
    final id = widget.accountId;
    final key = SettingsDao.iolSnapshotKey(id);

    final rate = ref.read(usdRateProvider).value;
    final value = fromArsCents(snapshot.totalArsCents, widget.currency, rate);
    if (value == null) {
      setState(() => _saving = false);
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Cargá la cotización del dólar en Ajustes para pasar el total.',
          ),
        ),
      );
      return;
    }

    final previousBalance = await accounts.balanceOf(id);
    final previousSnapshot = await settings.getValue(key);
    await investments.ensureBaseline(id);
    final valuationId = await investments.addValuation(id, value);
    await settings.setValue(key, snapshot.encode());
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Portfolio actualizado: ${formatMoney(value, widget.currency)}',
        ),
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () async {
            await investments.removeValuation(valuationId, id, previousBalance);
            if (previousSnapshot == null) {
              await settings.deleteValue(key);
            } else {
              await settings.setValue(key, previousSnapshot);
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final found = _found;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final stale =
        found != null &&
        DateTime.now().difference(found.date) > const Duration(days: 1);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Actualizar desde IOL', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '1. Abrí Claude y mandá el pedido (con el conector de IOL '
              'activado).\n2. Copiá la respuesta y volvé acá.',
              style: muted,
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () => openClaude(context, iolSyncPrompt()),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Abrir Claude'),
            ),
            const SizedBox(height: 16),
            if (found == null) ...[
              OutlinedButton.icon(
                onPressed: _readClipboard,
                icon: const Icon(Icons.content_paste),
                label: const Text('Pegar resultado'),
              ),
              if (_missing) ...[
                const SizedBox(height: 8),
                Text(
                  'No encontré la respuesta de Claude en el portapapeles. '
                  'Copiala entera y probá de nuevo.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ] else ...[
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(formatMoney(found.totalArsCents, kArs)),
                  subtitle: Text(
                    [
                      '${found.holdings.length} activos · '
                          '${DateFormat('d/M HH:mm').format(found.date)}',
                      'Activos en pesos: '
                          '${formatMoney(found.holdingsArsCents, kArs)}',
                      'Efectivo (con lo comprometido en órdenes): '
                          '${formatMoney(found.cashArsCents, kArs)}',
                      if (found.usdCents != 0)
                        'En dólares: ${formatMoney(found.usdCents, kUsd)}'
                            '${found.mepRateCents == null ? '' : ' a ${formatMoney(found.mepRateCents!, kArs)}'}',
                      if (stale) 'Ojo: estos datos tienen más de un día.',
                    ].join('\n'),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _saving ? null : () => _apply(found),
                icon: const Icon(Icons.done),
                label: const Text('Aplicar'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Consultar a Claude": confirms the risk (remembered) and opens the
/// advisory chat with the goals and the active learnings.
Future<void> consultInvestments(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _GoalSheet(),
    );

const _riskInfo = {
  'conservador': (Icons.shield_outlined, 'Cuidar lo que tengo'),
  'moderado': (Icons.balance, 'Equilibrio'),
  'agresivo': (Icons.rocket_launch_outlined, 'Más crecimiento'),
};

class _GoalSheet extends ConsumerStatefulWidget {
  const _GoalSheet();

  @override
  ConsumerState<_GoalSheet> createState() => _GoalSheetState();
}

class _GoalSheetState extends ConsumerState<_GoalSheet> {
  String _risk = 'moderado';
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsDaoProvider);
    settings.getValue(SettingsDao.investRiskKey).then((v) {
      if (v != null && kRiskProfiles.contains(v) && mounted) {
        setState(() => _risk = v);
      }
    });
  }

  Future<void> _open() async {
    setState(() => _opening = true);
    final settings = ref.read(settingsDaoProvider);
    await settings.setValue(SettingsDao.investRiskKey, _risk);
    final goals = await ref.read(goalsDaoProvider).allGoals();
    final pending = goals.where((g) => g.reachedAt == null);
    final learnings = await ref.read(reflectionsDaoProvider).activeLearnings();
    if (!mounted) return;
    final prompt = iolAdvisorPrompt(
      risk: _risk,
      nextGoalUsdCents: pending.firstOrNull?.targetUsdCents,
      finalGoalUsdCents: goals.lastOrNull?.targetUsdCents,
      learnings: learnings,
    );
    // openClaude grabs the messenger right away, before the sheet closes.
    final opening = openClaude(context, prompt);
    Navigator.pop(context);
    await opening;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final label = theme.textTheme.labelLarge?.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: scheme.primaryContainer,
                  foregroundColor: scheme.onPrimaryContainer,
                  child: const Icon(Icons.auto_awesome),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Consultar a Claude',
                        style: theme.textTheme.titleLarge,
                      ),
                      Text(
                        'Revisa tu cartera, investiga y te propone órdenes.',
                        style: muted,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),
            Text('Riesgo', style: label),
            const SizedBox(height: 8),
            IntrinsicHeight(
              child: Row(
                // Same height for all three cards.
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, r) in kRiskProfiles.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _RiskOption(
                        icon: _riskInfo[r]!.$1,
                        title: '${r[0].toUpperCase()}${r.substring(1)}',
                        caption: _riskInfo[r]!.$2,
                        selected: _risk == r,
                        onTap: () => setState(() => _risk = r),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
            const _Note(
              icon: Icons.verified_user_outlined,
              text:
                  'No opera sin tu confirmación en el chat, y IOL te pide '
                  'aprobar cada orden por mail.',
            ),
            const _Note(
              icon: Icons.power_outlined,
              text: 'Activá el conector de IOL en esa charla.',
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: _opening ? null : _open,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Abrir Claude'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RiskOption extends StatelessWidget {
  const _RiskOption({
    required this.icon,
    required this.title,
    required this.caption,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String caption;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurface;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            // Same width selected or not, so the cards stay aligned.
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: 2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: selected ? scheme.primary : fg),
                const SizedBox(height: 6),
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  caption,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: selected ? fg : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
