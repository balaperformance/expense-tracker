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
import '../../models/ledger_entry.dart';

/// Savings, on their own — the web app's Savings page.
///
/// What the savings accounts hold (left out of the total balance, migration
/// 027), and what was put aside in a month: money moved into a savings
/// account, and expenses in the "Savings" category (left out of every
/// spending figure).
class SavingsScreen extends StatefulWidget {
  const SavingsScreen({super.key, this.month});

  /// The month to open on; this month when null.
  final DateTime? month;

  @override
  State<SavingsScreen> createState() => _SavingsScreenState();
}

class _SavingsScreenState extends State<SavingsScreen> {
  late DateTime _month = _firstOf(widget.month ?? DateTime.now());

  /// The month's transfers into and out of the savings accounts; null while
  /// they are read (or when they could not be).
  ({
    List<LedgerEntry> movedIn,
    List<LedgerEntry> movedOut,
    double inTotal,
    double outTotal,
  })? _moves;
  DateTime? _movesMonth;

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
    await _loadMoves(userId);
  }

  /// Reads the month's transfers into and out of savings (the accounts must
  /// be loaded, to know which are savings accounts).
  Future<void> _loadMoves(String userId) async {
    final DateTime month = _month;
    try {
      final moves = await context
          .read<BankAccountProvider>()
          .savingsMovesFor(userId: userId, month: month);
      if (!mounted || month != _month) return;
      setState(() {
        _moves = moves;
        _movesMonth = month;
      });
    } catch (_) {
      if (!mounted || month != _month) return;
      setState(() {
        _moves = null;
        _movesMonth = month;
      });
    }
  }

  Future<void> _loadMonth(String userId, {bool force = false}) =>
      context.read<CategorySpendingProvider>().load(
            userId: userId,
            month: _month,
            categories: context.read<CategoryProvider>().categories,
            force: force,
          );

  void _show(DateTime month) {
    setState(() {
      _month = _firstOf(month);
      _moves = null;
    });
    final String? userId = context.read<AuthProvider>().userId;
    if (userId != null) {
      _loadMonth(userId);
      _loadMoves(userId);
    }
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
    final moves = _movesMonth == _month ? _moves : null;
    final List<LedgerEntry> movedIn = moves?.movedIn ?? const <LedgerEntry>[];
    final double movedInTotal = moves?.inTotal ?? 0;
    final double movedOutTotal = moves?.outTotal ?? 0;
    final Map<String, String> accountNames = <String, String>{
      for (final BankAccount a in accounts.accounts) a.id: a.nickname,
    };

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
                      ((spending.savingsTotal * 100).round() + (movedInTotal * 100).round()) / 100,
                      currency: currency,
                      fit: true,
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      'Moved into savings accounts, and expenses in the Savings '
                      'category — not counted as spending.',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (movedOutTotal > 0) ...<Widget>[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Taken out: ${Formatters.currency(movedOutTotal, currencyCode: currency)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (spending.savings.isEmpty && movedIn.isEmpty)
                EmptyState(
                  icon: Icons.savings_outlined,
                  title: 'Nothing put into savings in $monthLabel',
                  message: 'Transfers into a savings account and expenses filed '
                      'under a "Savings" category show here.',
                )
              else
                CardList(
                  children: <Widget>[
                    for (final LedgerEntry m in movedIn)
                      ListTile(
                        leading: const Icon(Icons.savings_outlined),
                        title: Text(
                          'Into ${accountNames[m.accountId] ?? 'savings'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${Formatters.dayMonth(m.txnDate)} · '
                          '${m.counterpartyAccountId == null ? 'from outside' : 'from ${accountNames[m.counterpartyAccountId] ?? 'an account'}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: MoneyText(
                          m.amount,
                          currency: currency,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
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
