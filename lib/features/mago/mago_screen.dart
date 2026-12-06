import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/category_icons.dart';
import '../../core/utils/money.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../domain/categorizer.dart';
import '../../domain/mago.dart';
import '../../ingest/ingest_providers.dart';
import '../home/month_view.dart' show incomeColor;

/// `/mago?month=2026-11`: the month to review, this one by default.
DateTime magoMonthFrom(String? param, DateTime now) {
  final m = RegExp(r'^(\d{4})-(\d{1,2})$').firstMatch(param ?? '');
  if (m == null) return DateTime(now.year, now.month);
  return DateTime(int.parse(m[1]!), int.parse(m[2]!));
}

String magoRoute(DateTime month) =>
    '/mago?month=${DateFormat('yyyy-MM').format(month)}';

/// What will be saved for a movement missing in the app.
class _Choice {
  _Choice({
    required this.selected,
    required this.kind,
    this.categoryId,
    this.otherAccountId,
  });

  bool selected;
  TxKind kind;
  int? categoryId;

  /// The other wallet of a transfer between own wallets.
  int? otherAccountId;
}

/// "Revisar con MAGO": MAGO (Mercado Pago's assistant) lists the month, the
/// answer comes back by the clipboard and is compared with the app's
/// Mercado Pago wallet. Nothing is saved until "Aplicar".
class MagoScreen extends ConsumerStatefulWidget {
  const MagoScreen({super.key, required this.month});

  final DateTime month;

  @override
  ConsumerState<MagoScreen> createState() => _MagoScreenState();
}

