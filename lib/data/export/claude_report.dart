import 'package:intl/intl.dart';

import '../../core/utils/money.dart';
import '../../domain/categorizer.dart';
import '../daos/settings_dao.dart';
import '../database.dart';

/// Instructions at the top of the report, so it can be pasted as is.
const kClaudePrompt = '''
Sos mi asesor de finanzas personales en Argentina. Con los datos de abajo:

1. Decime qué inversiones me generaron más ganancia (en pesos y en %) y cuáles rindieron peor. Si podés, comparalas con la inflación del período.
2. Identificá mis gastos hormiga: gastos chicos y frecuentes que sumados pesan. Decime cuánto suman por mes y por año.
3. Marcá los gastos más complicados: los más grandes, los que crecen mes a mes, suscripciones y cargos que se repiten.
4. Dame de 3 a 5 recomendaciones concretas y priorizadas, con cuánto ahorraría con cada una.

Respondé en español rioplatense, con tablas cortas. Si falta un dato, decilo en vez de inventarlo.''';

/// Builds a Markdown report (instructions + precomputed summaries + CSV of
/// movements) to paste into Claude or attach as a file.
class ClaudeReportService {
  ClaudeReportService(this._db);

  final AppDatabase _db;

  /// Pesos per dollar (cents) for this build; null = dollars count as 0.
  int? _rate;

  /// A movement in pesos.
  int _ars(TransactionWithDetails t) =>
      toArsCents(t.transaction.amountCents, t.transaction.currency, _rate) ?? 0;

  /// Expenses to the same place at least this many times are listed as
  /// possible "gastos hormiga".
  static const minRepeats = 3;

  /// [months] back from the current one (null = everything). With
  /// [hidePeople], names on person-to-person transfers become "Persona N".
  Future<String> build({
    int? months,
    bool hidePeople = true,
    DateTime? now,
  }) async {
    final today = now ?? DateTime.now();
    final end = DateTime(today.year, today.month + 1);
    DateTime start;
    if (months != null) {
      start = DateTime(today.year, today.month - months + 1);
    } else {
      final range = await _db.transactionsDao.watchDateRange().first;
      final first = range?.$1 ?? today;
      start = DateTime(first.year, first.month);
    }
    final txs = await _db.transactionsDao.getRange(start, end);
    final rateText = await _db.settingsDao.getValue(SettingsDao.usdRateKey);
    _rate = rateText == null ? null : int.tryParse(rateText);
    final wallets = await _db.accountsDao.watchBalances().first;
    final people = _PeopleAliases(enabled: hidePeople);

    final b = StringBuffer()
      ..writeln('# Mis finanzas, para analizar')
      ..writeln()
      ..writeln(
        kClaudePrompt
            .split('\n')
            .map((l) => l.isEmpty ? '>' : '> $l')
            .join('\n'),
      )
      ..writeln()
      ..writeln(
        'Período: ${_d(start)} al ${_d(end.subtract(const Duration(days: 1)))}. '
        'Montos en pesos argentinos. Exportado por la app Gastos el '
        '${_d(today)}. Las transferencias entre mis propias billeteras no '
        'son gastos ni ingresos.'
        '${_rate == null ? '' : ' Los montos en dólares se pasaron a pesos a ${_m(_rate!)} por dólar; en el CSV están en su moneda original.'}',
      )
      ..writeln();

    _monthly(b, txs, start, end);
    _byCategory(b, txs, TxKind.expense, 'Gastos por categoría');
    _byCategory(b, txs, TxKind.income, 'Ingresos por categoría');
    _repeated(b, txs, start, end, people);
    _biggest(b, txs, people);
    await _investments(b, wallets, txs);
    _wallets(b, wallets);
    _csv(b, txs, people);
    return b.toString();
  }

  /// One month of expenses for the end-of-month talk: no CSV, no investments
  /// and names of people hidden.
  Future<String> buildExpensesMonth(DateTime month) async {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    final from = DateTime(month.year, month.month - 2);
    final txs = await _db.transactionsDao.getRange(start, end);
    final history = await _db.transactionsDao.getRange(from, end);
    final rateText = await _db.settingsDao.getValue(SettingsDao.usdRateKey);
    _rate = rateText == null ? null : int.tryParse(rateText);
    final people = _PeopleAliases(enabled: true);
    final b = StringBuffer();
    _monthly(b, history, from, end);
    _byCategory(b, txs, TxKind.expense, 'Gastos por categoría');
    _byCategory(b, txs, TxKind.income, 'Ingresos por categoría');
    _repeated(b, txs, start, end, people);
    _biggest(b, txs, people);
    return b.toString();
  }

  // ------------------------------------------------------------- sections

