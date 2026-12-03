import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/date_utils.dart';
import '../../core/utils/formatters.dart';
import '../../models/expense.dart';
import '../../models/expense_group.dart';
import '../../providers/auth_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../providers/expense_group_provider.dart';
import '../../providers/expense_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/schema_capabilities.dart';
import '../../widgets/common/app_buttons.dart';
import '../../widgets/common/app_feedback.dart';
import '../../widgets/common/app_fields.dart';
import '../../widgets/common/app_sheet.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/state_views.dart';
import '../../widgets/common/surface_card.dart';
import '../../widgets/transaction_tile.dart';
import '../expenses/expense_form_screen.dart';

const String _migrationMessage =
    'Expense groups need ui/supabase/026_expense_groups.sql. Run it in the '
    'Supabase SQL editor, then open this screen again. Everything else works '
    'as before.';

/// Asks first, then deletes the group only: its expenses stay, ungrouped.
/// Resolves true once deleted.
Future<bool> confirmDeleteGroup(
  BuildContext context,
  ExpenseGroup group,
  int count,
) async {
  final ({String title, String message, String confirmLabel}) prompt =
      ExpenseGroup.deletePrompt(group.name, count);
  final bool confirmed = await AppFeedback.confirm(
    context,
    title: prompt.title,
    message: prompt.message,
    confirmLabel: prompt.confirmLabel,
  );
  if (!confirmed || !context.mounted) return false;
  final String? userId = context.read<AuthProvider>().userId;
  if (userId == null) return false;
  final ExpenseGroupProvider groups = context.read<ExpenseGroupProvider>();
  final bool ok = await groups.delete(userId: userId, id: group.id);
  if (!context.mounted) return ok;
  if (!ok) {
    AppFeedback.error(context, groups.errorMessage ?? 'Could not delete the group.');
    return false;
  }
  // The expenses lost their group: the lists that show it re-read.
  context.read<ExpenseProvider>().tagsChanged();
  AppFeedback.success(
    context,
    count == 0
        ? 'Group deleted'
        : 'Group deleted · ${ExpenseGroup.countText(count)} kept',
  );
  return true;
}

/// Every expense group — a trip, an event — with what was spent in it.
class ExpenseGroupsScreen extends StatefulWidget {
  const ExpenseGroupsScreen({super.key});

  @override
  State<ExpenseGroupsScreen> createState() => _ExpenseGroupsScreenState();
}