class _MagoScreenState extends ConsumerState<MagoScreen>
    with WidgetsBindingObserver {
  List<MagoMovement> _movements = const [];
  var _outsideMonth = 0;
  var _parts = 0;
  Account? _mp;
  List<String> _owners = const [];
  final _choices = <String, _Choice>{};
  final _fixes = <String, bool>{};
  var _saving = false;
  var _readingImages = false;

  /// Mercado Pago's balance as MAGO gave it (the last one read).
  ({int available, int reserved})? _balance;

  /// "Aplicar" also leaves the MP wallet at [_balance].
  var _matchBalance = false;
  Map<int, String> _wallets = const {};

  DateTime get _month => widget.month;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    final accounts = ref.read(accountsDaoProvider);
    final mp =
        await accounts.mercadoPagoAccount() ?? await accounts.defaultAccount();
    final owners = await ref.read(settingsDaoProvider).ownerNames();
    final wallets = await accounts.watchAll().first;
    if (!mounted) return;
    setState(() {
      _mp = mp;
      _owners = owners;
      _wallets = {
        for (final w in wallets)
          if (w.id != mp.id && w.currency == mp.currency) w.id: w.name,
      };
    });
    await _readClipboard(quiet: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Mercado Pago with MAGO's answer copied.
    if (state == AppLifecycleState.resumed) _readClipboard(quiet: true);
  }

  bool _inMonth(DateTime d) => d.year == _month.year && d.month == _month.month;

  Future<void> _readClipboard({bool quiet = false}) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    await _ingest([data?.text ?? ''], strict: quiet, quiet: quiet);
  }

  /// Screenshots of MAGO's answer, read on the device (nothing to copy).
  Future<void> _readImages() async {
    if (_readingImages) return;
    setState(() => _readingImages = true);
    final texts = <String>[];
    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      final extractor = ref.read(textExtractorProvider);
      for (final f in files) {
        final path = f.path;
        if (path == null) continue;
        try {
          texts.add(await extractor.extractText(File(path)));
        } catch (_) {
          // One unreadable picture doesn't spoil the rest.
        }
      }
    } catch (e) {
      debugPrint('MAGO screenshots failed: ${e.runtimeType}');
    } finally {
      // The picker copies the pictures to the cache: they hold the month.
      await FilePicker.clearTemporaryFiles();
      if (mounted) setState(() => _readingImages = false);
    }
    if (texts.isEmpty || !mounted) return;
    await _ingest(texts, strict: false, quiet: false, fromImages: true);
  }

  /// Adds what [texts] hold (one per paste or picture: MAGO repeats rows
  /// across parts and screenshots overlap) and keeps the last balance seen.
  Future<void> _ingest(
    List<String> texts, {
    required bool strict,
    required bool quiet,
    bool fromImages = false,
  }) async {
    var merged = _movements;
    var read = 0;
    var inMonthCount = 0;
    ({int available, int reserved})? balance;
    for (final text in texts) {
      final found = parseMagoAnswer(text, strict: strict);
      if (strict && found.isEmpty && !text.contains(kMagoMarker)) continue;
      balance = parseMagoBalance(text) ?? balance;
      read += found.length;
      final inMonth = found.where((m) => _inMonth(m.date)).toList();
      inMonthCount += inMonth.length;
      merged = mergeMagoMovements(merged, inMonth);
    }
    if (!mounted) return;
    final added = merged.length - _movements.length;
    if (added == 0) {
      if (balance != null) setState(() => _balance = balance);
      if (!quiet) {
        _toast(
          read == 0
              ? fromImages
                    ? 'No encontré movimientos en esas capturas. Fijate que '
                          'se vea la respuesta de MAGO con las fechas.'
                    : 'No encontré movimientos en lo que copiaste. Copiá la '
                          'respuesta entera de MAGO y probá de nuevo.'
              : inMonthCount == 0
              ? 'Esos movimientos no son de ${_monthName()}.'
              : 'Esos movimientos ya los tenía.',
        );
      }
      return;
    }
    await _suggest(merged.sublist(_movements.length));
    if (!mounted) return;
    setState(() {
      _movements = merged;
      _outsideMonth += read - inMonthCount;
      _parts++;
      if (balance != null) _balance = balance;
    });
    if (_parts > 1 || !quiet) _toast('Sumé $added movimientos de MAGO.');
  }

  /// Default choice of each new movement: selected unless it looks like a
  /// transfer to the owner themself, with the category the app would pick.
  Future<void> _suggest(List<MagoMovement> fresh) async {
    final rules = ref.read(merchantRulesDaoProvider);
    final categoriesDao = ref.read(categoriesDaoProvider);
    final byKind = {
      for (final k in [TxKind.expense, TxKind.income])
        k: await categoriesDao.watchAll(kind: k).first,
    };
    for (final m in fresh) {
      if (_choices.containsKey(m.key)) continue;
      // To a bank or broker of the user (IOL, Naranja X...): between own
      // wallets, with the wallet already chosen.
      final wallet = ownWalletFor(m.counterparty, _wallets);
      final toSelf = wallet != null || isToSelf(m, _owners);
      int? categoryId;
      if (!toSelf) {
        final cats = byKind[m.kind]!;
        int? byName(String? name) =>
            cats.where((c) => c.name == name).firstOrNull?.id;
        final cp = m.counterparty?.trim() ?? '';
        final ruled = cp.isEmpty ? null : await rules.categoryFor(cp);
        categoryId = cats.any((c) => c.id == ruled) ? ruled : null;
        categoryId ??= byName(m.categoryHint);
        if (categoryId == null && m.kind == TxKind.expense) {
          categoryId = byName(suggestCategoryName(cp));
        }
      }
      _choices[m.key] = _Choice(
        selected: !toSelf || wallet != null,
        kind: toSelf ? TxKind.transfer : m.kind,
        categoryId: categoryId,
        otherAccountId: wallet,
      );
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  String _monthName() => DateFormat('MMMM', 'es_AR').format(_month);

  Future<void> _askMago() async {
    await Clipboard.setData(ClipboardData(text: magoPrompt(_month)));
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse('mercadopago://home'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (!mounted) return;
    _toast(
      opened
          ? 'Pedido copiado. Abrí MAGO y pegalo.'
          : 'Pedido copiado. Abrí Mercado Pago, entrá a MAGO y pegalo.',
    );
  }

  void _restart() => setState(() {
    _movements = const [];
    _outsideMonth = 0;
    _parts = 0;
    _balance = null;
    _matchBalance = false;
    _choices.clear();
    _fixes.clear();
  });

  /// The app's movements of the MP wallet this month, seen from it.
  List<AppMovement> _appMovements(List<TransactionWithDetails> txs) {
    final mp = _mp;
    if (mp == null) return const [];
    return [
      for (final d in txs)
        if (d.transaction.accountId == mp.id ||
            d.transaction.transferAccountId == mp.id)
          _appMovement(d.transaction, mp.id),
    ];
  }

  AppMovement _appMovement(Transaction t, int mpId) {
    final incomingTransfer =
        t.kind == TxKind.transfer && t.transferAccountId == mpId;
    return AppMovement(
      id: t.id,
      date: t.date,
      amountCents: incomingTransfer
          ? t.transferAmountCents ?? t.amountCents
          : t.amountCents,
      inflow: t.kind == TxKind.income || incomingTransfer,
      kind: t.kind,
      counterparty: t.counterparty ?? t.description,
      externalId: t.externalId,
    );
  }

  String _fixKey(MagoMismatch m) => '${m.app.id}';

  /// How much the MP wallet moves if "Aplicar" runs with today's choices.
  int _pendingEffect(MagoReconciliation r) {
    int signed(int cents, bool inflow) => inflow ? cents : -cents;
    var effect = 0;
    for (final m in r.missing) {
      if (_choices[m.key]?.selected ?? false) {
        effect += signed(m.amountCents, m.inflow);
      }
    }
    for (final f in r.mismatches) {
      if (!(_fixes[_fixKey(f)] ?? true)) continue;
      // A transfer's direction is never changed, only its amount.
      final inflow = f.app.kind == TxKind.transfer || !f.direction
          ? f.app.inflow
          : f.mago.inflow;
      effect +=
          signed(f.mago.amountCents, inflow) -
          signed(f.app.amountCents, f.app.inflow);
    }
    return effect;
  }

  Future<void> _apply(MagoReconciliation r) async {
    final mp = _mp;
    if (mp == null) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final dao = ref.read(transactionsDaoProvider);
    final accounts = ref.read(accountsDaoProvider);
    final inserted = <int>[];
    final originals = <Transaction>[];
    var added = 0;
    var fixed = 0;
    int? previousInitial;
    final balance = _matchBalance ? _balance : null;

    try {
      // Missing: one new movement each.
      for (final m in r.missing) {
        final c = _choices[m.key];
        if (c == null || !c.selected) continue;
        final ext = m.operationId;
        if (ext != null && await dao.getByExternalId(ext) != null) continue;
        final transfer = c.kind == TxKind.transfer && c.otherAccountId != null;
        final kind = transfer
            ? TxKind.transfer
            : (c.kind == TxKind.transfer ? m.kind : c.kind);
        final from = transfer && m.inflow ? c.otherAccountId! : mp.id;
        final to = transfer ? (m.inflow ? mp.id : c.otherAccountId!) : null;
        final cp = m.counterparty?.trim();
        inserted.add(
          await dao.insertTx(
            TransactionsCompanion.insert(
              amountCents: m.amountCents,
              kind: kind,
              date: DateTime(m.date.year, m.date.month, m.date.day, 12),
              accountId: from,
              transferAccountId: Value(to),
              currency: Value(mp.currency),
              source: TxSource.mago,
              counterparty: Value(cp == null || cp.isEmpty ? null : cp),
              categoryId: Value(transfer ? null : c.categoryId),
              externalId: Value(ext),
            ),
          ),
        );
        added++;
      }

      // Mismatches the user kept checked, plus operation numbers to link.
      final patches = <int, TransactionsCompanion>{};
      for (final f in r.mismatches) {
        if (!(_fixes[_fixKey(f)] ?? true)) continue;
        final t = await dao.getById(f.app.id);
        if (t == null) continue;
        final m = f.mago;
        var patch = const TransactionsCompanion();
        if (f.amount) {
          patch =
              t.kind == TxKind.transfer &&
                  t.transferAccountId == mp.id &&
                  t.transferAmountCents != null
              ? patch.copyWith(transferAmountCents: Value(m.amountCents))
              : patch.copyWith(amountCents: Value(m.amountCents));
        }
        if (f.date) {
          patch = patch.copyWith(
            date: Value(
              DateTime(
                m.date.year,
                m.date.month,
                m.date.day,
                t.date.hour,
                t.date.minute,
              ),
            ),
          );
        }
        if (f.direction && t.kind != TxKind.transfer) {
          patch = patch.copyWith(
            kind: Value(m.kind),
            categoryId: const Value(null),
          );
        }
        patches[t.id] = patch;
        originals.add(t);
        fixed++;
      }
      final links = [
        for (final x in r.matches)
          if (x.canLink) (x.app.id, x.mago.operationId!),
        for (final f in r.mismatches)
          if ((_fixes[_fixKey(f)] ?? true) &&
              f.mago.operationId != null &&
              f.app.externalId == null)
            (f.app.id, f.mago.operationId!),
      ];
      for (final (id, ext) in links) {
        if (await dao.getByExternalId(ext) != null) continue;
        patches[id] = (patches[id] ?? const TransactionsCompanion()).copyWith(
          externalId: Value(ext),
        );
        if (!originals.any((o) => o.id == id)) {
          final t = await dao.getById(id);
          if (t != null) originals.add(t);
        }
      }
      for (final e in patches.entries) {
        await dao.patchTx(e.key, e.value);
      }
      // Last: leave the wallet where Mercado Pago says, by moving its
      // starting balance (no made-up expense).
      if (balance != null) {
        final current = await accounts.watchAll().first;
        previousInitial = current
            .firstWhere((a) => a.id == mp.id)
            .initialBalanceCents;
        await accounts.setBalance(mp.id, balance.available + balance.reserved);
      }
    } catch (e) {
      debugPrint('MAGO apply failed: ${e.runtimeType}');
      await dao.deleteMany(inserted);
      await dao.replaceMany(originals);
      if (previousInitial != null) {
        await accounts.patchAccount(
          mp.id,
          AccountsCompanion(initialBalanceCents: Value(previousInitial)),
        );
      }
      if (mounted) {
        setState(() => _saving = false);
        _toast('No se pudo aplicar. No cambié nada.');
      }
      return;
    }

    // MAGO's answer is the whole month of movements: don't leave it around.
    await Clipboard.setData(const ClipboardData(text: ''));
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/');
    }
    final parts = [
      if (added > 0) '$added ${added == 1 ? 'agregado' : 'agregados'}',
      if (fixed > 0) '$fixed ${fixed == 1 ? 'corregido' : 'corregidos'}',
      if (balance != null) 'saldo igualado',
    ];
    final undoInitial = previousInitial;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            parts.isEmpty
                ? 'Listo: guardé los números de operación'
                : 'Listo: ${parts.join(' y ')}',
          ),
          action: SnackBarAction(
            label: 'Deshacer',
            onPressed: () async {
              await dao.deleteMany(inserted);
              await dao.replaceMany(originals);
              if (undoInitial != null) {
                await accounts.patchAccount(
                  mp.id,
                  AccountsCompanion(initialBalanceCents: Value(undoInitial)),
                );
              }
            },
          ),
        ),
      );
  }

  Future<void> _editChoice(MagoMovement m) async {
    final c = _choices[m.key];
    final mp = _mp;
    if (c == null || mp == null) return;
    final result = await showModalBottomSheet<_Choice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ChoiceSheet(movement: m, choice: c, mp: mp),
    );
    if (result != null && mounted) {
      setState(() => _choices[m.key] = result..selected = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final txs = ref.watch(monthTransactionsProvider(_month)).value;
    final monthTitle = toBeginningOfSentenceCase(
      DateFormat("MMMM 'de' y", 'es_AR').format(_month),
    );
    final r = txs == null || _movements.isEmpty
        ? null
        : reconcileMago(_movements, _appMovements(txs));

    final toAdd = r == null
        ? 0
        : r.missing.where((m) => _choices[m.key]?.selected ?? false).length;
    final toFix = r == null
        ? 0
        : r.mismatches.where((f) => _fixes[_fixKey(f)] ?? true).length;
    final toLink = r == null ? 0 : r.matches.where((x) => x.canLink).length;
    final matching = _matchBalance && _balance != null;
    final actionable = toAdd + toFix > 0 || toLink > 0 || matching;
    final mpBalance = ref
        .watch(accountBalancesProvider)
        .value
        ?.where((b) => b.account.id == _mp?.id)
        .firstOrNull
        ?.balanceCents;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Revisar con MAGO'),
        actions: [
          if (_movements.isNotEmpty)
            IconButton(
              tooltip: 'Empezar de nuevo',
              icon: const Icon(Icons.restart_alt),
              onPressed: _restart,
            ),
        ],
      ),
      body: r == null
          ? _Intro(
              monthTitle: monthTitle,
              onAsk: _askMago,
              onPaste: () => _readClipboard(),
              onImages: _readImages,
              readingImages: _readingImages,
            )
          : _Results(
              monthTitle: monthTitle,
              read: _movements.length,
              outsideMonth: _outsideMonth,
              result: r,
              choices: _choices,
              fixes: _fixes,
              fixKey: _fixKey,
              onToggleMissing: (m, v) {
                final c = _choices[m.key]!;
                // Between own wallets needs the other wallet first.
                if (v &&
                    c.kind == TxKind.transfer &&
                    c.otherAccountId == null) {
                  _editChoice(m);
                } else {
                  setState(() => c.selected = v);
                }
              },
              onEditMissing: _editChoice,
              onToggleFix: (f, v) => setState(() => _fixes[_fixKey(f)] = v),
              onOpenApp: (id) => context.push('/edit/$id'),
              onPasteMore: () => _readClipboard(),
              onAskAgain: _askMago,
              onImages: _readImages,
              readingImages: _readingImages,
              balance: _balance == null || mpBalance == null
                  ? null
                  : _BalanceCard(
                      mp: _balance!.available + _balance!.reserved,
                      reserved: _balance!.reserved,
                      app: mpBalance,
                      pending: _pendingEffect(r),
                      match: _matchBalance,
                      onMatch: (v) => setState(() => _matchBalance = v),
                    ),
            ),
      bottomNavigationBar: r == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: !actionable || _saving ? null : () => _apply(r),
                  icon: const Icon(Icons.done_all),
                  label: Text(_applyLabel(toAdd, toFix, toLink)),
                ),
              ),
            ),
    );
  }

  String _applyLabel(int add, int fix, int link) {
    if (add + fix == 0) {
      if (_matchBalance && _balance != null) return 'Igualar el saldo';
      return link > 0 ? 'Guardar números de operación' : 'Está todo al día';
    }
    return [
      if (add > 0) 'Agregar $add',
      if (fix > 0) '${add > 0 ? 'corregir' : 'Corregir'} $fix',
    ].join(' y ');
  }
}

