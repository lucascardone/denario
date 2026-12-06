import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/category_icons.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../accounts/accounts_screen.dart';
import 'widgets/transaction_list.dart';

/// Ids of the movements selected with a long press. Empty = not selecting.
class SelectionNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  void toggle(int id) =>
      state = state.contains(id) ? ({...state}..remove(id)) : {...state, id};

  /// Selects all of [ids], or unselects them when all were already selected.
  void toggleAll(Iterable<int> ids) => state = ids.every(state.contains)
      ? state.difference(ids.toSet())
      : {...state, ...ids};

  void clear() {
    if (state.isNotEmpty) state = const {};
  }
}

final selectionProvider = NotifierProvider<SelectionNotifier, Set<int>>(
  SelectionNotifier.new,
);

/// Movements just deleted from the list, hidden until the database stream
/// drops them (a swiped-away row must leave the tree at once).
class HiddenTxNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  void hide(Iterable<int> ids) => state = {...state, ...ids};

  void unhide(Iterable<int> ids) => state = state.difference(ids.toSet());
}

final hiddenTxProvider = NotifierProvider<HiddenTxNotifier, Set<int>>(
  HiddenTxNotifier.new,
);

void _toast(ScaffoldMessengerState messenger, String text, VoidCallback undo) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: SnackBarAction(label: 'Deshacer', onPressed: undo),
      ),
    );
}

String _count(int n, String one, String many) => n == 1 ? one : '$n $many';

/// Deletes [ids] with "Deshacer". Uses the container (not a WidgetRef) since
/// the row that triggered it is gone when the snackbar action runs.
Future<void> deleteTransactions(BuildContext context, Set<int> ids) async {
  if (ids.isEmpty) return;
  final container = ProviderScope.containerOf(context);
  final messenger = ScaffoldMessenger.of(context);
  final hidden = container.read(hiddenTxProvider.notifier);
  final dao = container.read(transactionsDaoProvider);
  hidden.hide(ids);
  container.read(selectionProvider.notifier).clear();
  final List<Transaction> rows;
  try {
    rows = await dao.deleteMany(ids);
  } catch (e) {
    debugPrint('Bulk delete failed: ${e.runtimeType}');
    hidden.unhide(ids);
    messenger.showSnackBar(const SnackBar(content: Text('No se pudo borrar')));
    return;
  }
  // By now the list stream no longer has them.
  Timer(const Duration(seconds: 2), () => hidden.unhide(ids));
  _toast(
    messenger,
    _count(rows.length, 'Movimiento borrado', 'movimientos borrados'),
    () => dao.restoreMany(rows),
  );
}

/// Bottom bar shown while selecting: count + bulk actions.
class SelectionBar extends ConsumerWidget {
  const SelectionBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectionProvider);
    final theme = Theme.of(context);
    return BottomAppBar(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Cancelar selección',
            icon: const Icon(Icons.close),
            onPressed: () => ref.read(selectionProvider.notifier).clear(),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              _count(selected.length, '1 seleccionado', 'seleccionados'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Cambiar categoría',
            icon: const Icon(Icons.label_outline),
            onPressed: () => _changeCategory(context, ref, selected),
          ),
          IconButton(
            tooltip: 'Mover a otra billetera',
            icon: const Icon(Icons.account_balance_wallet_outlined),
            onPressed: () => _changeAccount(context, ref, selected),
          ),
          IconButton(
            tooltip: 'Borrar seleccionados',
            icon: Icon(Icons.delete_outline, color: theme.colorScheme.error),
            onPressed: () => deleteTransactions(context, selected),
          ),
        ],
      ),
    );
  }

  Future<void> _changeCategory(
    BuildContext context,
    WidgetRef ref,
    Set<int> ids,
  ) async {
    final dao = ref.read(transactionsDaoProvider);
    final rules = ref.read(merchantRulesDaoProvider);
    final messenger = ScaffoldMessenger.of(context);
    final before = await dao.getByIds(ids);
    final kinds = {
      for (final t in before)
        if (t.kind != TxKind.transfer) t.kind,
    };
    if (!context.mounted) return;
    if (kinds.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Las transferencias no tienen categoría')),
      );
      return;
    }
    final picked = await showModalBottomSheet<_CategoryChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _CategoryPicker(kinds: kinds),
    );
    if (picked == null) return;
    final category = picked.category;
    final n = await dao.setCategoryMany(ids, category?.id, category?.kind);
    if (category != null) {
      // Teach the categorizer, as when editing one by one.
      for (final t in before) {
        final cp = t.counterparty?.trim() ?? '';
        if (t.kind == category.kind && cp.isNotEmpty) {
          await rules.learn(cp, category.id);
        }
      }
    }
    ref.read(selectionProvider.notifier).clear();
    _toast(
      messenger,
      'Categoría cambiada en ${_count(n, '1 movimiento', 'movimientos')}',
      () => dao.replaceMany(before),
    );
  }

  Future<void> _changeAccount(
    BuildContext context,
    WidgetRef ref,
    Set<int> ids,
  ) async {
    final dao = ref.read(transactionsDaoProvider);
    final messenger = ScaffoldMessenger.of(context);
    final accounts = await ref.read(accountsDaoProvider).watchAll().first;
    if (!context.mounted) return;
    final picked = await showModalBottomSheet<Account>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _SheetTitle('Mover a'),
            for (final a in accounts)
              ListTile(
                leading: TxIcon(
                  icon: accountTypeIcon(a.type),
                  color: Color(a.color),
                ),
                title: Text(a.name),
                onTap: () => Navigator.pop(ctx, a),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    final before = await dao.getByIds(ids);
    final n = await dao.setAccountMany(ids, picked.id);
    ref.read(selectionProvider.notifier).clear();
    _toast(
      messenger,
      '${_count(n, '1 movimiento movido', 'movimientos movidos')} '
      'a ${picked.name}',
      () => dao.replaceMany(before),
    );
  }
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

/// The picked category; null category = "Sin categoría".
class _CategoryChoice {
  const _CategoryChoice(this.category);
  final Category? category;
}

class _CategoryPicker extends ConsumerWidget {
  const _CategoryPicker({required this.kinds});

  final Set<TxKind> kinds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sections = [
      if (kinds.contains(TxKind.expense))
        ('Gastos', ref.watch(categoriesProvider(TxKind.expense)).value),
      if (kinds.contains(TxKind.income))
        ('Ingresos', ref.watch(categoriesProvider(TxKind.income)).value),
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, controller) => ListView(
        controller: controller,
        children: [
          const _SheetTitle('Cambiar categoría'),
          ListTile(
            leading: TxIcon(
              icon: Icons.label_outline,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            title: const Text('Sin categoría'),
            onTap: () => Navigator.pop(context, const _CategoryChoice(null)),
          ),
          for (final (title, cats) in sections) ...[
            if (sections.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                child: Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final c in cats ?? const <Category>[])
              ListTile(
                leading: TxIcon(
                  icon: categoryIcon(c.icon),
                  color: Color(c.color),
                ),
                title: Text(c.name),
                onTap: () => Navigator.pop(context, _CategoryChoice(c)),
              ),
          ],
        ],
      ),
    );
  }
}

/// Wraps a screen that lists movements: Back first leaves selection mode.
class SelectionScope extends ConsumerWidget {
  const SelectionScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selecting = ref.watch(selectionProvider).isNotEmpty;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(selectionProvider.notifier).clear();
      },
      child: child,
    );
  }
}