class _ExpenseGroupsScreenState extends State<ExpenseGroupsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool force = true}) async {
    final String? userId = context.read<AuthProvider>().userId;
    if (!mounted || userId == null) return;
    await context.read<ExpenseGroupProvider>().load(userId: userId, force: force);
  }

  Future<void> _edit(ExpenseGroup? group) => showAppSheet<bool>(
        context: context,
        builder: (_) => ExpenseGroupEditorSheet(group: group),
      );

  @override
  Widget build(BuildContext context) {
    final ExpenseGroupProvider provider = context.watch<ExpenseGroupProvider>();
    return Scaffold(
      appBar: AppBar(title: const Text('Expense groups')),
      floatingActionButton: SchemaCapabilities.expenseGroups
          ? FloatingActionButton.extended(
              onPressed: () => _edit(null),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New group'),
            )
          : null,
      body: _body(context, provider),
    );
  }

  Widget _body(BuildContext context, ExpenseGroupProvider provider) {
    if (!SchemaCapabilities.expenseGroups) {
      return const ScrollableCentered(
        child: EmptyState(
          icon: Icons.storage_outlined,
          title: 'One migration away',
          message: _migrationMessage,
        ),
      );
    }
    if (provider.isInitialLoad || provider.isIdle) {
      return const ListSkeleton(rows: 5);
    }
    if (provider.hasError && provider.summaries.isEmpty) {
      return ScrollableCentered(
        child: ErrorView(message: provider.errorMessage!, onRetry: _load),
      );
    }
    if (provider.summaries.isEmpty) {
      return ScrollableCentered(
        child: EmptyState(
          icon: Icons.folder_outlined,
          title: 'No groups yet',
          message: 'Group the expenses of a trip or an event — “Ooty Trip”, '
              '“Diwali” — to see what it cost. Make one here, or right from '
              'Add expense.',
          actionLabel: 'New group',
          onAction: () => _edit(null),
        ),
      );
    }

    final ThemeData theme = Theme.of(context);
    final String currency = context.watch<SettingsProvider>().currency;
    return RefreshIndicator(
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
          SectionHeader(title: 'Groups', caption: '${provider.summaries.length}'),
          CardList(
            dividerIndent: AppSpacing.avatarSm + AppSpacing.md + AppSpacing.md,
            children: <Widget>[
              for (final GroupSummary summary in provider.summaries)
                AppListRow(
                  leading: IconWell(
                    icon: Icons.folder_outlined,
                    tone: theme.colorScheme.primary,
                    size: AppSpacing.avatarSm,
                  ),
                  title: summary.group.name,
                  subtitle: summary.line,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          ExpenseGroupDetailScreen(groupId: summary.group.id),
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      MoneyText(
                        summary.total,
                        currency: currency,
                        compact: true,
                        style: theme.textTheme.titleSmall,
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'More',
                        icon: Icon(
                          Icons.more_vert_rounded,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        onSelected: (String choice) {
                          if (choice == 'edit') {
                            _edit(summary.group);
                          } else {
                            confirmDeleteGroup(context, summary.group, summary.count);
                          }
                        },
                        itemBuilder: (_) => const <PopupMenuEntry<String>>[
                          PopupMenuItem<String>(value: 'edit', child: Text('Edit group')),
                          PopupMenuItem<String>(value: 'delete', child: Text('Delete group')),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const AppNotice(
            message: 'Deleting a group never deletes its expenses: they stay '
                'in your expenses, just without a group.',
          ),
        ],
      ),
    );
  }
}

/// One group's figures and its expenses, newest first.
class ExpenseGroupDetailScreen extends StatefulWidget {
  const ExpenseGroupDetailScreen({super.key, required this.groupId});

  final String groupId;

  @override
  State<ExpenseGroupDetailScreen> createState() =>
      _ExpenseGroupDetailScreenState();
}

class _ExpenseGroupDetailScreenState extends State<ExpenseGroupDetailScreen> {
  GroupDetail? _detail;
  bool _loading = true;
  bool _missing = false;
  String? _error;
  String? _removing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final String? userId = context.read<AuthProvider>().userId;
    if (!mounted || userId == null) return;
    try {
      final GroupDetail? detail = await context
          .read<ExpenseGroupProvider>()
          .detail(userId: userId, groupId: widget.groupId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _missing = detail == null;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  /// Something was written: this screen, the groups list and the other
  /// screens that show expenses re-read.
  void _changed() {
    context.read<ExpenseProvider>().tagsChanged();
    context.read<DashboardProvider>().invalidate();
    context.read<ExpenseGroupProvider>().invalidate();
    _load();
  }

  Future<void> _addExpense(ExpenseGroup group) async {
    final bool? saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ExpenseFormScreen(initialGroupId: group.id),
      ),
    );
    if (saved == true && mounted) _changed();
  }

  Future<void> _openExpense(Expense expense) async {
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => ExpenseFormScreen(expense: expense)),
    );
    if (changed == true && mounted) _changed();
  }

  Future<void> _removeFromGroup(ExpenseGroup group, Expense expense) async {
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    setState(() => _removing = expense.id);
    final ExpenseGroupProvider groups = context.read<ExpenseGroupProvider>();
    final bool ok = await groups.setExpenseGroup(
      userId: userId,
      expenseId: expense.id,
      groupId: null,
    );
    if (!mounted) return;
    setState(() => _removing = null);
    if (!ok) {
      AppFeedback.error(context, groups.errorMessage ?? 'Could not remove it from the group.');
      return;
    }
    AppFeedback.success(context, 'Removed from ${group.name} · the expense is kept');
    _changed();
  }

  Future<void> _edit(ExpenseGroup group) async {
    final bool? saved = await showAppSheet<bool>(
      context: context,
      builder: (_) => ExpenseGroupEditorSheet(group: group),
    );
    if (saved == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final GroupDetail? detail = _detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(detail?.group.name ?? 'Expense group'),
        actions: <Widget>[
          if (detail != null)
            IconButton(
              tooltip: 'Edit group',
              onPressed: () => _edit(detail.group),
              icon: const Icon(Icons.edit_outlined),
            ),
        ],
      ),
      floatingActionButton: detail == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _addExpense(detail.group),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add expense'),
            ),
      body: _body(context, detail),
    );
  }

  Widget _body(BuildContext context, GroupDetail? detail) {
    if (_loading) return const ListSkeleton(rows: 5);
    if (_error != null) {
      return ScrollableCentered(child: ErrorView(message: _error!, onRetry: _load));
    }
    if (_missing || detail == null) {
      return const ScrollableCentered(
        child: EmptyState(
          icon: Icons.folder_off_outlined,
          title: 'Group not found',
          message: 'It may have been deleted. Its expenses are still in your expenses.',
        ),
      );
    }

    final ThemeData theme = Theme.of(context);
    final String currency = context.watch<SettingsProvider>().currency;
    final GroupSummary summary = detail.summary;
    final ExpenseGroup group = detail.group;
    return RefreshIndicator(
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
          SurfaceCard(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('SPENT IN THIS GROUP', style: AppTypography.eyebrow(theme.textTheme)),
                const SizedBox(height: AppSpacing.xs),
                MoneyText(
                  summary.total,
                  currency: currency,
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(summary.line, style: theme.textTheme.bodySmall),
                if (summary.notSpendingCount > 0) ...<Widget>[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '${summary.notSpendingCount == 1 ? '1 expense is' : '${summary.notSpendingCount} expenses are'} '
                    'for someone else, so not counted as your spending.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (group.note != null) ...<Widget>[
                  const SizedBox(height: AppSpacing.sm),
                  Text(group.note!, style: theme.textTheme.bodyMedium),
                ],
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: <Widget>[
                    AppButton(
                      label: 'Add expense',
                      icon: Icons.add_rounded,
                      size: AppButtonSize.small,
                      onPressed: () => _addExpense(group),
                    ),
                    AppButton(
                      label: 'Delete group',
                      icon: Icons.delete_outline_rounded,
                      size: AppButtonSize.small,
                      variant: AppButtonVariant.tonal,
                      onPressed: () async {
                        final bool deleted =
                            await confirmDeleteGroup(context, group, summary.count);
                        if (deleted && context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.section),
          SectionHeader(title: 'Expenses', caption: '${detail.expenses.length}'),
          if (detail.expenses.isEmpty)
            SurfaceCard(
              child: EmptyState(
                compact: true,
                icon: Icons.receipt_long_outlined,
                title: 'Nothing in this group yet',
                message: 'Add an expense here, or pick this group when you add '
                    'or edit one.',
                actionLabel: 'Add expense',
                onAction: () => _addExpense(group),
              ),
            )
          else
            CardList(
              children: <Widget>[
                for (final Expense expense in detail.expenses)
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: ExpenseTile(
                          expense: expense,
                          currency: currency,
                          onTap: () => _openExpense(expense),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove from ${group.name}',
                        visualDensity: VisualDensity.compact,
                        color: theme.colorScheme.onSurfaceVariant,
                        onPressed: _removing != null
                            ? null
                            : () => _removeFromGroup(group, expense),
                        icon: const Icon(Icons.close_rounded, size: AppSpacing.iconMd),
                      ),
                    ],
                  ),
              ],
            ),
          const SizedBox(height: AppSpacing.md),
          const AppNotice(
            message: 'Tap an expense to edit or delete it. ✕ only takes it out '
                'of the group — the expense is kept.',
          ),
        ],
      ),
    );
  }
}

