import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/app_router.dart';
import '../../core/utils/category_icons.dart';
import '../../core/utils/dates.dart';
import '../../core/utils/money.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../domain/categorizer.dart';
import '../../ingest/parsers/ar_parsing.dart';
import '../accounts/accounts_screen.dart';
import '../../ingest/parsers/parsed_transaction.dart';
import '../../ingest/share/pending_receipt.dart';
import 'amount_input.dart';
import 'widgets/amount_display.dart';
import 'widgets/numeric_keypad.dart';

/// Create ([txId] == null) or edit a transaction.
///
/// With [prefill] (see [AddEditScreen.fromReceipt]) it becomes the
/// confirmation screen of a shared receipt: everything prefilled, one tap on
/// Guardar.
class AddEditScreen extends ConsumerStatefulWidget {
  const AddEditScreen({super.key, this.txId}) : prefill = null;

  /// Confirmation of a shared receipt, prefilled from [parsed].
  const AddEditScreen.fromReceipt(ParsedTransaction parsed, {super.key})
    : txId = null,
      prefill = parsed;

  final int? txId;
  final ParsedTransaction? prefill;

  @override
  ConsumerState<AddEditScreen> createState() => _AddEditScreenState();
}

class _AddEditScreenState extends ConsumerState<AddEditScreen> {
  Transaction? _original;
  var _ready = false;
  var _kind = TxKind.expense;
  var _amount = const AmountInput.empty();
  int? _categoryId;
  int? _accountId;

  /// Destination wallet when [_kind] is [TxKind.transfer].
  int? _toAccountId;

  /// What arrives in the destination of a transfer between currencies
  /// (e.g. buying dollars). Suggested from the dollar rate until edited.
  final _received = TextEditingController();
  var _receivedEdited = false;
  var _date = DateTime.now();
  String _note = '';
  int? _suggestedCategoryId;
  final _selectedChipKey = GlobalKey();
  var _scrolledToCategory = false;
  var _saving = false;

  bool get _isReceipt => widget.prefill != null;

  bool get _needsReview {
    final p = widget.prefill;
    return p != null &&
        (p.amountCents == null || p.date == null || p.confidence < 0.8);
  }

  bool get _isEdit => widget.txId != null;

  @override
  void dispose() {
    _received.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // A leftover "guardado" snackbar would cover the Guardar button.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    });
    _load();
  }

  Future<void> _load() async {
    final id = widget.txId;
    if (id != null) {
      final tx = await ref.read(transactionsDaoProvider).getById(id);
      if (!mounted) return;
      if (tx == null) {
        _leave();
        return;
      }
      setState(() {
        _original = tx;
        _kind = tx.kind;
        _amount = AmountInput.fromCents(tx.amountCents);
        _categoryId = tx.categoryId;
        _accountId = tx.accountId;
        _toAccountId = tx.transferAccountId;
        if (tx.transferAmountCents case final r?) {
          _received.text = _plainAmount(r);
          _receivedEdited = true;
        }
        _date = tx.date;
        _note = tx.description ?? '';
        _ready = true;
      });
    } else if (widget.prefill case final p?) {
      final accDao = ref.read(accountsDaoProvider);
      final acc =
          await accDao.mercadoPagoAccount() ?? await accDao.defaultAccount();
      final kind = p.kind ?? TxKind.expense;
      final categoryId = await _suggestCategory(p, kind);
      final others = await accDao.watchAll().first;
      if (!mounted) return;
      final cents = p.amountCents;
      final cp = p.counterparty?.trim() ?? '';
      setState(() {
        _kind = kind;
        _amount = cents != null && cents > 0
            ? AmountInput.fromCents(cents)
            : const AmountInput.empty();
        _date = p.date ?? DateTime.now();
        _note = cp.isNotEmpty ? cp : (p.description?.trim() ?? '');
        _accountId = acc.id;
        if (kind == TxKind.transfer) {
          _toAccountId = _defaultDestination(others, acc.id);
        }
        _categoryId = categoryId;
        _suggestedCategoryId = categoryId;
        _ready = true;
      });
    } else {
      final acc = await ref.read(accountsDaoProvider).defaultAccount();
      if (!mounted) return;
      setState(() {
        _accountId = acc.id;
        _ready = true;
      });
    }
  }

