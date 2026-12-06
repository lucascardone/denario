import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/accounts/account_detail_screen.dart';
import '../../features/accounts/accounts_screen.dart';
import '../../features/add_edit/add_edit_screen.dart';
import '../../features/add_edit/confirm_receipt_screen.dart';
import '../../features/categories/categories_screen.dart';
import '../../features/goals/goals_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/mago/mago_screen.dart';
import '../../features/reflection/reflection_screen.dart';
import '../../features/settings/claude_export_screen.dart';
import '../../features/settings/help_screen.dart';
import '../../features/settings/settings_screen.dart';

part 'app_router.g.dart';

abstract final class Routes {
  static const home = '/';
  static const addEdit = '/add';
  static const edit = '/edit/:id';
  static const confirm = '/confirm';
  static const inbox = '/inbox';
  static const budgets = '/budgets';
  static const categories = '/categories';
  static const stats = '/stats';
  static const settings = '/settings';
  static const accounts = '/accounts';
  static const accountDetail = '/accounts/:id';
  static const help = '/help';
  static const claude = '/claude';
  static const goals = '/goals';
  static const reflection = '/reflection';
  static const mago = '/mago';
}

@Riverpod(keepAlive: true)
GoRouter appRouter(Ref ref) {
  final router = GoRouter(
    initialLocation: Routes.home,
    routes: [
      GoRoute(
        path: Routes.home,
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: Routes.addEdit,
        builder: (context, state) => const AddEditScreen(),
      ),
      GoRoute(
        path: Routes.confirm,
        builder: (context, state) => const ConfirmReceiptScreen(),
      ),
      GoRoute(
        path: Routes.edit,
        redirect: (context, state) =>
            int.tryParse(state.pathParameters['id'] ?? '') == null
            ? Routes.home
            : null,
        builder: (context, state) =>
            AddEditScreen(txId: int.tryParse(state.pathParameters['id'] ?? '')),
      ),
      GoRoute(
        path: Routes.settings,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: Routes.help,
        builder: (context, state) => const HelpScreen(),
      ),
      GoRoute(
        path: Routes.claude,
        builder: (context, state) => const ClaudeExportScreen(),
      ),
      GoRoute(
        path: Routes.goals,
        builder: (context, state) => const GoalsScreen(),
      ),
      GoRoute(
        path: Routes.reflection,
        builder: (context, state) => const ReflectionScreen(),
      ),
      GoRoute(
        path: Routes.mago,
        builder: (context, state) => MagoScreen(
          month: magoMonthFrom(
            state.uri.queryParameters['month'],
            DateTime.now(),
          ),
        ),
      ),
      GoRoute(
        path: Routes.accounts,
        builder: (context, state) => const AccountsScreen(),
      ),
      GoRoute(
        path: Routes.accountDetail,
        redirect: (context, state) =>
            int.tryParse(state.pathParameters['id'] ?? '') == null
            ? Routes.accounts
            : null,
        builder: (context, state) => AccountDetailScreen(
          accountId: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: Routes.categories,
        builder: (context, state) => const CategoriesScreen(),
      ),
      // Placeholders until each milestone builds the real screen.
      for (final (path, title) in const [
        (Routes.inbox, 'Por confirmar'),
        (Routes.budgets, 'Presupuestos'),
        (Routes.stats, 'Estadísticas'),
      ])
        GoRoute(
          path: path,
          builder: (context, state) => _ComingSoonScreen(title: title),
        ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
}

class _ComingSoonScreen extends StatelessWidget {
  const _ComingSoonScreen({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: const Center(child: Text('Próximamente')),
    );
  }
}
