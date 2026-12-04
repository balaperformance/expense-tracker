import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/date_utils.dart';
import '../../models/expense.dart';
import '../../models/tag_spending.dart';
import '../../providers/auth_provider.dart';
import '../../providers/expense_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/common/app_fields.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/state_views.dart';
import '../../widgets/common/surface_card.dart';
import '../../widgets/date_range_fields.dart';
import '../../widgets/transaction_tile.dart';
import '../expenses/expense_form_screen.dart';

/// One tag's expenses — opened from Home's Spending by tag on the month Home
/// shows, then for all time or for chosen dates (a day, or a range). Only
/// spending is listed and counted, so the month's total is the one on Home.
/// Tapping an expense opens it to edit or delete. The web app's
/// `TagExpensesPage`.
class TagExpensesScreen extends StatefulWidget {
  const TagExpensesScreen({
    super.key,
    required this.tagId,
    required this.tagName,
    required this.month,
  });

  final String tagId;
  final String tagName;

  /// The month Home shows: where the screen opens.
  final DateTime month;

  @override
  State<TagExpensesScreen> createState() => _TagExpensesScreenState();
}

class _TagExpensesScreenState extends State<TagExpensesScreen> {
  late TagPeriod _period = TagPeriod.month(widget.month);
  TagExpenses? _data;
  String? _error;
  bool _loading = true;

  /// Each read is numbered so a slow earlier one never overwrites a later.
  int _read = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final String? userId = context.read<AuthProvider>().userId;
    if (!mounted || userId == null) return;
    final int read = ++_read;
    setState(() => _loading = true);
    try {
      final TagExpenses data = await context.read<ExpenseProvider>().tagExpenses(
            userId: userId,
            tagId: widget.tagId,
            period: _period,
          );
      if (!mounted || read != _read) return;
      setState(() {
        _data = data;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || read != _read) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _choose(TagPeriod period) {
    setState(() => _period = period);
    _load();
  }

  Future<void> _open(Expense expense) async {
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => ExpenseFormScreen(expense: expense)),
    );
    if (changed == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String currency = context.watch<SettingsProvider>().currency;
    final TagExpenses? data = _data;
    final TagPeriodKind kind = _period.kind;

    return Scaffold(
      appBar: AppBar(title: Text('#${widget.tagName}')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.md,
            AppSpacing.page,
            AppSpacing.bottomListPaddingPage,
          ),
          children: <Widget>[
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: <Widget>[
                AppChoiceChip(
                  label: TagPeriod.month(widget.month).label,
                  icon: Icons.calendar_month_outlined,
                  selected: kind == TagPeriodKind.month,
                  onSelected: () => _choose(TagPeriod.month(widget.month)),
                ),
                AppChoiceChip(
                  label: 'All time',
                  icon: Icons.all_inclusive_rounded,
                  selected: kind == TagPeriodKind.all,
                  onSelected: () => _choose(const TagPeriod.all()),
                ),
                AppChoiceChip(
                  label: 'Dates',
                  icon: Icons.date_range_outlined,
                  selected: kind == TagPeriodKind.dates,
                  // A particular day to start with — today — widened from
                  // the From and To fields.
                  onSelected: () {
                    if (kind == TagPeriodKind.dates) return;
                    final DateTime today = AppDateUtils.today();
                    _choose(TagPeriod.dates(today, today));
                  },
                ),
              ],
            ),
            if (kind == TagPeriodKind.dates) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              SurfaceCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: DateRangeFields(
                  from: _period.from,
                  to: _period.to,
                  onChanged: (DateTime? from, DateTime? to) => _choose(TagPeriod.dates(from, to)),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.section),
            if (_error != null && data == null)
              ErrorView(message: _error!, onRetry: _load)
            else if (data == null)
              // Plain blocks: a list skeleton is a list itself and cannot sit
              // inside this one.
              const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Skeleton(height: 96, radius: AppSpacing.radiusLg),
                  SizedBox(height: AppSpacing.section),
                  Skeleton(height: 56, radius: AppSpacing.radiusMd),
                  SizedBox(height: AppSpacing.sm),
                  Skeleton(height: 56, radius: AppSpacing.radiusMd),
                  SizedBox(height: AppSpacing.sm),
                  Skeleton(height: 56, radius: AppSpacing.radiusMd),
                ],
              )
            else ...<Widget>[
              AnimatedOpacity(
                opacity: _loading ? 0.6 : 1,
                duration: const Duration(milliseconds: 150),
                child: SurfaceCard(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'SPENT · ${_period.label.toUpperCase()}',
                        style: AppTypography.eyebrow(theme.textTheme),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      MoneyText(data.total, currency: currency, style: theme.textTheme.headlineMedium),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '${data.count} ${data.count == 1 ? 'expense' : 'expenses'} tagged #${widget.tagName}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.section),
              if (data.expenses.isEmpty)
                SurfaceCard(
                  child: EmptyState(
                    compact: true,
                    icon: Icons.tag_rounded,
                    title: 'No #${widget.tagName} expenses',
                    message: 'Nothing tagged #${widget.tagName} was spent in '
                        '${_period.label}. Pick another period.',
                  ),
                )
              else
                CardList(
                  children: <Widget>[
                    for (final Expense expense in data.expenses)
                      ExpenseTile(
                        expense: expense,
                        currency: currency,
                        onTap: () => _open(expense),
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