  /// Where a transfer goes by default: a bank account, else any other wallet.
  static int? _defaultDestination(List<Account> accounts, int? from) {
    final others = [
      for (final a in accounts)
        if (a.id != from) a,
    ];
    if (others.isEmpty) return null;
    return others
        .firstWhere(
          (a) => a.type == AccountType.bank,
          orElse: () => others.first,
        )
        .id;
  }

  /// Merchant rule first, then what the receipt type suggests (a transfer to
  /// a person), then keyword heuristics, else null (Sin categoría).
  Future<int?> _suggestCategory(ParsedTransaction p, TxKind kind) async {
    if (kind == TxKind.transfer) return null;
    final cp = p.counterparty?.trim() ?? '';
    if (cp.isNotEmpty) {
      final id = await ref.read(merchantRulesDaoProvider).categoryFor(cp);
      // A rule may point to an archived category, which has no chip.
      final category = id == null
          ? null
          : await ref.read(categoriesDaoProvider).getById(id);
      if (category != null && !category.archived) return category.id;
    }
    final cats = await ref
        .read(categoriesDaoProvider)
        .watchAll(kind: kind)
        .first;
    int? byName(String? name) {
      for (final c in cats) {
        if (c.name == name) return c.id;
      }
      return null;
    }

    final hinted = byName(p.categoryHint);
    if (hinted != null) return hinted;
    if (kind != TxKind.expense) return null;
    // Never the raw text: it would give false positives.
    return byName(suggestCategoryName('$cp ${p.description ?? ''}'));
  }

  bool get _isTransfer => _kind == TxKind.transfer;

  List<Account> get _accounts =>
      ref.read(accountsProvider).value ?? const <Account>[];

