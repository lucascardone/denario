import 'dart:convert';

import 'package:drift/drift.dart';

import '../database.dart';

/// Error de import/export con mensaje apto para mostrar al usuario.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Export/import JSON y export CSV sobre la base. Lógica pura, sin plugins:
/// leer/escribir el archivo (SAF) es responsabilidad de la UI.
class BackupService {
  BackupService(this._db);

  final AppDatabase _db;

  static const _format = 'gastos-backup';

  /// Todas las tablas, con ids, montos en centavos y fechas ISO-8601 (UTC).
  Future<String> exportJson() async {
    final accounts = await (_db.select(
      _db.accounts,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final categories = await (_db.select(
      _db.categories,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final txs = await (_db.select(
      _db.transactions,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final rules = await (_db.select(
      _db.merchantRules,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final budgets = await (_db.select(
      _db.budgets,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final valuations = await (_db.select(
      _db.investmentValuations,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final settings = await (_db.select(
      _db.appSettings,
    )..orderBy([(t) => OrderingTerm.asc(t.key)])).get();
    final goals = await (_db.select(
      _db.goals,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final netWorth = await (_db.select(
      _db.netWorthSnapshots,
    )..orderBy([(t) => OrderingTerm.asc(t.month)])).get();
    final reflections = await (_db.select(
      _db.monthlyReflections,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

    String iso(DateTime d) => d.toUtc().toIso8601String();
    final map = <String, Object?>{
      'format': _format,
      'schemaVersion': _db.schemaVersion,
      'exportedAt': iso(DateTime.now()),
      'accounts': [
        for (final a in accounts)
          {
            'id': a.id,
            'name': a.name,
            'type': a.type.name,
            'currency': a.currency,
            'sortOrder': a.sortOrder,
            'archived': a.archived,
            'initialBalanceCents': a.initialBalanceCents,
            'color': a.color,
          },
      ],
      'categories': [
        for (final c in categories)
          {
            'id': c.id,
            'name': c.name,
            'icon': c.icon,
            'color': c.color,
            'kind': c.kind.name,
            'parentId': c.parentId,
            'sortOrder': c.sortOrder,
            'archived': c.archived,
          },
      ],
      'transactions': [
        for (final t in txs)
          {
            'id': t.id,
            'amountCents': t.amountCents,
            'kind': t.kind.name,
            'currency': t.currency,
            'date': iso(t.date),
            'description': t.description,
            'counterparty': t.counterparty,
            'categoryId': t.categoryId,
            'accountId': t.accountId,
            'transferAccountId': t.transferAccountId,
            'transferAmountCents': t.transferAmountCents,
            'source': t.source.name,
            'externalId': t.externalId,
            'status': t.status.name,
            'createdAt': iso(t.createdAt),
          },
      ],
      'merchantRules': [
        for (final r in rules)
          {
            'id': r.id,
            'pattern': r.pattern,
            'categoryId': r.categoryId,
            'createdAt': iso(r.createdAt),
          },
      ],
      'budgets': [
        for (final b in budgets)
          {
            'id': b.id,
            'categoryId': b.categoryId,
            'amountCents': b.amountCents,
            'period': b.period.name,
          },
      ],
      'investmentValuations': [
        for (final v in valuations)
          {
            'id': v.id,
            'accountId': v.accountId,
            'date': iso(v.date),
            'valueCents': v.valueCents,
          },
      ],
      'goals': [
        for (final g in goals)
          {
            'id': g.id,
            'name': g.name,
            'targetUsdCents': g.targetUsdCents,
            'reachedAt': g.reachedAt == null ? null : iso(g.reachedAt!),
          },
      ],
      'netWorthSnapshots': [
        for (final s in netWorth)
          {
            'month': s.month,
            'usdCents': s.usdCents,
            'arsCents': s.arsCents,
            'rateCents': s.rateCents,
          },
      ],
      'monthlyReflections': [
        for (final r in reflections)
          {
            'id': r.id,
            'month': r.month,
            'kind': r.kind.name,
            'summary': r.summary,
            'items': r.items,
            'createdAt': iso(r.createdAt),
          },
      ],
      'settings': {for (final s in settings) s.key: s.value},
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// Reemplaza TODO el contenido por el del backup, preservando ids. Valida y
  /// parsea todo antes de tocar la base; si algo falla en la escritura se hace
  /// rollback. Lanza [BackupException].
  Future<void> importJson(String json) async {
    final data = _parse(json);
    try {
      await _db.transaction(() async {
        // Las FK se verifican recién al final de la transacción.
        await _db.customStatement('PRAGMA defer_foreign_keys = ON');
        await _db.delete(_db.transactions).go();
        await _db.delete(_db.merchantRules).go();
        await _db.delete(_db.budgets).go();
        await _db.delete(_db.categories).go();
        await _db.delete(_db.accounts).go();
        await _db.delete(_db.appSettings).go();
        await _db.delete(_db.investmentValuations).go();
        await _db.delete(_db.netWorthSnapshots).go();
        await _db.delete(_db.monthlyReflections).go();
        // Un backup anterior a v5 no trae objetivos: quedan los que hay.
        if (data.goals != null) await _db.delete(_db.goals).go();
        await _db.batch((b) {
          if (data.goals case final goals?) b.insertAll(_db.goals, goals);
          b.insertAll(_db.netWorthSnapshots, data.netWorth);
          b.insertAll(_db.monthlyReflections, data.reflections);
          b.insertAll(_db.investmentValuations, data.valuations);
          b.insertAll(_db.appSettings, data.settings);
          b.insertAll(_db.accounts, data.accounts);
          b.insertAll(_db.categories, data.categories);
          b.insertAll(_db.transactions, data.transactions);
          b.insertAll(_db.merchantRules, data.rules);
          b.insertAll(_db.budgets, data.budgets);
        });
        final bad = await _db.customSelect('PRAGMA foreign_key_check').get();
        if (bad.isNotEmpty) {
          throw const BackupException(
            'El backup tiene referencias rotas (categoría o cuenta inexistente).',
          );
        }
      });
    } on BackupException {
      rethrow;
    } catch (e) {
      throw BackupException(
        'No se pudo importar el backup; no se modificó nada. ($e)',
      );
    }
  }

  /// CSV de movimientos confirmados, fecha asc. Separador `;`, coma decimal,
  /// UTF-8 con BOM (Excel).
  Future<String> exportCsv() async {
    final toAccounts = _db.alias(_db.accounts, 'to_account');
    final q =
        _db.select(_db.transactions).join([
            leftOuterJoin(
              _db.categories,
              _db.categories.id.equalsExp(_db.transactions.categoryId),
            ),
            innerJoin(
              _db.accounts,
              _db.accounts.id.equalsExp(_db.transactions.accountId),
            ),
            leftOuterJoin(
              toAccounts,
              toAccounts.id.equalsExp(_db.transactions.transferAccountId),
            ),
          ])
          ..where(_db.transactions.status.equalsValue(TxStatus.confirmed))
          ..orderBy([
            OrderingTerm.asc(_db.transactions.date.unixepoch),
            OrderingTerm.asc(_db.transactions.id),
          ]);
    final rows = await q.get();

    String two(int n) => n.toString().padLeft(2, '0');
    String fmtDate(DateTime d) {
      final l = d.toLocal();
      return '${l.year}-${two(l.month)}-${two(l.day)} '
          '${two(l.hour)}:${two(l.minute)}';
    }

    String fmtAmount(int cents) {
      final abs = cents.abs();
      return '${cents < 0 ? '-' : ''}${abs ~/ 100},${two(abs % 100)}';
    }

    String esc(String? s) {
      final v = s ?? '';
      return v.contains(RegExp('[;"\r\n]'))
          ? '"${v.replaceAll('"', '""')}"'
          : v;
    }

    final buf = StringBuffer('﻿')
      ..write(
        'fecha;tipo;monto;categoria;cuenta;descripcion;contraparte;cuenta_destino\r\n',
      );
    for (final r in rows) {
      final t = r.readTable(_db.transactions);
      buf.write(
        [
          fmtDate(t.date),
          switch (t.kind) {
            TxKind.expense => 'gasto',
            TxKind.income => 'ingreso',
            TxKind.transfer => 'transferencia',
          },
          fmtAmount(t.amountCents),
          esc(r.readTableOrNull(_db.categories)?.name),
          esc(r.readTable(_db.accounts).name),
          esc(t.description),
          esc(t.counterparty),
          esc(r.readTableOrNull(toAccounts)?.name),
        ].join(';'),
      );
      buf.write('\r\n');
    }
    return buf.toString();
  }

  // ---------------------------------------------------------------- parsing

  _Parsed _parse(String json) {
    final Object? root;
    try {
      root = jsonDecode(json);
    } catch (_) {
      throw const BackupException('El archivo no es un JSON válido.');
    }
    if (root is! Map<String, Object?> || root['format'] != _format) {
      throw const BackupException('El archivo no es un backup de Gastos.');
    }
    final version = root['schemaVersion'];
    if (version is! int) {
      throw const BackupException('El backup no indica la versión.');
    }
    if (version > _db.schemaVersion) {
      throw BackupException(
        'El backup es de una versión más nueva ($version) que esta app '
        '(${_db.schemaVersion}). Actualizá la app.',
      );
    }
    final map = root;
    try {
      List<Map<String, Object?>> list(String key) => [
        for (final e in (map[key] as List)) (e as Map).cast<String, Object?>(),
      ];
      T en<T extends Enum>(List<T> values, Object? name) =>
          values.byName(name! as String);
      DateTime dt(Object? v) => DateTime.parse(v! as String).toLocal();
      int req(Object? v) => v! as int;

      return _Parsed(
        accounts: [
          for (final m in list('accounts'))
            AccountsCompanion.insert(
              id: Value(req(m['id'])),
              name: m['name']! as String,
              type: en(AccountType.values, m['type']),
              currency: Value(m['currency']! as String),
              sortOrder: Value(req(m['sortOrder'])),
              archived: Value(m['archived'] as bool? ?? false),
              // Desde v2; un backup v1 arranca en 0 y con el color por defecto.
              initialBalanceCents: Value(m['initialBalanceCents'] as int? ?? 0),
              color: m['color'] is int
                  ? Value(m['color']! as int)
                  : const Value.absent(),
            ),
        ],
        categories: [
          for (final m in list('categories'))
            CategoriesCompanion.insert(
              id: Value(req(m['id'])),
              name: m['name']! as String,
              icon: m['icon']! as String,
              color: req(m['color']),
              kind: en(TxKind.values, m['kind']),
              parentId: Value(m['parentId'] as int?),
              sortOrder: Value(req(m['sortOrder'])),
              archived: Value(m['archived'] as bool? ?? false),
            ),
        ],
        transactions: [
          for (final m in list('transactions'))
            TransactionsCompanion.insert(
              id: Value(req(m['id'])),
              amountCents: req(m['amountCents']),
              kind: en(TxKind.values, m['kind']),
              currency: Value(m['currency']! as String),
              date: dt(m['date']),
              description: Value(m['description'] as String?),
              counterparty: Value(m['counterparty'] as String?),
              categoryId: Value(m['categoryId'] as int?),
              accountId: req(m['accountId']),
              transferAccountId: Value(m['transferAccountId'] as int?),
              transferAmountCents: Value(m['transferAmountCents'] as int?),
              source: en(TxSource.values, m['source']),
              externalId: Value(m['externalId'] as String?),
              status: Value(en(TxStatus.values, m['status'])),
              createdAt: Value(dt(m['createdAt'])),
            ),
        ],
        rules: [
          for (final m in list('merchantRules'))
            MerchantRulesCompanion.insert(
              id: Value(req(m['id'])),
              pattern: m['pattern']! as String,
              categoryId: req(m['categoryId']),
              createdAt: Value(dt(m['createdAt'])),
            ),
        ],
        budgets: [
          for (final m in list('budgets'))
            BudgetsCompanion.insert(
              id: Value(req(m['id'])),
              categoryId: Value(m['categoryId'] as int?),
              amountCents: req(m['amountCents']),
              period: en(BudgetPeriod.values, m['period']),
            ),
        ],
        // Desde v3.
        valuations: [
          for (final m in (map['investmentValuations'] as List? ?? const []))
            InvestmentValuationsCompanion.insert(
              id: Value(req((m as Map)['id'])),
              accountId: req(m['accountId']),
              date: dt(m['date']),
              valueCents: req(m['valueCents']),
            ),
        ],
        // Desde v5.
        goals: map['goals'] == null
            ? null
            : [
                for (final m in list('goals'))
                  GoalsCompanion.insert(
                    id: Value(req(m['id'])),
                    name: m['name']! as String,
                    targetUsdCents: req(m['targetUsdCents']),
                    reachedAt: Value(
                      m['reachedAt'] == null ? null : dt(m['reachedAt']),
                    ),
                  ),
              ],
        netWorth: [
          for (final m in (map['netWorthSnapshots'] as List? ?? const []))
            NetWorthSnapshotsCompanion.insert(
              month: (m as Map)['month']! as String,
              usdCents: req(m['usdCents']),
              arsCents: req(m['arsCents']),
              rateCents: req(m['rateCents']),
            ),
        ],
        reflections: [
          for (final m in (map['monthlyReflections'] as List? ?? const []))
            MonthlyReflectionsCompanion.insert(
              id: Value(req((m as Map)['id'])),
              month: m['month']! as String,
              kind: en(ReflectionKind.values, m['kind']),
              summary: m['summary']! as String,
              items: m['items']! as String,
              createdAt: dt(m['createdAt']),
            ),
        ],
        settings: [
          for (final e
              in ((map['settings'] as Map?) ?? const {})
                  .cast<String, Object?>()
                  .entries)
            AppSettingsCompanion.insert(key: e.key, value: e.value! as String),
        ],
      );
    } catch (e) {
      throw BackupException('El backup está dañado o incompleto. ($e)');
    }
  }
}

class _Parsed {
  const _Parsed({
    required this.accounts,
    required this.categories,
    required this.transactions,
    required this.rules,
    required this.budgets,
    required this.settings,
    required this.valuations,
    required this.goals,
    required this.netWorth,
    required this.reflections,
  });

  final List<AccountsCompanion> accounts;
  final List<CategoriesCompanion> categories;
  final List<TransactionsCompanion> transactions;
  final List<MerchantRulesCompanion> rules;
  final List<BudgetsCompanion> budgets;
  final List<AppSettingsCompanion> settings;
  final List<InvestmentValuationsCompanion> valuations;

  /// Null in a backup older than v5.
  final List<GoalsCompanion>? goals;
  final List<NetWorthSnapshotsCompanion> netWorth;
  final List<MonthlyReflectionsCompanion> reflections;
}
