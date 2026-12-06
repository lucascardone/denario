import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/utils/category_icons.dart';
import '../../core/utils/money.dart';
import '../../data/daos/settings_dao.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../ingest/parsers/ar_parsing.dart';

IconData accountTypeIcon(AccountType type) => switch (type) {
  AccountType.mercadoPago => Icons.account_balance_wallet,
  AccountType.cash => Icons.payments_outlined,
  AccountType.bank => Icons.account_balance_outlined,
  AccountType.card => Icons.credit_card,
  AccountType.investment => Icons.trending_up,
};

String accountTypeLabel(AccountType type) => switch (type) {
  AccountType.mercadoPago => 'Mercado Pago',
  AccountType.cash => 'Efectivo',
  AccountType.bank => 'Banco',
  AccountType.card => 'Tarjeta',
  AccountType.investment => 'Inversiones',
};

/// Red for negative balances (debt on a card, overdraft).
Color balanceColor(BuildContext context, int cents) {
  final scheme = Theme.of(context).colorScheme;
  return cents < 0 ? scheme.error : scheme.onSurface;
}

/// Total of [wallets] in pesos. Dollars are converted with [usdRate]; if
/// there is no rate yet they are returned apart, unconverted.
({int ars, int usdUnconverted}) walletsTotal(
  List<AccountBalance> wallets,
  int? usdRate,
) {
  var ars = 0, usd = 0;
  for (final w in wallets) {
    final converted = toArsCents(w.balanceCents, w.account.currency, usdRate);
    if (converted == null) {
      usd += w.balanceCents;
    } else {
      ars += converted;
    }
  }
  return (ars: ars, usdUnconverted: usd);
}

/// "$ 1.000,00" or "$ 1.000,00 + US$ 50,00" when there is no dollar rate.
String formatWalletsTotal(({int ars, int usdUnconverted}) t) =>
    t.usdUnconverted == 0
    ? formatCents(t.ars)
    : '${formatCents(t.ars)} + ${formatMoney(t.usdUnconverted, kUsd)}';

/// All wallets with their balance and the overall total.
class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final all = ref.watch(allAccountBalancesProvider).value;
    final active = [
      for (final b in all ?? const <AccountBalance>[])
        if (!b.account.archived) b,
    ];
    final archived = [
      for (final b in all ?? const <AccountBalance>[])
        if (b.account.archived) b,
    ];
    final totals = walletsTotal(active, ref.watch(usdRateProvider).value);
    final total = totals.ars;

    return Scaffold(
      appBar: AppBar(title: const Text('Billeteras')),
      body: all == null
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                Card(
                  color: theme.colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tenés en total',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          formatWalletsTotal(totals),
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: total < 0
                                ? theme.colorScheme.error
                                : theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                for (final b in active)
                  AccountCard(
                    balance: b,
                    onTap: () => context.push('/accounts/${b.account.id}'),
                  ),
                if (archived.isNotEmpty)
                  ExpansionTile(
                    title: Text('Archivadas (${archived.length})'),
                    children: [
                      for (final b in archived)
                        ListTile(
                          leading: Icon(accountTypeIcon(b.account.type)),
                          title: Text(b.account.name),
                          subtitle: Text(
                            formatMoney(b.balanceCents, b.account.currency),
                          ),
                          trailing: TextButton(
                            onPressed: () => ref
                                .read(accountsDaoProvider)
                                .unarchiveAccount(b.account.id),
                            child: const Text('Restaurar'),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editAccount(context, null),
        icon: const Icon(Icons.add),
        label: const Text('Nueva billetera'),
      ),
    );
  }
}

/// A wallet tile: colored icon, name, type and balance.
class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.balance, this.onTap});

  final AccountBalance balance;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = balance.account;
    final color = Color(a.color);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.2),
          child: Icon(accountTypeIcon(a.type), color: color),
        ),
        title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          a.currency == kUsd
              ? '${accountTypeLabel(a.type)} · Dólares'
              : accountTypeLabel(a.type),
        ),
        trailing: Text(
          formatMoney(balance.balanceCents, a.currency),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: balanceColor(context, balance.balanceCents),
          ),
        ),
      ),
    );
  }
}

Future<void> editAccount(BuildContext context, AccountBalance? balance) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AccountSheet(balance: balance),
  );
}

/// "$ 12.345,67", "-1500", "1.500,5" -> cents (with sign). Null if empty or
/// not a number.
int? parseSignedAmount(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final cents = parseArsAmountToCents(t);
  if (cents == null) return null;
  return t.replaceAll(RegExp(r'[$US\s]'), '').startsWith('-') ? -cents : cents;
}

String _editableAmount(int cents) {
  final s = formatCents(cents).replaceAll(RegExp(r'[$\s]'), '');
  return s.endsWith(',00') ? s.substring(0, s.length - 3) : s;
}

class _AccountSheet extends ConsumerStatefulWidget {
  const _AccountSheet({this.balance});

  final AccountBalance? balance;