  Account? _accountById(int? id) {
    for (final a in _accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  String get _currency => _accountById(_accountId)?.currency ?? kArs;

  /// A transfer between wallets of different currencies.
  bool get _crossCurrency {
    if (!_isTransfer) return false;
    final to = _accountById(_toAccountId);
    return to != null && to.currency != _currency;
  }

  int? get _receivedCents => parseArsAmountToCents(_received.text);

  static String _plainAmount(int cents) {
    final s = formatCents(cents).replaceAll(RegExp(r'[$\s]'), '');
    return s.endsWith(',00') ? s.substring(0, s.length - 3) : s;
  }

  /// Fills "entra" from the amount and the dollar rate, unless typed by hand.
  void _suggestReceived() {
    if (!_crossCurrency || _receivedEdited) return;
    final rate = ref.read(usdRateProvider).value;
    final to = _accountById(_toAccountId)!;
    final ars = toArsCents(_amount.cents, _currency, rate);
    final value = ars == null ? null : fromArsCents(ars, to.currency, rate);
    _received.text = value == null || value == 0 ? '' : _plainAmount(value);
  }

  bool get _canSave =>
      _ready &&
      !_saving &&
      _amount.cents > 0 &&
      (!_isTransfer || (_toAccountId != null && _toAccountId != _accountId)) &&
      (!_crossCurrency || (_receivedCents ?? 0) > 0);

  int? get _storedReceived => _crossCurrency ? _receivedCents : null;

  /// Category to store: transfers never have one.
  int? get _storedCategoryId => _isTransfer ? null : _categoryId;

  int? get _storedToAccountId => _isTransfer ? _toAccountId : null;

  void _closeReceipt() {
    ref.read(pendingReceiptProvider.notifier).clear();
    context.go(Routes.home);
  }

  void _leave() {
    if (_isReceipt) {
      _closeReceipt();
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.home);
    }
  }

  void _update(AmountInput Function(AmountInput) f) => setState(() {
    _amount = f(_amount);
    _suggestReceived();
  });

  DateTime _effectiveDate() {
    final now = DateTime.now();
    final orig = _original?.date ?? widget.prefill?.date;
    if (orig != null && dayOf(orig) == dayOf(_date)) return orig;
    if (dayOf(_date) == dayOf(now)) return now;
    return DateTime(_date.year, _date.month, _date.day, 12);
  }

  Future<void> _save() async {
    final accountId = _accountId;
    if (!_canSave || accountId == null) return;
    setState(() => _saving = true);
    try {
      await _persist(accountId);
    } catch (e) {
      debugPrint('Save failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('No se pudo guardar')));
    }
  }

  Future<void> _persist(int accountId) async {
    final dao = ref.read(transactionsDaoProvider);
    final rules = ref.read(merchantRulesDaoProvider);
    final messenger = ScaffoldMessenger.of(context);
    final note = _note.trim();
    final date = _effectiveDate();
    final savedLabel = switch (_kind) {
      TxKind.expense => 'Gasto guardado',
      TxKind.income => 'Ingreso guardado',
      TxKind.transfer => 'Transferencia guardada',
    };

    final original = _original;
    final prefill = widget.prefill;
    VoidCallback undo;
    if (prefill != null) {
      final cp = prefill.counterparty?.trim() ?? '';
      final externalId = prefill.externalId?.trim();
      final ext = externalId == null || externalId.isEmpty ? null : externalId;
      final existing = ext == null ? null : await dao.getByExternalId(ext);
      final entry = TransactionsCompanion.insert(
        amountCents: _amount.cents,
        kind: _kind,
        date: date,
        accountId: accountId,
        source: TxSource.share,
        status: const Value(TxStatus.confirmed),
        description: Value(note.isEmpty ? null : note),
        counterparty: Value(cp.isEmpty ? null : cp),
        categoryId: Value(_storedCategoryId),
        transferAccountId: Value(_storedToAccountId),
        transferAmountCents: Value(_storedReceived),
        currency: Value(_currency),
        externalId: Value(ext),
      );
      final id = ext == null
          ? await dao.insertTx(entry)
          : await dao.upsertByExternalId(entry);
      if (_storedCategoryId != null &&
          _storedCategoryId != _suggestedCategoryId &&
          cp.isNotEmpty) {
        await rules.learn(cp, _storedCategoryId!);
      }
      await _learnOwner(prefill);
      undo = existing == null
          ? () => dao.deleteTx(id)
          : () => dao.updateTx(existing);
    } else if (original == null) {
      final id = await dao.insertTx(
        TransactionsCompanion.insert(
          amountCents: _amount.cents,
          kind: _kind,
          date: date,
          accountId: accountId,
          source: TxSource.manual,
          description: Value(note.isEmpty ? null : note),
          categoryId: Value(_storedCategoryId),
          transferAccountId: Value(_storedToAccountId),
          transferAmountCents: Value(_storedReceived),
          currency: Value(_currency),
        ),
      );
      undo = () => dao.deleteTx(id);
    } else {
      await dao.patchTx(
        original.id,
        TransactionsCompanion(
          amountCents: Value(_amount.cents),
          kind: Value(_kind),
          date: Value(date),
          accountId: Value(accountId),
          description: Value(note.isEmpty ? null : note),
          categoryId: Value(_storedCategoryId),
          transferAccountId: Value(_storedToAccountId),
          transferAmountCents: Value(_storedReceived),
          currency: Value(_currency),
        ),
      );
      final cp = original.counterparty?.trim() ?? '';
      if (_storedCategoryId != null &&
          _storedCategoryId != original.categoryId &&
          cp.isNotEmpty) {
        await rules.learn(cp, _storedCategoryId!);
      }
      undo = () => dao.updateTx(original);
    }

    if (!mounted) return;
    _leave();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(savedLabel),
          action: SnackBarAction(label: 'Deshacer', onPressed: undo),
        ),
      );
  }

