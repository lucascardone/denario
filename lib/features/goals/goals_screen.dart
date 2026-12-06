import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../core/utils/money.dart';
import '../../data/daos/settings_dao.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../domain/goals.dart';
import '../../domain/reflection.dart';
import '../accounts/iol_sync_sheet.dart';

/// "Estás a 30 años de tu objetivo final" + why.
class GoalsScreen extends ConsumerWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = ref.watch(goalsProvider).value ?? const <Goal>[];
    final projection = ref.watch(goalProjectionProvider);
    final saving = ref.watch(monthlySavingProvider);
    final pace = realPacePct([
      for (final s in ref.watch(netWorthSnapshotsProvider).value ?? const [])
        s.usdCents as int,
    ]);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Objetivos'),
        actions: [
          IconButton(
            tooltip: 'Supuestos',
            onPressed: () => _editAssumptions(context),
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      body: projection == null
          ? const _NoRate()
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (goals.isNotEmpty)
                  _Hero(projection: projection, target: goals.last),
                if (saving != null && saving.months == 0) ...[
                  const SizedBox(height: 12),
                  const _Warning(
                    'Todavía no hay un mes completo cargado: la predicción '
                    'cuenta tu ahorro como US\$ 0.',
                  ),
                ] else if (saving != null && saving.negative) ...[
                  const SizedBox(height: 12),
                  const _Warning(
                    'En los últimos meses salió más de lo que entró: la '
                    'predicción cuenta tu ahorro como US\$ 0. Revisá que '
                    'tus ingresos estén cargados.',
                  ),
                ],
                const SizedBox(height: 20),
                _Title(
                  'Escalones',
                  trailing: IconButton(
                    tooltip: 'Agregar escalón',
                    onPressed: () => _editGoal(context, null),
                    icon: const Icon(Icons.add),
                  ),
                ),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final g in goals)
                        _GoalTile(goal: g, projection: projection),
                      if (goals.isEmpty)
                        ListTile(
                          leading: const Icon(Icons.flag_outlined),
                          title: const Text('Poné tu primer objetivo'),
                          subtitle: const Text(
                            'Un monto en dólares de hoy. Podés sumar '
                            'escalones intermedios; el más grande es tu '
                            'objetivo final.',
                          ),
                          trailing: const Icon(Icons.add),
                          onTap: () => _editGoal(context, null),
                        ),
                    ],
                  ),
                ),
                if (goals.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const _Title('Por qué'),
                  _Why(
                    projection: projection,
                    target: goals.last.targetUsdCents,
                    pacePct: pace,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: () => openClaude(
                      context,
                      goalsPrompt(
                        projection: projection,
                        goals: [
                          for (final g in goals)
                            (
                              name: g.name,
                              targetUsdCents: g.targetUsdCents,
                              months: projection.monthsTo(g.targetUsdCents),
                            ),
                        ],
                      ),
                    ),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: const Text('Analizar con Claude'),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Es una proyección con supuestos, no un pronóstico. Todo '
                  'está en dólares de hoy, con la cotización de Ajustes.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
    );
  }
}