// ---------------------------------------------------------------------------
// Before MAGO answers
// ---------------------------------------------------------------------------

class _Intro extends StatelessWidget {
  const _Intro({
    required this.monthTitle,
    required this.onAsk,
    required this.onPaste,
    required this.onImages,
    required this.readingImages,
  });

  final String monthTitle;
  final VoidCallback onAsk;
  final VoidCallback onPaste;
  final VoidCallback onImages;
  final bool readingImages;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Text(
          monthTitle,
          style: theme.textTheme.labelLarge?.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '¿Se te pasó algo?',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'MAGO, el asistente de Mercado Pago, te lista los movimientos del '
          'mes. Los comparo con lo que cargaste y te muestro qué falta y qué '
          'quedó distinto.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 28),
        _Step(
          number: 1,
          title: 'Pedile la lista a MAGO',
          text:
              'Copio el pedido y abro Mercado Pago: entrá a MAGO y pegalo '
              'en el chat.',
          action: FilledButton.icon(
            onPressed: onAsk,
            icon: const Icon(Icons.content_copy),
            label: const Text('Copiar pedido y abrir MP'),
          ),
        ),
        _Step(
          number: 2,
          title: 'Traé su respuesta',
          text:
              'Sacale capturas mientras scrolleás (o una captura extendida) '
              'y elegilas acá: las leo en el teléfono. Si preferís copiarla, '
              'la leo sola al volver.',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: readingImages ? null : onImages,
                icon: readingImages
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.photo_library_outlined),
                label: Text(readingImages ? 'Leyendo…' : 'Elegir capturas'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: onPaste,
                icon: const Icon(Icons.content_paste),
                label: const Text('Pegar respuesta'),
              ),
            ],
          ),
          last: true,
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lock_outline, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'La app no se conecta a Mercado Pago ni le manda nada: lee lo '
                'que copiás o las capturas que elegís (en el teléfono, y las '
                'borra), y nada se guarda hasta que lo aplicás.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.text,
    required this.action,
    this.last = false,
  });

  final int number;
  final String title;
  final String text;
  final Widget action;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: scheme.primaryContainer,
                foregroundColor: scheme.onPrimaryContainer,
                child: Text(
                  '$number',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    color: scheme.outlineVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 16 : 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  action,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The comparison
// ---------------------------------------------------------------------------

class _Results extends ConsumerWidget {
  const _Results({
    required this.monthTitle,
    required this.read,
    required this.outsideMonth,
    required this.result,
    required this.choices,
    required this.fixes,
    required this.fixKey,
    required this.onToggleMissing,
    required this.onEditMissing,
    required this.onToggleFix,
    required this.onOpenApp,
    required this.onPasteMore,
    required this.onAskAgain,
    required this.onImages,
    required this.readingImages,
    this.balance,
  });

  final String monthTitle;
  final int read;
  final int outsideMonth;
  final MagoReconciliation result;
  final Map<String, _Choice> choices;
  final Map<String, bool> fixes;
  final String Function(MagoMismatch) fixKey;
  final void Function(MagoMovement, bool) onToggleMissing;
  final void Function(MagoMovement) onEditMissing;
  final void Function(MagoMismatch, bool) onToggleFix;
  final void Function(int id) onOpenApp;
  final VoidCallback onPasteMore;
  final VoidCallback onAskAgain;
  final VoidCallback onImages;
  final bool readingImages;

  /// MP's balance against the app's, when MAGO gave it.
  final Widget? balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final r = result;
    final categories = {
      for (final c in ref.watch(categoriesProvider(null)).value ?? <Category>[])
        c.id: c,
    };
    final accounts = {
      for (final a in ref.watch(accountsProvider).value ?? <Account>[]) a.id: a,
    };
    final allGood = r.missing.isEmpty && r.mismatches.isEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'MAGO listó $read movimientos de '
            '${monthTitle.toLowerCase()}.'
            '${outsideMonth > 0 ? ' Dejé afuera $outsideMonth de otro mes.' : ''}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 16),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Tally(
                value: r.missing.length,
                label: r.missing.length == 1 ? 'falta' : 'faltan',
                color: scheme.primary,
              ),
              VerticalDivider(width: 24, color: scheme.outlineVariant),
              _Tally(
                value: r.mismatches.length,
                label: r.mismatches.length == 1 ? 'distinto' : 'distintos',
                color: scheme.tertiary,
              ),
              VerticalDivider(width: 24, color: scheme.outlineVariant),
              _Tally(
                value: r.matches.length,
                label: r.matches.length == 1 ? 'coincide' : 'coinciden',
                color: scheme.onSurface,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: readingImages ? null : onImages,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: Text(readingImages ? 'Leyendo…' : 'Sumar capturas'),
              ),
              TextButton.icon(
                onPressed: onPasteMore,
                icon: const Icon(Icons.content_paste, size: 18),
                label: const Text('Pegar otra parte'),
              ),
              TextButton.icon(
                onPressed: onAskAgain,
                icon: const Icon(Icons.content_copy, size: 18),
                label: const Text('Copiar pedido'),
              ),
            ],
          ),
        ),
        if (balance != null) ...[const SizedBox(height: 8), balance!],
        if (allGood) ...[
          const SizedBox(height: 8),
          Card(
            color: scheme.secondaryContainer,
            child: ListTile(
              leading: Icon(
                Icons.verified_outlined,
                color: scheme.onSecondaryContainer,
              ),
              title: const Text('No te falta nada'),
              subtitle: const Text(
                'Todo lo que listó MAGO ya está cargado igual.',
              ),
            ),
          ),
        ],
        if (r.missing.isNotEmpty) ...[
          const _Header(
            'Faltan en la app',
            caption: 'Tocá uno para cambiar la categoría o el tipo.',
          ),
          _Group(
            children: [
              for (final m in r.missing)
                _MissingTile(
                  movement: m,
                  choice: choices[m.key],
                  category: categories[choices[m.key]?.categoryId],
                  otherAccount: accounts[choices[m.key]?.otherAccountId],
                  onToggle: (v) => onToggleMissing(m, v),
                  onTap: () => onEditMissing(m),
                ),
            ],
          ),
        ],
        if (r.mismatches.isNotEmpty) ...[
          const _Header(
            'Quedaron distintos',
            caption: 'Los corrijo con el dato de Mercado Pago.',
          ),
          _Group(
            children: [
              for (final f in r.mismatches)
                _MismatchTile(
                  mismatch: f,
                  checked: fixes[fixKey(f)] ?? true,
                  onToggle: (v) => onToggleFix(f, v),
                ),
            ],
          ),
        ],
        if (r.onlyInApp.isNotEmpty) ...[
          const _Header(
            'Solo en la app',
            caption:
                'MAGO no los listó. Puede que sean de otra billetera, o que '
                'MAGO los haya salteado: revisalos si no te suenan.',
          ),
          _Group(
            children: [
              for (final a in r.onlyInApp)
                ListTile(
                  dense: true,
                  title: Text(
                    a.counterparty ?? 'Sin detalle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_day(a.date)),
                  trailing: _Amount(cents: a.amountCents, inflow: a.inflow),
                  onTap: () => onOpenApp(a.id),
                ),
            ],
          ),
        ],
        if (r.matches.isNotEmpty) ...[
          const SizedBox(height: 12),
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(
                '${r.matches.length} ya estaban bien',
                style: theme.textTheme.titleSmall,
              ),
              children: [
                for (final x in r.matches)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.check,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    title: Text(
                      x.mago.counterparty ?? x.app.counterparty ?? '—',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(_day(x.mago.date)),
                    trailing: _Amount(
                      cents: x.mago.amountCents,
                      inflow: x.mago.inflow,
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

String _day(DateTime d) => DateFormat("EEE d 'de' MMM", 'es_AR').format(d);

class _Tally extends StatelessWidget {
  const _Tally({required this.value, required this.label, required this.color});

  final int value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$value',
              style: theme.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w800,
                height: 1,
                color: value == 0 ? theme.colorScheme.outline : color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, {required this.caption});

  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            caption,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, c) in children.indexed) ...[
          if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
          c,
        ],
      ],
    ),
  );
}