  void _monthly(
    StringBuffer b,
    List<TransactionWithDetails> txs,
    DateTime start,
    DateTime end,
  ) {
    b
      ..writeln('## Resumen por mes')
      ..writeln()
      ..writeln('| Mes | Ingresos | Gastos | Balance |')
      ..writeln('|---|---:|---:|---:|');
    for (var m = start; m.isBefore(end); m = DateTime(m.year, m.month + 1)) {
      var inc = 0, exp = 0;
      for (final t in txs) {
        final d = t.transaction.date;
        if (d.year != m.year || d.month != m.month) continue;
        if (t.transaction.kind == TxKind.income) {
          inc += _ars(t);
        }
        if (t.transaction.kind == TxKind.expense) {
          exp += _ars(t);
        }
      }
      b.writeln(
        '| ${DateFormat('MMM yyyy').format(m)} | ${_m(inc)} | ${_m(exp)} '
        '| ${_m(inc - exp)} |',
      );
    }
    b.writeln();
  }

  void _byCategory(
    StringBuffer b,
    List<TransactionWithDetails> txs,
    TxKind kind,
    String title,
  ) {
    final totals = <String, (int, int)>{};
    var all = 0;
    for (final t in txs) {
      if (t.transaction.kind != kind) continue;
      final name = t.category?.name ?? 'Sin categoría';
      final (sum, n) = totals[name] ?? (0, 0);
      totals[name] = (sum + _ars(t), n + 1);
      all += _ars(t);
    }
    if (totals.isEmpty) return;
    final rows = totals.entries.toList()
      ..sort((a, c) => c.value.$1.compareTo(a.value.$1));
    b
      ..writeln('## $title')
      ..writeln()
      ..writeln('| Categoría | Total | % | Movimientos |')
      ..writeln('|---|---:|---:|---:|');
    for (final e in rows) {
      b.writeln(
        '| ${e.key} | ${_m(e.value.$1)} | '
        '${(e.value.$1 * 100 / all).round()}% | ${e.value.$2} |',
      );
    }
    b.writeln();
  }

  void _repeated(
    StringBuffer b,
    List<TransactionWithDetails> txs,
    DateTime start,
    DateTime end,
    _PeopleAliases people,
  ) {
    final groups = <String, List<TransactionWithDetails>>{};
    for (final t in txs) {
      if (t.transaction.kind != TxKind.expense) continue;
      final key = _placeOf(t, people);
      groups.putIfAbsent(key.toLowerCase(), () => []).add(t);
    }
    final repeated = groups.values.where((g) => g.length >= minRepeats).toList()
      ..sort((a, c) => _sum(c).compareTo(_sum(a)));
    if (repeated.isEmpty) return;
    final months = (end.year - start.year) * 12 + end.month - start.month;
    b
      ..writeln('## Gastos que se repiten (posibles gastos hormiga)')
      ..writeln()
      ..writeln(
        'Mismo comercio, persona o descripción con $minRepeats o más gastos.',
      )
      ..writeln()
      ..writeln('| Dónde | Categoría | Veces | Total | Promedio | Por mes |')
      ..writeln('|---|---|---:|---:|---:|---:|');
    for (final g in repeated.take(30)) {
      final total = _sum(g);
      b.writeln(
        '| ${_placeOf(g.first, people)} | '
        '${g.first.category?.name ?? 'Sin categoría'} | ${g.length} | '
        '${_m(total)} | ${_m(total ~/ g.length)} | '
        '${_m(total ~/ (months < 1 ? 1 : months))} |',
      );
    }
    b.writeln();
  }

  void _biggest(
    StringBuffer b,
    List<TransactionWithDetails> txs,
    _PeopleAliases people,
  ) {
    final expenses = [
      for (final t in txs)
        if (t.transaction.kind == TxKind.expense) t,
    ]..sort((a, c) => _ars(c).compareTo(_ars(a)));
    if (expenses.isEmpty) return;
    b
      ..writeln('## Los 10 gastos más grandes')
      ..writeln()
      ..writeln('| Fecha | Monto | Categoría | Dónde |')
      ..writeln('|---|---:|---|---|');
    for (final t in expenses.take(10)) {
      b.writeln(
        '| ${_d(t.transaction.date)} | ${_m(_ars(t))} | '
        '${t.category?.name ?? 'Sin categoría'} | ${_placeOf(t, people)} |',
      );
    }
    b.writeln();
  }