/// Name, an optional note and optional dates — for a new group or an
/// existing one. Pops true once saved.
class ExpenseGroupEditorSheet extends StatefulWidget {
  const ExpenseGroupEditorSheet({super.key, this.group});

  final ExpenseGroup? group;

  @override
  State<ExpenseGroupEditorSheet> createState() => _ExpenseGroupEditorSheetState();
}

class _ExpenseGroupEditorSheetState extends State<ExpenseGroupEditorSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.group?.name ?? '');
  late final TextEditingController _note =
      TextEditingController(text: widget.group?.note ?? '');
  late DateTime? _start = widget.group?.startDate;
  late DateTime? _end = widget.group?.endDate;
  bool _saving = false;
  String? _nameError;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ExpenseGroupProvider groups = context.read<ExpenseGroupProvider>();
    final String? nameProblem = ExpenseGroup.nameProblem(
      _name.text,
      groups.groups,
      exceptId: widget.group?.id,
    );
    final String? datesProblem = ExpenseGroup.datesProblem(_start, _end);
    setState(() {
      _nameError = nameProblem;
      _error = datesProblem;
    });
    if (nameProblem != null || datesProblem != null) return;
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    setState(() => _saving = true);
    final ExpenseGroup? saved = await groups.save(
      userId: userId,
      id: widget.group?.id,
      name: _name.text,
      note: _note.text,
      startDate: _start,
      endDate: _end,
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() {
        _saving = false;
        _error = groups.errorMessage ?? 'Could not save the group.';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  Future<DateTime?> _pick(DateTime? initial) async {
    final DateTime now = AppDateUtils.today();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5, 12, 31),
    );
    return picked == null ? null : DateTime(picked.year, picked.month, picked.day);
  }

  @override
  Widget build(BuildContext context) {
    return AppSheet(
      title: widget.group == null ? 'New group' : 'Edit group',
      subtitle: 'A trip, an event — anything worth totting up',
      footer: AppButton.submit(
        label: widget.group == null ? 'Create group' : 'Save changes',
        busy: _saving,
        busyLabel: 'Saving…',
        onPressed: _saving ? null : _save,
      ),
      children: <Widget>[
        const FieldLabel('Name', isRequired: true),
        TextField(
          controller: _name,
          autofocus: widget.group == null,
          enabled: !_saving,
          textCapitalization: TextCapitalization.words,
          maxLength: ExpenseGroup.maxNameLength,
          decoration: InputDecoration(
            hintText: 'Ooty Trip, Diwali…',
            prefixIcon: const Icon(Icons.folder_outlined, size: AppSpacing.iconMd),
            errorText: _nameError,
            counterText: '',
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const FieldLabel('Dates', hint: 'Optional'),
        Row(
          children: <Widget>[
            Expanded(
              child: _DateTile(
                label: 'From',
                date: _start,
                enabled: !_saving,
                onPick: () async {
                  final DateTime? picked = await _pick(_start);
                  if (picked != null && mounted) setState(() => _start = picked);
                },
                onClear: () => setState(() => _start = null),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _DateTile(
                label: 'To',
                date: _end,
                enabled: !_saving,
                onPick: () async {
                  final DateTime? picked = await _pick(_end ?? _start);
                  if (picked != null && mounted) setState(() => _end = picked);
                },
                onClear: () => setState(() => _end = null),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        const FieldLabel('Note', hint: 'Optional'),
        TextField(
          controller: _note,
          enabled: !_saving,
          maxLines: 2,
          maxLength: ExpenseGroup.maxNoteLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Who went, what it was for…',
            prefixIcon: Icon(Icons.notes_rounded, size: AppSpacing.iconMd),
            counterText: '',
          ),
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          InlineError(message: _error!),
        ],
      ],
    );
  }
}

/// A date that can be left out: tap to pick, ✕ to clear.
class _DateTile extends StatelessWidget {
  const _DateTile({
    required this.label,
    required this.date,
    required this.enabled,
    required this.onPick,
    required this.onClear,
  });

  final String label;
  final DateTime? date;
  final bool enabled;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DateTime? value = date;
    return InkWell(
      onTap: enabled ? onPick : null,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: InputDecorator(
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.calendar_today_outlined, size: AppSpacing.iconMd),
          suffixIcon: value == null
              ? null
              : IconButton(
                  tooltip: 'Clear $label',
                  onPressed: enabled ? onClear : null,
                  icon: const Icon(Icons.close_rounded, size: AppSpacing.iconSm),
                ),
        ),
        child: Text(
          value == null ? label : Formatters.dayMonthYear(value),
          style: value == null
              ? theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)
              : theme.textTheme.bodyLarge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
