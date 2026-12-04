import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/formatters.dart';
import '../../models/analytics.dart';
import '../../models/bank_account.dart';
import '../../models/expense.dart';
import '../../providers/auth_provider.dart';
import '../../providers/bank_account_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/category_spending_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/schema_capabilities.dart';
import '../../widgets/category_avatar.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/state_views.dart';
import '../../widgets/common/surface_card.dart';
import '../../widgets/month_picker.dart';
import '../../widgets/transaction_tile.dart';
import '../expenses/expense_form_screen.dart';
import 'account_statement_screen.dart';

/// Savings, on their own — the web app's Savings page.
///
/// What the savings accounts hold (left out of the total balance, migration
/// 027), and what was put aside in a month under the "Savings" category (left
/// out of every spending figure).
class SavingsScreen extends StatefulWidget {
  const SavingsScreen({super.key, this.month});

  /// The month to open on; this month when null.
  final DateTime? month;

  @override
  State<SavingsScreen> createState() => _SavingsScreenState();
}

class _SavingsScreenState extends State<SavingsScreen> {
  late DateTime _month = _firstOf(widget.month ?? DateTime.now());

  static DateTime _firstOf(DateTime d) => DateTime(d.year, d.month, 1);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    await Future.wait(<Future<void>>[
      context.read<BankAccountProvider>().load(userId: userId, force: force),
      _loadMonth(userId, force: force),
    ]);
  }

  Future<void> _loadMonth(String userId, {bool force = false}) =>
      context.read<CategorySpendingProvider>().load(
            userId: userId,
            month: _month,
            categories: context.read<CategoryProvider>().categories,
            force: force,
          );

  void _show(DateTime month) {
    setState(() => _month = _firstOf(month));
    final String? userId = context.read<AuthProvider>().userId;
    if (userId != null) _loadMonth(userId);
  }

  Future<void> _openAccount(BankAccount account) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountStatementScreen(account: account),
      ),
    );
    if (mounted) await _load(force: true);
  }

  Future<void> _edit(Expense expense) async {
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => ExpenseFormScreen(expense: expense)),
    );
    if (changed == true && mounted) {
      context.read<CategorySpendingProvider>().invalidate();
      await _load(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final BankAccountProvider accounts = context.watch<BankAccountProvider>();
    final CategorySpendingProvider spendingProvider =
        context.watch<CategorySpendingProvider>();
    final String currency = context.watch<SettingsProvider>().currency;
    final ThemeData theme = Theme.of(context);
    final List<BankAccountBalance> savingsAccounts = accounts.balances
        .where((BankAccountBalance b) => b.account.isSavings)
        .toList();
    final CategoryMonthSpending? spending = spendingProvider.spendingFor(_month);
    final String monthLabel = Formatters.monthYear(_month);

    return Scaffold(
      appBar: AppBar(title: const Text('Savings')),
      body: RefreshIndicator(
        onRefresh: () => _load(force: true),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.sm,
            AppSpacing.page,
            AppSpacing.xxxl,
          ),
          children: <Widget>[
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text('In savings accounts', style: theme.textTheme.labelMedium),
                  const SizedBox(height: AppSpacing.xxs),
                  MoneyText(
                    accounts.savingsBalance,
                    currency: currency,
                    fit: true,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    'Not part of your total balance.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (!SchemaCapabilities.savingsAccounts)
              const AppNotice(
                icon: Icons.savings_outlined,
                message: 'Savings accounts need supabase/027_savings.sql. '
                    'Savings expenses below work without it.',
              )
            else if (savingsAccounts.isEmpty)
              const AppNotice(
                icon: Icons.savings_outlined,
                message: 'No savings accounts yet. Edit an account and turn on '
                    '"Savings account" to keep its balance out of your total.',
              )
            else
              CardList(
                children: <Widget>[
                  for (final BankAccountBalance b in savingsAccounts)
                    ListTile(
                      leading: AccountAvatar(account: b.account, size: 40),
                      title: Text(
                        b.account.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        b.account.bankLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: MoneyText(
                        b.currentBalance,
                        currency: currency,
                        style: theme.textTheme.titleMedium,
                      ),
                      onTap: () => _openAccount(b.account),
                    ),
                ],
              ),
            const SizedBox(height: AppSpacing.section),
            const SectionHeader(title: 'Put into savings'),
            MonthSwitcher(
              month: _month,
              onChanged: _show,
              earliest: () async => spendingProvider.earliest,
            ),
            const SizedBox(height: AppSpacing.md),
            if (spending == null)
              spendingProvider.hasError
                  ? ErrorView(
                      message: spendingProvider.errorMessage ??
                          'Could not load savings.',
                      onRetry: () => _load(force: true),
                    )
                  : const SizedBox(height: 200, child: ListSkeleton(rows: 3))
            else ...<Widget>[
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text('Saved in $monthLabel', style: theme.textTheme.labelMedium),
                    const SizedBox(height: AppSpacing.xxs),
                    MoneyText(
                      spending.savingsTotal,
                      currency: currency,
                      fit: true,
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      'Expenses in the Savings category — not counted as spending.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (spending.savings.isEmpty)
                EmptyState(
                  icon: Icons.savings_outlined,
                  title: 'Nothing put into savings in $monthLabel',
                  message: 'Expenses filed under a "Savings" category show here.',
                )
              else
                CardList(
                  children: <Widget>[
                    for (final Expense e in spending.savings)
                      ExpenseTile(
                        expense: e,
                        currency: currency,
                        onTap: () => _edit(e),
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