  Future<void> _investments(
    StringBuffer b,
    List<AccountBalance> wallets,
    List<TransactionWithDetails> txs,
  ) async {
    final investments = [
      for (final w in wallets)
        if (w.account.type == AccountType.investment) w,
    ];
    // Interest/dividends credited anywhere (e.g. MP's daily returns).
    final returns = <String, int>{};
    for (final t in txs) {
      if (t.transaction.kind == TxKind.income &&
          t.category?.name == kInvestmentReturnsCategory) {
        returns.update(
          t.account.name,
          (v) => v + _ars(t),
          ifAbsent: () => _ars(t),
        );
      }
    }
    if (investments.isEmpty && returns.isEmpty) return;
    b
      ..writeln('## Inversiones')
      ..writeln();
    if (investments.isNotEmpty) {
      b
        ..writeln(
          'Ganancia = valor actual - (primer valor registrado + plata que '
          'puse después - plata que saqué). Incluye intereses, dividendos y '
          'comisiones dentro de esa billetera.',
        )
        ..writeln()
        ..writeln(
          '| Inversión | Puse | Valor actual | Ganancia | Rendimiento | Desde |',
        )
        ..writeln('|---|---:|---:|---:|---:|---|');
      final details = StringBuffer();
      for (final w in investments) {
        final p = await _db.investmentsDao.performance(w.account.id);
        final pct = p.returnPct;
        b.writeln(
          '| ${w.account.name} | ${_mc(p.contributedCents, w)} | '
          '${_mc(p.valueCents, w)} | ${_mc(p.gainCents, w)} | '
          '${pct == null ? '-' : '${pct.toStringAsFixed(1)}%'} | '
          '${p.since == null ? '-' : _d(p.since!)} |',
        );
        if (p.steps.isNotEmpty) {
          details.writeln('- **${w.account.name}**:');
          for (final s in p.steps) {
            details.writeln(
              '  - ${_d(s.from)} → ${_d(s.to)}: de ${_mc(s.startCents, w)} a '
              '${_mc(s.endCents, w)}, aportes netos ${_mc(s.flowsCents, w)}, '
              'ganancia ${_mc(s.gainCents, w)}',
            );
          }
        }
      }
      b.writeln();
      if (details.isNotEmpty) {
        b
          ..writeln('Historial de valores:')
          ..writeln()
          ..write(details)
          ..writeln();
      }
    }
    if (returns.isNotEmpty) {
      b
        ..writeln(
          'Rendimientos cobrados en el período (intereses, dividendos):',
        )
        ..writeln();
      returns.forEach((name, cents) => b.writeln('- $name: ${_m(cents)}'));
      b.writeln();
    }
  }

  void _wallets(StringBuffer b, List<AccountBalance> wallets) {
    b
      ..writeln('## Billeteras hoy')
      ..writeln()
      ..writeln('| Billetera | Tipo | Saldo |')
      ..writeln('|---|---|---:|');
    for (final w in wallets) {
      b.writeln(
        '| ${w.account.name} | ${_typeName(w.account.type)} | '
        '${_mc(w.balanceCents, w)} |',
      );
    }
    b.writeln();
  }

  void _csv(
    StringBuffer b,
    List<TransactionWithDetails> txs,
    _PeopleAliases people,
  ) {
    b
      ..writeln('## Movimientos (CSV, separador ;)')
      ..writeln()
      ..writeln('```csv')
      ..writeln(
        'fecha;tipo;monto;moneda;categoria;billetera;detalle;billetera_destino',
      );
    for (final t in txs) {
      final tx = t.transaction;
      b.writeln(
        [
          DateFormat('yyyy-MM-dd').format(tx.date),
          switch (tx.kind) {
            TxKind.expense => 'gasto',
            TxKind.income => 'ingreso',
            TxKind.transfer => 'transferencia',
          },
          (tx.amountCents / 100).toStringAsFixed(2),
          tx.currency,
          t.category?.name ?? '',
          t.account.name,
          tx.kind == TxKind.transfer
              ? (tx.description ?? '')
              : _placeOf(t, people),
          t.toAccount?.name ?? '',
        ].map(_csvCell).join(';'),
      );
    }
    b.writeln('```');
  }

  // -------------------------------------------------------------- helpers

  int _sum(List<TransactionWithDetails> g) => g.fold(0, (s, t) => s + _ars(t));

  /// Where the money went: counterparty, else note, else category.
  static String _placeOf(TransactionWithDetails t, _PeopleAliases people) {
    final cp = t.transaction.counterparty?.trim() ?? '';
    final note = t.transaction.description?.trim() ?? '';
    final name = cp.isNotEmpty ? cp : note;
    if (name.isEmpty) return t.category?.name ?? 'Sin detalle';
    final category = t.category?.name;
    final isPerson =
        category == kTransfersToPeopleCategory ||
        category == kTransfersReceivedCategory;
    return isPerson ? people.alias(name) : name;
  }

  static String _csvCell(String s) =>
      s.contains(RegExp('[;"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;

  static String _m(int cents) => formatCents(cents).replaceAll(' ', ' ');

  /// Amount in the wallet's own currency.
  static String _mc(int cents, AccountBalance w) =>
      formatMoney(cents, w.account.currency).replaceAll('\u00A0', ' ');

  static String _d(DateTime d) => DateFormat('d/M/yyyy').format(d);

  static String _typeName(AccountType t) => switch (t) {
    AccountType.mercadoPago => 'Mercado Pago',
    AccountType.cash => 'Efectivo',
    AccountType.bank => 'Banco',
    AccountType.card => 'Tarjeta',
    AccountType.investment => 'Inversión',
  };
}

/// Replaces people's names by "Persona 1", "Persona 2"... consistently.
class _PeopleAliases {
  _PeopleAliases({required this.enabled});

  final bool enabled;
  final _map = <String, String>{};

  String alias(String name) {
    if (!enabled) return name;
    return _map.putIfAbsent(
      name.toLowerCase(),
      () => 'Persona ${_map.length + 1}',
    );
  }
}
