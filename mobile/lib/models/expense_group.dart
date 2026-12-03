import '../core/utils/date_utils.dart';
import '../core/utils/formatters.dart';

/// Row of `public.expense_groups` (migration 026, shared with the web app): a
/// named group of expenses — "Ooty Trip", "Diwali".
///
/// A group is a label on expenses, not money: its total is its expenses'
/// spending under the app's spending rules ([personalSpending] with the
/// excluded ids), so a dinner paid for a friend on the trip is listed in the
/// group but owed back, not spent. Deleting a group ungroups its expenses
/// (the database's ON DELETE SET NULL) and never deletes one. A port of the
/// web app's `domain/expenseGroups.ts`; both are held to the same fixture.
class ExpenseGroup {
  const ExpenseGroup({
    required this.id,
    required this.userId,
    required this.name,
    this.note,
    this.startDate,
    this.endDate,
    this.createdAt,
  });

  final String id;
  final String userId;
  final String name;
  final String? note;

  /// Optional: when the trip or event ran.
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? createdAt;

  factory ExpenseGroup.fromMap(Map<String, dynamic> map) => ExpenseGroup(
        id: map['id'] as String,
        userId: map['user_id'] as String,
        name: (map['name'] as String?) ?? 'Group',
        note: map['note'] as String?,
        startDate: map['start_date'] == null
            ? null
            : AppDateUtils.parseDate(map['start_date'] as String),
        endDate: map['end_date'] == null
            ? null
            : AppDateUtils.parseDate(map['end_date'] as String),
        createdAt: map['created_at'] == null
            ? null
            : DateTime.parse(map['created_at'] as String),
      );

  static const int maxNameLength = 60;
  static const int maxNoteLength = 500;

  /// "  ooty   Trip " → "ooty Trip": trimmed, single spaces — the form the
  /// database requires.
  static String normaliseName(String raw) =>
      raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _key(String name) => normaliseName(name).toLowerCase();

  /// The group called [name], ignoring case and spacing — names are unique
  /// per user that way.
  static ExpenseGroup? findByName(List<ExpenseGroup> groups, String name) {
    final String key = _key(name);
    if (key.isEmpty) return null;
    for (final ExpenseGroup g in groups) {
      if (_key(g.name) == key) return g;
    }
    return null;
  }

  /// Why [name] cannot name a group (other than [exceptId]); null when it can.
  static String? nameProblem(
    String name,
    List<ExpenseGroup> groups, {
    String? exceptId,
  }) {
    final String clean = normaliseName(name);
    if (clean.isEmpty) return 'Enter a name for the group.';
    if (clean.length > maxNameLength) {
      return 'Keep the name to $maxNameLength characters.';
    }
    final ExpenseGroup? same = findByName(groups, clean);
    if (same != null && same.id != exceptId) {
      return 'There is already a group called “${same.name}”.';
    }
    return null;
  }

  /// Why the dates cannot be saved; null when they can (both are optional).
  static String? datesProblem(DateTime? start, DateTime? end) =>
      start != null && end != null && end.isBefore(start)
          ? 'The end date is before the start date.'
          : null;

  /// "3 expenses"
  static String countText(int n) => '$n ${n == 1 ? 'expense' : 'expenses'}';

  /// The confirmation for deleting a group: its expenses stay, ungrouped.
  static ({String title, String message, String confirmLabel}) deletePrompt(
    String name,
    int count,
  ) =>
      (
        title: 'Delete “$name”?',
        message: count == 0
            ? 'The group has no expenses. Only the group is removed.'
            : 'Its ${countText(count)} ${count == 1 ? 'is' : 'are'} kept — '
                '${count == 1 ? 'it stays' : 'they stay'} in your expenses, '
                'just without a group. No expense is deleted.',
        confirmLabel: 'Delete group',
      );
}

/// What a group's figures need of each expense in it.
class GroupedExpense {
  const GroupedExpense({
    required this.id,
    required this.amount,
    required this.expenseDate,
    this.isPersonal = true,
    this.expenseGroupId,
  });

  final String id;
  final double amount;
  final DateTime expenseDate;
  final bool isPersonal;
  final String? expenseGroupId;

