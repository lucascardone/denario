import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/data/backup/backup_service.dart';
import 'package:gastos/data/database.dart';
import 'package:gastos/data/seed.dart';
import 'package:gastos/domain/reflection.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  // A new install starts without goals: each user sets their own.
  Future<void> addDefaultGoals() async {
    for (final (name, cents) in kDefaultGoals) {
      await db.goalsDao.addGoal(name, cents);
    }
  }

  test('a new database starts without goals', () async {
    expect(await db.goalsDao.allGoals(), isEmpty);
  });

  test('reached goals stay reached; editing one judges it again', () async {
    await addDefaultGoals();
    await db.goalsDao.markReached(3000000);
    var goals = await db.goalsDao.allGoals();
    expect(goals.where((g) => g.reachedAt != null), hasLength(1));

    await db.goalsDao.markReached(100);
    goals = await db.goalsDao.allGoals();
    expect(goals.first.reachedAt, isNotNull);

    await db.goalsDao.updateGoal(goals.first.id, 'Casa', 9000000);
    goals = await db.goalsDao.allGoals();
    final casa = goals.firstWhere((g) => g.name == 'Casa');
    expect(casa.reachedAt, isNull);
    expect(goals.indexOf(casa), 1);
  });

  test('one net worth snapshot per month', () async {
    Future<void> record(int usd) => db.goalsDao.recordSnapshot(
      month: '2026-11',
      usdCents: usd,
      arsCents: usd * 1500,
      rateCents: 150000,
    );
    await record(100);
    await record(200);
    final all = await db.goalsDao.watchSnapshots().first;
    expect(all.single.usdCents, 200);
  });

  test('a reflection is replaced; only ticked learnings are active', () async {
    final dao = db.reflectionsDao;
    await dao.save(
      month: '2026-09',
      kind: ReflectionKind.investments,
      summary: 'Septiembre',
      items: encodeItems(const [ReflectionItem(text: 'Vieja')]),
    );
    await dao.save(
      month: '2026-10',
      kind: ReflectionKind.investments,
      summary: 'Primero',
      items: '[]',
    );
    await dao.save(
      month: '2026-10',
      kind: ReflectionKind.investments,
      summary: 'Segundo',
      items: encodeItems(const [
        ReflectionItem(text: 'Nueva'),
        ReflectionItem(text: 'Sin tildar', active: false),
      ]),
    );
    await dao.save(
      month: '2026-10',
      kind: ReflectionKind.expenses,
      summary: 'Gastos',
      items: encodeItems(const [ReflectionItem(text: 'Una nota')]),
    );

    final october = await dao
        .watchMonth('2026-10', ReflectionKind.investments)
        .first;
    expect(october!.summary, 'Segundo');
    expect(await dao.activeLearnings(), ['Nueva', 'Vieja']);

    final items = decodeItems(october.items);
    items[0] = items[0].copyWith(active: false);
    await dao.setItems(october.id, encodeItems(items));
    expect(await dao.activeLearnings(), ['Vieja']);
  });

  group('backup', () {
    test('the new tables make the round trip', () async {
      await addDefaultGoals();
      await db.goalsDao.addGoal('Casa', 12000000);
      await db.goalsDao.markReached(3000000);
      await db.goalsDao.recordSnapshot(
        month: '2026-11',
        usdCents: 1,
        arsCents: 2,
        rateCents: 3,
      );
      await db.reflectionsDao.save(
        month: '2026-10',
        kind: ReflectionKind.expenses,
        summary: 'Resumen',
        items: '[]',
      );
      final json = await BackupService(db).exportJson();

      final other = AppDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      await BackupService(other).importJson(json);

      final goals = await other.goalsDao.allGoals();
      expect(goals.map((g) => g.name), contains('Casa'));
      expect(goals.first.reachedAt, isNotNull);
      expect(await other.goalsDao.watchSnapshots().first, hasLength(1));
      final r = await other.reflectionsDao.all(ReflectionKind.expenses);
      expect(r.single.summary, 'Resumen');
    });

    test('a backup from before v5 keeps the goals already there', () async {
      await addDefaultGoals();
      final old = jsonDecode(await BackupService(db).exportJson()) as Map;
      old
        ..remove('goals')
        ..remove('netWorthSnapshots')
        ..remove('monthlyReflections')
        ..['schemaVersion'] = 4;
      await BackupService(db).importJson(jsonEncode(old));
      expect(await db.goalsDao.allGoals(), hasLength(kDefaultGoals.length));
    });
  });
}
