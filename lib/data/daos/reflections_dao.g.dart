// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reflections_dao.dart';

// ignore_for_file: type=lint
mixin _$ReflectionsDaoMixin on DatabaseAccessor<AppDatabase> {
  $MonthlyReflectionsTable get monthlyReflections =>
      attachedDatabase.monthlyReflections;
  ReflectionsDaoManager get managers => ReflectionsDaoManager(this);
}

class ReflectionsDaoManager {
  final _$ReflectionsDaoMixin _db;
  ReflectionsDaoManager(this._db);
  $$MonthlyReflectionsTableTableManager get monthlyReflections =>
      $$MonthlyReflectionsTableTableManager(
        _db.attachedDatabase,
        _db.monthlyReflections,
      );
}