class _NoRate extends StatelessWidget {
  const _NoRate();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Para medir tus objetivos en dólares, cargá la cotización.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.push(Routes.settings),
              child: const Text('Ir a Ajustes'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.projection, required this.target});

  final GoalProjection projection;
  final Goal target;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final goal = target.targetUsdCents;
    final months = projection.monthsTo(goal);
    final worse = projection
        .withReturnDelta(-kScenarioSpreadPct)
        .monthsTo(goal);
    final better = projection
        .withReturnDelta(kScenarioSpreadPct)
        .monthsTo(goal);
    final progress = (projection.netWorthUsdCents / goal).clamp(0.0, 1.0);
    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              months == 0
                  ? '¡Llegaste a tu objetivo final!'
                  : 'Estás a ${formatMonths(months)} de tu objetivo final',
              style: theme.textTheme.headlineSmall?.copyWith(
                color: scheme.onPrimaryContainer,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 10,
                backgroundColor: scheme.surface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${formatMoney(projection.netWorthUsdCents, kUsd)} de '
              '${formatMoney(goal, kUsd)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
            if (months != 0 && worse != better) ...[
              const SizedBox(height: 4),
              Text(
                'Si rinde peor: ${formatMonths(worse)}. '
                'Si rinde mejor: ${formatMonths(better)}.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 20, color: scheme.primary),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _GoalTile extends StatelessWidget {
  const _GoalTile({required this.goal, required this.projection});

  final Goal goal;
  final GoalProjection projection;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reached = goal.reachedAt != null;
    final months = projection.monthsTo(goal.targetUsdCents);
    return ListTile(
      leading: Icon(
        reached ? Icons.check_circle : Icons.flag_outlined,
        color: reached ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: Text(goal.name),
      subtitle: Text(formatMoney(goal.targetUsdCents, kUsd)),
      trailing: Text(
        reached
            ? 'Alcanzado'
            : months == 0
            ? 'Ya llegaste'
            : 'en ${formatMonths(months)}',
      ),
      onTap: () => _editGoal(context, goal),
    );
  }
}

class _Why extends StatelessWidget {
  const _Why({
    required this.projection,
    required this.target,
    required this.pacePct,
  });

  final GoalProjection projection;
  final int target;
  final double? pacePct;

  @override
  Widget build(BuildContext context) {
    final levers = goalLevers(projection, target);
    final real = projection.realReturnPct;
    final pesos = (projection.pesoShare * 100).round();
    final saving = formatGain(levers.base, levers.moreSaving);
    final more = formatGain(levers.base, levers.moreReturn);
    final noPesos = formatGain(levers.base, levers.noPesos);
    final lines = [
      'Ahorrás ${formatMoney(projection.monthlyUsdCents, kUsd)} por mes y tu '
          'plata rinde ${real.toStringAsFixed(1)}% por año sobre la inflación '
          'del dólar.',
      if (saving != null) 'Con US\$ 100 más por mes, $saving.',
      if (more != null) 'Con 1 punto más de rendimiento, $more.',
      if (pesos > 0 && noPesos != null)
        'Tenés $pesos% en pesos: sin eso, $noPesos.',
      if (pacePct != null)
        'Tu ritmo real del último tiempo: '
            '${pacePct!.toStringAsFixed(1)}% por año en dólares.',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(l),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _editGoal(BuildContext context, Goal? goal) => showDialog<void>(
  context: context,
  builder: (_) => _GoalDialog(goal: goal),
);

class _GoalDialog extends ConsumerStatefulWidget {
  const _GoalDialog({this.goal});

  final Goal? goal;

  @override
  ConsumerState<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends ConsumerState<_GoalDialog> {
  late final _name = TextEditingController(text: widget.goal?.name);
  late final _amount = TextEditingController(
    text: widget.goal == null ? null : '${widget.goal!.targetUsdCents ~/ 100}',
  );

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  int? get _cents {
    final n = int.tryParse(_amount.text);
    return n == null || n <= 0 ? null : n * 100;
  }

  bool get _valid => _name.text.trim().isNotEmpty && _cents != null;

  Future<void> _save() async {
    final dao = ref.read(goalsDaoProvider);
    final goal = widget.goal;
    if (goal == null) {
      await dao.addGoal(_name.text.trim(), _cents!);
    } else {
      await dao.updateGoal(goal.id, _name.text.trim(), _cents!);
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    await ref.read(goalsDaoProvider).deleteGoal(widget.goal!.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.goal == null ? 'Nuevo escalón' : 'Editar escalón'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: widget.goal == null,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Nombre',
              hintText: 'Ej. Casa',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Monto en dólares de hoy',
              prefixText: 'US\$ ',
            ),
          ),
        ],
      ),
      actions: [
        if (widget.goal != null)
          TextButton(onPressed: _delete, child: const Text('Borrar')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _valid ? _save : null,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

Future<void> _editAssumptions(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _Assumptions());

class _Assumptions extends ConsumerStatefulWidget {
  const _Assumptions();

  @override
  ConsumerState<_Assumptions> createState() => _AssumptionsState();
}

class _AssumptionsState extends ConsumerState<_Assumptions> {
  late final GoalAssumptions _a = ref.read(goalAssumptionsProvider);
  late final _usd = TextEditingController(text: '${_a.usdReturnPct}');
  late final _inflation = TextEditingController(text: '${_a.usdInflationPct}');
  late final _peso = TextEditingController(text: '${_a.pesoReturnInUsdPct}');

  @override
  void dispose() {
    _usd.dispose();
    _inflation.dispose();
    _peso.dispose();
    super.dispose();
  }

  double? _pct(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.'));

  bool get _valid =>
      _pct(_usd) != null && _pct(_inflation) != null && _pct(_peso) != null;

  Future<void> _save() async {
    await ref
        .read(settingsDaoProvider)
        .setValue(
          SettingsDao.goalAssumptionsKey,
          GoalAssumptions(
            usdReturnPct: _pct(_usd)!,
            usdInflationPct: _pct(_inflation)!,
            pesoReturnInUsdPct: _pct(_peso)!,
          ).encode(),
        );
    if (mounted) Navigator.pop(context);
  }

  Widget _field(TextEditingController c, String label, String help) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        helperText: help,
        helperMaxLines: 2,
        suffixText: '% por año',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Supuestos'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(
              _usd,
              'Rendimiento en dólares',
              'Lo que rinde lo que sigue al dólar: CEDEARs, bonos, dólares.',
            ),
            _field(
              _inflation,
              'Inflación del dólar',
              'Lo que pierde de valor el dólar cada año.',
            ),
            _field(
              _peso,
              'Pesos medidos en dólares',
              'Tasas menos la caída del peso. Negativo si el peso pierde.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _valid ? _save : null,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Top of the current month: years to the final goal and the next step. It
/// also keeps the monthly net worth and the reached goals up to date.
class GoalHomeCard extends ConsumerStatefulWidget {
  const GoalHomeCard({super.key});

  @override
  ConsumerState<GoalHomeCard> createState() => _GoalHomeCardState();
}

class _GoalHomeCardState extends ConsumerState<GoalHomeCard> {
  @override
  void initState() {
    super.initState();
    ref.listenManual(netWorthProvider, (_, worth) {
      if (worth == null) return;
      final dao = ref.read(goalsDaoProvider);
      dao.recordSnapshot(
        month: monthKey(DateTime.now()),
        usdCents: worth.usdCents,
        arsCents: worth.arsCents,
        rateCents: worth.rateCents,
      );
      dao.markReached(worth.usdCents);
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final goals = ref.watch(goalsProvider).value ?? const <Goal>[];
    final projection = ref.watch(goalProjectionProvider);
    if (goals.isEmpty || projection == null) return const SizedBox.shrink();
    final next = goals.where((g) => g.reachedAt == null).firstOrNull;
    final months = projection.monthsTo(goals.last.targetUsdCents);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(Icons.flag_outlined, color: theme.colorScheme.primary),
          title: Text(
            months == 0
                ? '¡Llegaste a tu objetivo final!'
                : 'Estás a ${formatMonths(months)} de tu objetivo final',
          ),
          subtitle: next == null
              ? null
              : Text(
                  'Próximo escalón: ${formatMoney(next.targetUsdCents, kUsd)}',
                ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(Routes.goals),
        ),
      ),
    );
  }
}