  /// On a transfer receipt the owner is the sender of a saved expense and the
  /// receiver of a saved income: remember it so the next receipt is read in
  /// the right direction without asking.
  Future<void> _learnOwner(ParsedTransaction p) async {
    if (!p.isTransferReceipt) return;
    final settings = ref.read(settingsDaoProvider);
    if (_kind != TxKind.income) await settings.addOwnerName(p.payer!);
    if (_kind != TxKind.expense) await settings.addOwnerName(p.payee!);
  }

  Future<void> _delete() async {
    final original = _original;
    if (original == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Borrar este gasto?'),
        content: const Text('Se elimina de tus movimientos.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final dao = ref.read(transactionsDaoProvider);
    final messenger = ScaffoldMessenger.of(context);
    await dao.deleteTx(original.id);
    if (!mounted) return;
    _leave();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Movimiento borrado'),
          action: SnackBarAction(
            label: 'Deshacer',
            onPressed: () => dao.restoreTx(original),
          ),
        ),
      );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(now) ? now : _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      locale: const Locale('es', 'AR'),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _editNote() async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _NoteSheet(initial: _note),
    );
    if (result != null) setState(() => _note = result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final categories =
        ref.watch(categoriesProvider(_kind)).value ?? const <Category>[];
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final amountColor = switch (_kind) {
      TxKind.income => const Color(0xFF2E9E5B),
      TxKind.transfer => scheme.primary,
      TxKind.expense => scheme.onSurface,
    };
    final kindName = switch (_kind) {
      TxKind.expense => 'gasto',
      TxKind.income => 'ingreso',
      TxKind.transfer => 'transferencia',
    };

    if (_ready && !_scrolledToCategory && _isReceipt && _categoryId != null) {
      _scrolledToCategory = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _selectedChipKey.currentContext;
        if (mounted && ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.5,
            duration: const Duration(milliseconds: 200),
          );
        }
      });
    }

    final scaffold = Scaffold(
      appBar: AppBar(
        title: Text(
          _isReceipt
              ? 'Confirmar $kindName'
              : (_isEdit ? 'Editar movimiento' : 'Nuevo movimiento'),
        ),
        leading: _isReceipt
            ? IconButton(
                tooltip: 'Cerrar',
                icon: const Icon(Icons.close),
                onPressed: _closeReceipt,
              )
            : null,
        actions: [
          if (_isEdit)
            IconButton(
              tooltip: 'Borrar',
              icon: const Icon(Icons.delete_outline),
              onPressed: _ready ? _delete : null,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    if (_ready && _needsReview)
                      _ReviewBanner(missingAmount: _amount.cents <= 0),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: SegmentedButton<TxKind>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: TxKind.expense,
                            label: Text('Gasto'),
                          ),
                          ButtonSegment(
                            value: TxKind.income,
                            label: Text('Ingreso'),
                          ),
                          ButtonSegment(
                            value: TxKind.transfer,
                            label: Text('Transferencia'),
                          ),
                        ],
                        selected: {_kind},
                        onSelectionChanged: (s) => setState(() {
                          _kind = s.first;
                          _categoryId = null;
                          if (_isTransfer &&
                              (_toAccountId == null ||
                                  _toAccountId == _accountId)) {
                            _toAccountId = _defaultDestination(
                              accounts,
                              _accountId,
                            );
                          }
                          _suggestReceived();
                        }),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: AmountDisplay(
                        text: _amount.display,
                        color: amountColor,
                        currency: _currency,
                      ),
                    ),
                    if (!_isTransfer)
                      SizedBox(
                        height: 48,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              _CategoryChip(
                                label: 'Sin categoría',
                                icon: Icons.label_outline,
                                color: scheme.onSurfaceVariant,
                                selected: _categoryId == null,
                                onTap: () => setState(() => _categoryId = null),
                              ),
                              for (final c in categories)
                                _CategoryChip(
                                  key: _categoryId == c.id
                                      ? _selectedChipKey
                                      : null,
                                  label: c.name,
                                  icon: categoryIcon(c.icon),
                                  color: Color(c.color),
                                  selected: _categoryId == c.id,
                                  onTap: () =>
                                      setState(() => _categoryId = c.id),
                                ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    _WalletChoices(
                      label: switch (_kind) {
                        TxKind.expense => 'Sale de',
                        TxKind.income => 'Entra a',
                        TxKind.transfer => 'Desde',
                      },
                      accounts: accounts,
                      selectedId: _accountId,
                      onSelected: (id) => setState(() {
                        _accountId = id;
                        if (_toAccountId == id) {
                          _toAccountId = _defaultDestination(accounts, id);
                        }
                        _receivedEdited = false;
                        _suggestReceived();
                      }),
                    ),
                    if (_isTransfer)
                      _WalletChoices(
                        label: 'Hacia',
                        accounts: [
                          for (final a in accounts)
                            if (a.id != _accountId) a,
                        ],
                        selectedId: _toAccountId,
                        onSelected: (id) => setState(() {
                          _toAccountId = id;
                          _receivedEdited = false;
                          _suggestReceived();
                        }),
                      ),
                    if (_crossCurrency)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: TextField(
                          controller: _received,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) =>
                              setState(() => _receivedEdited = true),
                          decoration: InputDecoration(
                            labelText:
                                'Entra en ${_accountById(_toAccountId)?.name}',
                            prefixText:
                                '${currencySymbol(_accountById(_toAccountId)!.currency)} ',
                            helperText:
                                'Calculado con la cotización; corregilo si '
                                'cambiaste a otro precio',
                            isDense: true,
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          ActionChip(
                            avatar: const Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                            label: Text(shortDate(_date)),
                            onPressed: _pickDate,
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.notes, size: 18),
                            label: Text(
                              _note.trim().isEmpty ? 'Nota' : _note.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onPressed: _editNote,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: NumericKeypad(
                onDigit: (d) => _update((a) => a.pressDigit(d)),
                onDecimal: () => _update((a) => a.pressDecimal()),
                onBackspace: () => _update((a) => a.backspace()),
                onClear: () => _update((a) => a.clear()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: _canSave ? _save : null,
                  child: _saving
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        )
                      : const Text('Guardar', style: TextStyle(fontSize: 18)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (!_isReceipt) return scaffold;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeReceipt();
      },
      child: scaffold,
    );
  }
}

/// "Sale de: [Mercado Pago] [Efectivo] ...": always one wallet selected,
/// visible at a glance and changed with one tap.
class _WalletChoices extends StatelessWidget {
  const _WalletChoices({
    required this.label,
    required this.accounts,
    required this.selectedId,
    required this.onSelected,
  });

  final String label;
  final List<Account> accounts;
  final int? selectedId;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(left: 4, right: 8),
              child: Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          for (final a in accounts)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: ChoiceChip(
                showCheckmark: false,
                selected: a.id == selectedId,
                selectedColor: Color(a.color).withValues(alpha: 0.28),
                avatar: Icon(
                  accountTypeIcon(a.type),
                  size: 18,
                  color: Color(a.color),
                ),
                label: Text(a.currency == kUsd ? '${a.name} · US\$' : a.name),
                onSelected: (_) => onSelected(a.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReviewBanner extends StatelessWidget {
  const _ReviewBanner({required this.missingAmount});

  final bool missingAmount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: scheme.onTertiaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              missingAmount
                  ? 'Revisá los datos: no pude leer el monto'
                  : 'Revisá los datos',
              style: TextStyle(color: scheme.onTertiaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? (ThemeData.estimateBrightnessForColor(color) == Brightness.dark
              ? Colors.white
              : Colors.black87)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ChoiceChip(
        showCheckmark: false,
        selected: selected,
        selectedColor: color,
        avatar: Icon(icon, size: 18, color: fg ?? color),
        label: Text(label, style: TextStyle(color: fg)),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

class _NoteSheet extends StatefulWidget {
  const _NoteSheet({required this.initial});

  final String initial;

  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Nota',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (v) => Navigator.pop(context, v),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.pop(context, _controller.text),
            child: const Text('Listo'),
          ),
        ],
      ),
    );
  }
}
