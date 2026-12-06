import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/router/app_router.dart';
import '../../data/database.dart';
import '../../data/database_provider.dart';
import '../../data/export/claude_report.dart';
import '../../data/providers.dart';
import '../../domain/reflection.dart';
import '../accounts/iol_sync_sheet.dart';

/// The month the screen closes: the one due, or else the last one finished.
DateTime _targetMonth(DateTime now) =>
    reflectionMonth(now) ?? DateTime(now.year, now.month - 1);

/// End of the month: one talk about the investments, one about the expenses.
class ReflectionScreen extends ConsumerStatefulWidget {
  const ReflectionScreen({super.key});

  @override
  ConsumerState<ReflectionScreen> createState() => _ReflectionScreenState();
}

class _ReflectionScreenState extends ConsumerState<ReflectionScreen>
    with WidgetsBindingObserver {
  final DateTime _month = _targetMonth(DateTime.now());
  bool _reviewing = false;

  String get _key => monthKey(_month);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Claude with the answer copied.
    if (state == AppLifecycleState.resumed) _paste(quiet: true);
  }

  Future<void> _paste({bool quiet = false}) async {
    if (_reviewing) return;
    final messenger = ScaffoldMessenger.of(context);
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    final parsed =
        parseReflection(text, ReflectionKind.investments) ??
        parseReflection(text, ReflectionKind.expenses);
    if (!mounted) return;
    if (parsed == null) {
      if (!quiet) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'No encontré la respuesta de Claude en el portapapeles. '
              'Copiala entera y probá de nuevo.',
            ),
          ),
        );
      }
      return;
    }
    final saved = await ref
        .read(reflectionsDaoProvider)
        .watchMonth(parsed.month, parsed.kind)
        .first;
    if (!mounted || (quiet && saved?.summary == parsed.summary)) return;
    _reviewing = true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ReflectionReviewSheet(parsed: parsed),
    );
    _reviewing = false;
  }

  Future<void> _startInvestments() async {
    final dao = ref.read(reflectionsDaoProvider);
    final learnings = await dao.activeLearnings();
    final past = await dao.all(ReflectionKind.investments);
    final previous = past.where((r) => r.month != _key).firstOrNull;
    if (!mounted) return;
    await openClaude(
      context,
      investmentsReflectionPrompt(
        month: _key,
        learnings: learnings,
        previousSummary: previous?.summary,
      ),
    );
  }

  Future<void> _startExpenses() async {
    final report = await ClaudeReportService(ref.read(appDatabaseProvider))
        .buildExpensesMonth(_month);
    if (!mounted) return;
    await openClaude(
      context,
      '${expensesReflectionPrompt(_key)}\n\n$report',
      prefill: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final args = (month: _key, kind: ReflectionKind.investments);
    final investments = ref.watch(reflectionProvider(args)).value;
    final expenses = ref
        .watch(reflectionProvider((month: _key, kind: ReflectionKind.expenses)))
        .value;
    final history =
        ref.watch(reflectionsProvider(ReflectionKind.investments)).value ??
        const <MonthlyReflection>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Reflexión de fin de mes')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            'Cerrá ${monthLabel(_key)}',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Son dos charlas separadas: tus inversiones no se mezclan con '
            'tus gastos. Abrí Claude, copiá su respuesta y volvé.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          _TalkCard(
            icon: Icons.trending_up,
            title: 'Inversiones',
            subtitle:
                'Cómo vino el mes, qué aprendimos y qué mejorar. Activá el '
                'conector de IOL.',
            done: investments,
            onOpen: _startInvestments,
            onPaste: _paste,
          ),
          const SizedBox(height: 12),
          _TalkCard(
            icon: Icons.receipt_long_outlined,
            title: 'Gastos',
            subtitle:
                'Dónde gastaste de más. El resumen queda copiado: pegalo en '
                'Claude. No necesita el conector de IOL.',
            done: expenses,
            onOpen: _startExpenses,
            onPaste: _paste,
          ),
          if (history.any((r) => decodeItems(r.items).isNotEmpty)) ...[
            const SizedBox(height: 24),
            Text(
              'Aprendizajes',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Los activos se suman a "Consultar a Claude" (hasta '
              '$kMaxLearnings, los más nuevos primero).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final r in history)
                    for (final (i, item) in decodeItems(r.items).indexed)
                      SwitchListTile(
                        value: item.active,
                        title: Text(item.text),
                        subtitle: Text(monthLabel(r.month)),
                        onChanged: (on) {
                          final items = decodeItems(r.items);
                          items[i] = item.copyWith(active: on);
                          ref
                              .read(reflectionsDaoProvider)
                              .setItems(r.id, encodeItems(items));
                        },
                      ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TalkCard extends StatelessWidget {
  const _TalkCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.done,
    required this.onOpen,
    required this.onPaste,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final MonthlyReflection? done;
  final VoidCallback onOpen;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                if (done != null)
                  Icon(Icons.check_circle, color: scheme.primary, size: 20),
              ],
            ),
            const SizedBox(height: 8),
            Text(done?.summary ?? subtitle),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(
                    done == null ? 'Abrir Claude' : 'Hacerla de nuevo',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onPaste,
                  icon: const Icon(Icons.content_paste),
                  label: const Text('Pegar respuesta'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What Claude answered. Learnings start unticked: only what the user picks
/// goes into the next prompts.
class ReflectionReviewSheet extends ConsumerStatefulWidget {
  const ReflectionReviewSheet({super.key, required this.parsed});

  final ParsedReflection parsed;

  @override
  ConsumerState<ReflectionReviewSheet> createState() =>
      _ReflectionReviewSheetState();
}

class _ReflectionReviewSheetState extends ConsumerState<ReflectionReviewSheet> {
  late final _items = [...widget.parsed.items];

  bool get _isInvestments => widget.parsed.kind == ReflectionKind.investments;

  Future<void> _save() async {
    final p = widget.parsed;
    await ref
        .read(reflectionsDaoProvider)
        .save(
          month: p.month,
          kind: p.kind,
          summary: p.summary,
          items: encodeItems(_items),
        );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = widget.parsed;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_isInvestments ? 'Inversiones' : 'Gastos'} de '
              '${monthLabel(p.month)}',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(p.summary),
            const SizedBox(height: 12),
            if (_isInvestments && _items.isNotEmpty)
              Text(
                'Marcá lo que quieras sumar a tus próximas consultas:',
                style: theme.textTheme.labelLarge,
              ),
            for (final (i, item) in _items.indexed)
              if (_isInvestments)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: item.active,
                  title: Text(item.text),
                  onChanged: (on) => setState(
                    () => _items[i] = item.copyWith(active: on ?? false),
                  ),
                )
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.text),
                  subtitle: item.category == null ? null : Text(item.category!),
                ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.done),
              label: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Home: the month to close is waiting.
class ReflectionBanner extends ConsumerWidget {
  const ReflectionBanner({super.key, required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = reflectionMonth(now);
    if (month == null) return const SizedBox.shrink();
    final key = monthKey(month);
    final investments = ref.watch(
      reflectionProvider((month: key, kind: ReflectionKind.investments)),
    );
    final expenses = ref.watch(
      reflectionProvider((month: key, kind: ReflectionKind.expenses)),
    );
    if (!investments.hasValue || !expenses.hasValue) {
      return const SizedBox.shrink();
    }
    if (investments.value != null && expenses.value != null) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: scheme.primary.withValues(alpha: 0.06),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.primary.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(Routes.reflection),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_outlined, color: scheme.primary),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cerrá ${DateFormat('MMMM', 'es_AR').format(month)}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Reflexión de inversiones y de gastos',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Claude's notes on the expenses of [month], under its summary.
class ClaudeNotesCard extends ConsumerWidget {
  const ClaudeNotesCard({super.key, required this.month});

  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reflection = ref
        .watch(
          reflectionProvider((
            month: monthKey(month),
            kind: ReflectionKind.expenses,
          )),
        )
        .value;
    if (reflection == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Notas de Claude',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(reflection.summary),
              for (final n in decodeItems(reflection.items)) ...[
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(
                    children: [
                      if (n.category != null)
                        TextSpan(
                          text: '${n.category}: ',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      TextSpan(text: n.text),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