class _Amount extends StatelessWidget {
  const _Amount({required this.cents, required this.inflow});

  final int cents;
  final bool inflow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      '${inflow ? '+' : '−'}${formatCents(cents)}',
      style: theme.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w700,
        color: inflow ? incomeColor : theme.colorScheme.onSurface,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _MissingTile extends StatelessWidget {
  const _MissingTile({
    required this.movement,
    required this.choice,
    required this.category,
    required this.otherAccount,
    required this.onToggle,
    required this.onTap,
  });

  final MagoMovement movement;
  final _Choice? choice;
  final Category? category;
  final Account? otherAccount;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final m = movement;
    final c = choice;
    final selected = c?.selected ?? false;
    final betweenOwn = c?.kind == TxKind.transfer;
    final what = betweenOwn
        ? otherAccount == null
              ? 'A tu nombre: ¿entre tus billeteras? Tocá para elegir'
              : '${m.inflow ? 'Desde' : 'A'} ${otherAccount!.name}'
        : category?.name ?? 'Sin categoría';
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 16, 6),
        child: Row(
          children: [
            Checkbox(value: selected, onChanged: (v) => onToggle(v ?? false)),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: category == null
                    ? scheme.surfaceContainerHighest
                    : Color(category!.color).withValues(alpha: 0.18),
                shape: BoxShape.circle,
              ),
              child: Icon(
                betweenOwn
                    ? Icons.swap_horiz
                    : category == null
                    ? Icons.help_outline
                    : categoryIcon(category!.icon),
                size: 18,
                color: category == null
                    ? scheme.onSurfaceVariant
                    : Color(category!.color),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.counterparty ?? m.type ?? 'Movimiento',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: selected ? null : scheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    what,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: betweenOwn && otherAccount == null
                          ? scheme.tertiary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _Amount(cents: m.amountCents, inflow: m.inflow),
                Text(
                  _day(m.date),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MismatchTile extends StatelessWidget {
  const _MismatchTile({
    required this.mismatch,
    required this.checked,
    required this.onToggle,
  });

  final MagoMismatch mismatch;
  final bool checked;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final f = mismatch;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final changes = [
      if (f.amount)
        (formatCents(f.app.amountCents), formatCents(f.mago.amountCents)),
      if (f.date) (_day(f.app.date), _day(f.mago.date)),
      if (f.direction && f.app.kind != TxKind.transfer)
        f.mago.inflow ? ('Gasto', 'Ingreso') : ('Ingreso', 'Gasto'),
    ];
    return InkWell(
      onTap: () => onToggle(!checked),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
        child: Row(
          children: [
            Checkbox(value: checked, onChanged: (v) => onToggle(v ?? false)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f.mago.counterparty ?? f.app.counterparty ?? 'Movimiento',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 2),
                  for (final (before, after) in changes)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        children: [
                          Text(
                            before,
                            style: small?.copyWith(
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward,
                            size: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                          Text(
                            after,
                            style: small?.copyWith(
                              color: scheme.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (changes.isEmpty)
                    Text('Sin cambios aplicables', style: small),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kind, category and (between own wallets) the other wallet of a movement
/// to add.
class _ChoiceSheet extends ConsumerStatefulWidget {
  const _ChoiceSheet({
    required this.movement,
    required this.choice,
    required this.mp,
  });

  final MagoMovement movement;
  final _Choice choice;
  final Account mp;

  @override
  ConsumerState<_ChoiceSheet> createState() => _ChoiceSheetState();
}

class _ChoiceSheetState extends ConsumerState<_ChoiceSheet> {
  late TxKind _kind = widget.choice.kind;
  late int? _categoryId = widget.choice.categoryId;
  late int? _otherId = widget.choice.otherAccountId;

  /// The kind the movement keeps when it is not between own wallets.
  TxKind get _plainKind => widget.movement.kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = widget.movement;
    final transfer = _kind == TxKind.transfer;
    final categories =
        ref.watch(categoriesProvider(_plainKind)).value ?? const <Category>[];
    final wallets = [
      for (final a in ref.watch(accountsProvider).value ?? const <Account>[])
        if (a.id != widget.mp.id && a.currency == widget.mp.currency) a,
    ];

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              m.counterparty ?? 'Movimiento',
              style: theme.textTheme.titleLarge,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${_day(m.date)} · ${m.inflow ? '+' : '−'}'
              '${formatCents(m.amountCents)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(m.inflow ? 'Ingreso' : 'Gasto'),
                ),
                const ButtonSegment(
                  value: true,
                  label: Text('Entre mis billeteras'),
                ),
              ],
              selected: {transfer},
              onSelectionChanged: (s) => setState(
                () => _kind = s.first ? TxKind.transfer : _plainKind,
              ),
            ),
            const SizedBox(height: 20),
            if (transfer) ...[
              Text(
                m.inflow ? '¿De qué billetera vino?' : '¿A qué billetera fue?',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              if (wallets.isEmpty)
                const Text('No tenés otra billetera en pesos.')
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final a in wallets)
                      ChoiceChip(
                        label: Text(a.name),
                        selected: _otherId == a.id,
                        onSelected: (_) => setState(() => _otherId = a.id),
                      ),
                  ],
                ),
            ] else ...[
              Text('Categoría', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Sin categoría'),
                    selected: _categoryId == null,
                    onSelected: (_) => setState(() => _categoryId = null),
                  ),
                  for (final c in categories)
                    ChoiceChip(
                      avatar: Icon(categoryIcon(c.icon), color: Color(c.color)),
                      label: Text(c.name),
                      selected: _categoryId == c.id,
                      onSelected: (_) => setState(() => _categoryId = c.id),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: transfer && _otherId == null
                  ? null
                  : () => Navigator.pop(
                      context,
                      _Choice(
                        selected: true,
                        kind: _kind,
                        categoryId: transfer ? null : _categoryId,
                        otherAccountId: transfer ? _otherId : null,
                      ),
                    ),
              child: const Text('Listo'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Entry point under a month's summary: quiet, it is not daily use.
class MagoReviewTile extends StatelessWidget {
  const MagoReviewTile({super.key, required this.month});

  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(magoRoute(month)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(
              children: [
                Icon(Icons.fact_check_outlined, color: scheme.primary),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '¿Se te pasó algo?',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Compará el mes con MAGO de Mercado Pago',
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

/// Mercado Pago's balance (as MAGO gave it) against the app's, and what it
/// would be after "Aplicar".
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.mp,
    required this.reserved,
    required this.app,
    required this.pending,
    required this.match,
    required this.onMatch,
  });

  /// Available + reserved: everything in the MP account.
  final int mp;
  final int reserved;
  final int app;

  /// What the selected changes move the app's balance.
  final int pending;
  final bool match;
  final ValueChanged<bool> onMatch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final after = app + pending;
    final gap = after - mp;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final value = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget row(String label, int cents, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: muted)),
          Text(formatCents(cents), style: style ?? value),
        ],
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Saldo de Mercado Pago',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            row(
              reserved > 0
                  ? 'En Mercado Pago (con reservas)'
                  : 'En Mercado Pago',
              mp,
            ),
            row(
              pending == 0 ? 'En la app' : 'En la app, con estos cambios',
              after,
            ),
            const Divider(height: 16),
            row(
              gap == 0
                  ? 'Coinciden'
                  : gap > 0
                  ? 'La app tiene de más'
                  : 'A la app le falta',
              gap.abs(),
              style: value?.copyWith(
                color: gap == 0 ? incomeColor : scheme.error,
              ),
            ),
            if (gap != 0) ...[
              const SizedBox(height: 6),
              Text(
                'Puede faltar algo de otro mes: revisá también los meses '
                'anteriores con MAGO.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: match,
                onChanged: onMatch,
                title: const Text('Al aplicar, igualar el saldo'),
                subtitle: const Text(
                  'Ajusta el saldo inicial de la billetera: no crea ningún '
                  'gasto. Usalo cuando ya no encuentres qué falta.',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