  @override
  ConsumerState<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<_AccountSheet> {
  Account? get _account => widget.balance?.account;
  late final _name = TextEditingController(text: _account?.name ?? '');
  late final _balance = TextEditingController(
    text: widget.balance == null
        ? ''
        : _editableAmount(widget.balance!.balanceCents),
  );
  late AccountType _type = _account?.type ?? AccountType.bank;
  late int _color = _account?.color ?? kCategoryColors[2];
  late String _currency = _account?.currency ?? kArs;
  late final _rate = TextEditingController();
  var _rateLoaded = false;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    ref.read(settingsDaoProvider).getValue(SettingsDao.usdRateKey).then((v) {
      final cents = v == null ? null : int.tryParse(v);
      if (!mounted) return;
      setState(() {
        if (cents != null && _rate.text.isEmpty) {
          _rate.text = _editableAmount(cents);
        }
        _rateLoaded = true;
      });
    });
  }

  int? get _rateCents => parseSignedAmount(_rate.text);

  bool get _rateValid =>
      _currency != kUsd || ((_rateCents ?? 0) > 0) || !_rateLoaded;

  @override
  void dispose() {
    _name.dispose();
    _balance.dispose();
    _rate.dispose();
    super.dispose();
  }

  bool get _balanceValid =>
      _balance.text.trim().isEmpty || parseSignedAmount(_balance.text) != null;

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || !_balanceValid || !_rateValid || _saving) return;
    setState(() => _saving = true);
    final dao = ref.read(accountsDaoProvider);
    final target = parseSignedAmount(_balance.text) ?? 0;
    final existing = widget.balance;
    try {
      if (_currency == kUsd && _rateCents != null) {
        await ref
            .read(settingsDaoProvider)
            .setValue(SettingsDao.usdRateKey, '$_rateCents');
      }
      final investments = ref.read(investmentsDaoProvider);
      final isInvestment = _type == AccountType.investment;
      if (existing == null) {
        final id = await dao.insertAccount(
          AccountsCompanion.insert(
            name: name,
            type: _type,
            color: Value(_color),
            currency: Value(_currency),
            initialBalanceCents: Value(target),
          ),
        );
        // Starting point of the gain.
        if (isInvestment) await investments.ensureBaseline(id);
      } else {
        await dao.patchAccount(
          existing.account.id,
          AccountsCompanion(
            name: Value(name),
            type: Value(_type),
            color: Value(_color),
          ),
        );
        final id = existing.account.id;
        if (_currency != existing.account.currency) {
          // The typed balance is already in the new currency.
          await dao.changeCurrency(id, _currency, target);
          if (isInvestment) await investments.ensureBaseline(id);
        } else if (isInvestment) {
          // A new value of an investment is history, not a correction.
          await investments.ensureBaseline(id);
          if (target != existing.balanceCents) {
            await investments.addValuation(id, target);
          }
        } else if (target != existing.balanceCents) {
          await dao.setBalance(id, target);
        }
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('Account save failed: ${e.runtimeType}');
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _archive() async {
    final account = _account;
    if (account == null) return;
    final dao = ref.read(accountsDaoProvider);
    final active = await dao.watchAll().first;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (active.length <= 1) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Tiene que quedar al menos una')),
        );
      return;
    }
    await dao.archiveAccount(account.id);
    if (!mounted) return;
    Navigator.pop(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Billetera archivada'),
          action: SnackBarAction(
            label: 'Deshacer',
            onPressed: () => dao.unarchiveAccount(account.id),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.balance == null;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isNew ? 'Nueva billetera' : 'Editar billetera',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              autofocus: isNew,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nombre',
                hintText: 'Ej.: Banco Galicia, Ahorros, Visa',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in AccountType.values)
                  ChoiceChip(
                    avatar: Icon(accountTypeIcon(t), size: 18),
                    label: Text(accountTypeLabel(t)),
                    selected: _type == t,
                    onSelected: (_) => setState(() => _type = t),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: kArs, label: Text(r'Pesos ($)')),
                ButtonSegment(value: kUsd, label: Text(r'Dólares (US$)')),
              ],
              selected: {_currency},
              onSelectionChanged: (s) => setState(() => _currency = s.first),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _balance,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[\d.,\-]')),
              ],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _type == AccountType.investment
                    ? (isNew ? 'Valor inicial' : 'Valor actual')
                    : (isNew ? 'Saldo inicial' : 'Saldo actual'),
                prefixText: '${currencySymbol(_currency)} ',
                helperText: !isNew && _currency != _account?.currency
                    ? 'Poné el saldo en la nueva moneda'
                    : _type == AccountType.investment
                    ? 'Lo que vale hoy en tu broker. Para sumarle plata, '
                          'hacé una transferencia desde otra billetera'
                    : isNew
                    ? 'Lo que tenés hoy en esta billetera'
                    : 'Si no coincide con la realidad, corregilo acá: '
                          'no se crea ningún gasto',
                helperMaxLines: 2,
                errorText: _balanceValid ? null : 'Monto inválido',
                border: const OutlineInputBorder(),
              ),
            ),
            if (_currency == kUsd) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
                ],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Cotización del dólar',
                  prefixText: r'$ ',
                  helperText:
                      'Cuántos pesos vale US\$ 1. Se usa para los totales en '
                      'pesos; la cambiás cuando quieras en Ajustes.',
                  helperMaxLines: 2,
                  errorText: _rateValid ? null : 'Poné la cotización',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in kCategoryColors)
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(c),
                      ),
                      child: _color == c
                          ? const Icon(Icons.check, color: Colors.white)
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Guardar'),
            ),
            if (!isNew) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _archive,
                icon: const Icon(Icons.archive_outlined),
                label: const Text('Archivar billetera'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
