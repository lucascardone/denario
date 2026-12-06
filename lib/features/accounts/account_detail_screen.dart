import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/money.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../transactions/selection.dart';
import '../transactions/widgets/transaction_list.dart';
import 'accounts_screen.dart';
import 'investment_section.dart';

/// One wallet: its balance and its movements (transfers in and out too).
class AccountDetailScreen extends ConsumerWidget {
  const AccountDetailScreen({super.key, required this.accountId});

  final int accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    AccountBalance? balance;
    for (final b
        in ref.watch(allAccountBalancesProvider).value ??
            const <AccountBalance>[]) {
      if (b.account.id == accountId) balance = b;
    }
    final txs = ref.watch(accountTransactionsProvider(accountId)).value;
    final hidden = ref.watch(hiddenTxProvider);
    final selecting = ref.watch(selectionProvider).isNotEmpty;

    return SelectionScope(
      child: Scaffold(
        bottomNavigationBar: selecting ? const SelectionBar() : null,
        appBar: AppBar(
          title: Text(balance?.account.name ?? ''),
          actions: [
            if (balance != null)
              IconButton(
                tooltip: 'Editar billetera',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => editAccount(context, balance),
              ),
          ],
        ),
        body: balance == null
            ? const SizedBox.shrink()
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Card(
                    color: Color(balance.account.color).withValues(alpha: 0.15),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Row(
                        children: [
                          Icon(
                            accountTypeIcon(balance.account.type),
                            size: 36,
                            color: Color(balance.account.color),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Saldo',
                                  style: theme.textTheme.titleMedium,
                                ),
                                Text(
                                  formatMoney(
                                    balance.balanceCents,
                                    balance.account.currency,
                                  ),
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: balanceColor(
                                          context,
                                          balance.balanceCents,
                                        ),
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (balance.account.type == AccountType.investment)
                    InvestmentSection(
                      accountId: accountId,
                      currency: balance.account.currency,
                    ),
                  if (txs != null && txs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'Todavía no hay movimientos en esta billetera',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else if (txs != null)
                    ...groupedTransactionRows(
                      context,
                      txs,
                      DateTime.now(),
                      hidden: hidden,
                    ),
                ],
              ),
      ),
    );
  }
}