  factory GroupedExpense.fromMap(Map<String, dynamic> map) => GroupedExpense(
        id: map['id'] as String,
        amount: (map['amount'] as num?)?.toDouble() ?? 0,
        expenseDate: AppDateUtils.parseDate(map['expense_date'] as String),
        // Only an explicit false is someone else's: rows read before
        // migration 019 have no such column.
        isPersonal: map['is_personal'] != false,
        expenseGroupId: map['expense_group_id'] as String?,
      );
}

/// One group's figures.
class GroupSummary {
  const GroupSummary({
    required this.group,
    required this.total,
    required this.count,
    required this.notSpendingCount,
    this.firstDate,
    this.lastDate,
  });

  final ExpenseGroup group;

  /// Its expenses' spending, under the app's spending rules.
  final double total;

  /// Every expense in it, spending or not.
  final int count;

  /// Of [count], those that are not spending (paid for someone, someone
  /// else's money).
  final int notSpendingCount;

  /// The first and last expense dates; null with no expenses.
  final DateTime? firstDate;
  final DateTime? lastDate;

  /// "12 Oct – 15 Oct 2026" from the group's own dates, else from its
  /// expenses; null when neither says.
  String? get dateLabel {
    final DateTime? start =
        group.startDate ?? (group.endDate != null ? null : firstDate);
    final DateTime? end =
        group.endDate ?? (group.startDate != null ? null : lastDate);
    if (start != null && end != null) {
      if (start == end) return Formatters.dayMonthYear(start);
      final String from = start.year == end.year
          ? Formatters.dayMonth(start)
          : Formatters.dayMonthYear(start);
      return '$from – ${Formatters.dayMonthYear(end)}';
    }
    if (start != null) return 'From ${Formatters.dayMonthYear(start)}';
    if (end != null) return 'Until ${Formatters.dayMonthYear(end)}';
    return null;
  }

  /// "3 expenses · 12 Oct – 15 Oct 2026"
  String get line => <String?>[ExpenseGroup.countText(count), dateLabel]
      .whereType<String>()
      .join(' · ');
}

/// One group's figures from [expenses] (its own). [excludedIds]: the expenses
/// that are not spending.
GroupSummary summariseGroup(
  ExpenseGroup group,
  List<GroupedExpense> expenses,
  Set<String> excludedIds,
) {
  int cents = 0;
  int spending = 0;
  DateTime? first;
  DateTime? last;
  for (final GroupedExpense e in expenses) {
    if (e.isPersonal && !excludedIds.contains(e.id)) {
      cents += (e.amount * 100).round();
      spending++;
    }
    if (first == null || e.expenseDate.isBefore(first)) first = e.expenseDate;
    if (last == null || e.expenseDate.isAfter(last)) last = e.expenseDate;
  }
  return GroupSummary(
    group: group,
    total: cents / 100,
    count: expenses.length,
    notSpendingCount: expenses.length - spending,
    firstDate: first,
    lastDate: last,
  );
}

/// Every group's figures, the most recent first: by the group's own end or
/// start date, else its latest expense, else when it was made; then by name.
/// A group without expenses is listed with nothing in it.
List<GroupSummary> summariseGroups(
  List<ExpenseGroup> groups,
  List<GroupedExpense> expenses,
  Set<String> excludedIds,
) {
  final Map<String, List<GroupedExpense>> byGroup =
      <String, List<GroupedExpense>>{};
  for (final GroupedExpense e in expenses) {
    final String? id = e.expenseGroupId;
    if (id == null) continue;
    (byGroup[id] ??= <GroupedExpense>[]).add(e);
  }
  String recency(GroupSummary s) {
    final DateTime? day = s.group.endDate ?? s.group.startDate ?? s.lastDate;
    if (day != null) return AppDateUtils.toDateString(day);
    final DateTime? made = s.group.createdAt;
    return made == null ? '' : made.toUtc().toIso8601String().substring(0, 10);
  }

  final List<GroupSummary> summaries = <GroupSummary>[
    for (final ExpenseGroup g in groups)
      summariseGroup(g, byGroup[g.id] ?? const <GroupedExpense>[], excludedIds),
  ];
  summaries.sort((GroupSummary a, GroupSummary b) {
    final int byRecency = recency(b).compareTo(recency(a));
    if (byRecency != 0) return byRecency;
    return a.group.name.toLowerCase().compareTo(b.group.name.toLowerCase());
  });
  return summaries;
}
