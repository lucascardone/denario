import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/category_icons.dart';
import '../../data/database.dart';
import '../../data/providers.dart';

final archivedCategoriesProvider = StreamProvider.autoDispose<List<Category>>(
  (ref) => ref
      .watch(categoriesDaoProvider)
      .watchAll(includeArchived: true)
      .map(
        (all) => [
          for (final c in all)
            if (c.archived) c,
        ],
      ),
);

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expenses =
        ref.watch(categoriesProvider(TxKind.expense)).value ??
        const <Category>[];
    final incomes =
        ref.watch(categoriesProvider(TxKind.income)).value ??
        const <Category>[];
    final archived =
        ref.watch(archivedCategoriesProvider).value ?? const <Category>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Categorías')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          _Section(title: 'Gastos', items: expenses),
          _Section(title: 'Ingresos', items: incomes),
          if (archived.isNotEmpty) _ArchivedSection(items: archived),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Nueva categoría',
        onPressed: () => _editCategory(context, null),
        child: const Icon(Icons.add),
      ),
    );
  }
}

Future<void> _editCategory(BuildContext context, Category? category) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CategorySheet(category: category),
  );
}

class _Section extends ConsumerWidget {
  const _Section({required this.title, required this.items});

  final String title;
  final List<Category> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(title, style: theme.textTheme.titleMedium),
        ),
        for (final c in items)
          ListTile(
            onTap: () => _editCategory(context, c),
            leading: CircleAvatar(
              backgroundColor: Color(c.color).withValues(alpha: 0.2),
              child: Icon(categoryIcon(c.icon), color: Color(c.color)),
            ),
            title: Text(c.name),
            trailing: IconButton(
              tooltip: 'Archivar ${c.name}',
              icon: const Icon(Icons.archive_outlined),
              onPressed: () => _archive(context, ref, c),
            ),
          ),
      ],
    );
  }

  Future<void> _archive(BuildContext context, WidgetRef ref, Category c) async {
    final dao = ref.read(categoriesDaoProvider);
    final messenger = ScaffoldMessenger.of(context);
    await dao.archiveCategory(c.id);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Categoría archivada'),
          action: SnackBarAction(
            label: 'Deshacer',
            onPressed: () => dao.unarchiveCategory(c.id),
          ),
        ),
      );
  }
}

class _ArchivedSection extends ConsumerWidget {
  const _ArchivedSection({required this.items});

  final List<Category> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ExpansionTile(
      title: Text('Archivadas (${items.length})'),
      children: [
        for (final c in items)
          ListTile(
            leading: CircleAvatar(
              backgroundColor: Color(c.color).withValues(alpha: 0.2),
              child: Icon(categoryIcon(c.icon), color: Color(c.color)),
            ),
            title: Text(c.name),
            trailing: TextButton(
              onPressed: () =>
                  ref.read(categoriesDaoProvider).unarchiveCategory(c.id),
              child: const Text('Restaurar'),
            ),
          ),
      ],
    );
  }
}

class _CategorySheet extends ConsumerStatefulWidget {
  const _CategorySheet({this.category});

  final Category? category;

  @override
  ConsumerState<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends ConsumerState<_CategorySheet> {
  late final _name = TextEditingController(text: widget.category?.name ?? '');
  late String _icon = widget.category?.icon ?? kSelectableCategoryIcons.first;
  late int _color = widget.category?.color ?? kCategoryColors.first;
  late TxKind _kind = widget.category?.kind ?? TxKind.expense;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final dao = ref.read(categoriesDaoProvider);
    final existing = widget.category;
    if (existing == null) {
      await dao.insertCategory(
        CategoriesCompanion.insert(
          name: name,
          icon: _icon,
          color: _color,
          kind: _kind,
          sortOrder: const Value(999),
        ),
      );
    } else {
      await dao.updateCategory(
        existing.copyWith(name: name, icon: _icon, color: _color),
      );
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isNew = widget.category == null;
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
            if (isNew) ...[
              SegmentedButton<TxKind>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: TxKind.expense, label: Text('Gasto')),
                  ButtonSegment(value: TxKind.income, label: Text('Ingreso')),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() => _kind = s.first),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _name,
              autofocus: isNew,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nombre',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final name in kSelectableCategoryIcons)
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() => _icon = name),
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _icon == name
                            ? Color(_color).withValues(alpha: 0.25)
                            : null,
                        border: Border.all(
                          color: _icon == name
                              ? Color(_color)
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        categoryIcon(name),
                        color: _icon == name
                            ? Color(_color)
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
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
            FilledButton(onPressed: _save, child: const Text('Guardar')),
          ],
        ),
      ),
    );
  }
}
