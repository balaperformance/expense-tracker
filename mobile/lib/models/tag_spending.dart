import '../core/utils/formatters.dart';
import 'analytics.dart';
import 'expense.dart';
import 'tag.dart';

/// One tag's spending in a month, for Home.
class TagSpend {
  const TagSpend({
    required this.tagId,
    required this.name,
    required this.total,
    required this.count,
    required this.share,
  });

  final String tagId;
  final String name;
  final double total;

  /// How many of the month's expenses carry it.
  final int count;

  /// Share of the month's spending. Tags overlap, so shares can add up to
  /// more than 100%.
  final double share;
}

/// A month's spending by tag, highest first (a tie by name, ignoring case).
///
/// Built from the month's personal spending only ([personalSpending]), so it
/// follows the same rules as every other spending figure. Only tags on at
/// least one of [expenses] appear; untagged spending is not a tag. [links] is
/// expense id → tag ids; a tag no longer in [tags] is left out. A port of the
/// web app's `domain/tagSpending.ts`; both are held to the same fixture.
List<TagSpend> tagSpending(
  List<({String id, double amount})> expenses,
  Map<String, List<String>> links,
  List<Tag> tags,
) {
  final Map<String, String> names = <String, String>{
    for (final Tag t in tags) t.id: t.name,
  };
  int totalCents = 0;
  final Map<String, ({int cents, int count})> groups =
      <String, ({int cents, int count})>{};
  for (final ({String id, double amount}) e in expenses) {
    final int cents = (e.amount * 100).round();
    totalCents += cents;
    for (final String tagId in (links[e.id] ?? const <String>[]).toSet()) {
      if (!names.containsKey(tagId)) continue;
      final ({int cents, int count}) g = groups[tagId] ?? (cents: 0, count: 0);
      groups[tagId] = (cents: g.cents + cents, count: g.count + 1);
    }
  }
  final double total = totalCents / 100;
  final List<TagSpend> result = <TagSpend>[
    for (final MapEntry<String, ({int cents, int count})> entry in groups.entries)
      TagSpend(
        tagId: entry.key,
        name: names[entry.key] ?? 'tag',
        total: entry.value.cents / 100,
        count: entry.value.count,
        share: total > 0 ? entry.value.cents / 100 / total : 0,
      ),
  ];
  result.sort((TagSpend a, TagSpend b) {
    final int byTotal = b.total.compareTo(a.total);
    if (byTotal != 0) return byTotal;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return result;
}

/// Which of a tag's expenses its own screen lists: one month (the month Home
/// shows), all time, or chosen dates — a single day when both ends are the
/// same day, open-ended when either is left out. The web app's `TagPeriod`.
class TagPeriod {
  const TagPeriod.month(DateTime this.month)
      : kind = TagPeriodKind.month,
        from = null,
        to = null;

  const TagPeriod.all()
      : kind = TagPeriodKind.all,
        month = null,
        from = null,
        to = null;

  const TagPeriod.dates(this.from, this.to)
      : kind = TagPeriodKind.dates,
        month = null;

  final TagPeriodKind kind;
  final DateTime? month;
  final DateTime? from;
  final DateTime? to;

  /// The period as inclusive dates; null ends are open. Ends picked the
  /// wrong way round are read as the range the user meant.
  ({DateTime? from, DateTime? to}) get range {
    switch (kind) {
      case TagPeriodKind.all:
        return (from: null, to: null);
      case TagPeriodKind.month:
        final DateTime m = month!;
        return (from: DateTime(m.year, m.month, 1), to: DateTime(m.year, m.month + 1, 0));
      case TagPeriodKind.dates:
        final DateTime? a = from;
        final DateTime? b = to;
        if (a != null && b != null && b.isBefore(a)) return (from: b, to: a);
        return (from: a, to: b);
    }
  }

  /// "November 2026", "All time", "5 Nov 2026", "1 Nov – 15 Nov 2026",
  /// "From 5 Nov 2026", "Until 5 Nov 2026", "Any date".
  String get label {
    switch (kind) {
      case TagPeriodKind.all:
        return 'All time';
      case TagPeriodKind.month:
        return Formatters.monthYear(month!);
      case TagPeriodKind.dates:
        final ({DateTime? from, DateTime? to}) r = range;
        final DateTime? a = r.from;
        final DateTime? b = r.to;
        if (a != null && b != null) {
          if (a == b) return Formatters.dayMonthYear(a);
          final String start = a.year == b.year ? Formatters.dayMonth(a) : Formatters.dayMonthYear(a);
          return '$start – ${Formatters.dayMonthYear(b)}';
        }
        if (a != null) return 'From ${Formatters.dayMonthYear(a)}';
        if (b != null) return 'Until ${Formatters.dayMonthYear(b)}';
        return 'Any date';
    }
  }
}

enum TagPeriodKind { month, all, dates }

/// A tag screen's figures: the expenses that are spending, newest first,
/// their total and count.
class TagExpenses {
  const TagExpenses({required this.expenses, required this.total, required this.count});

  factory TagExpenses.of(List<Expense> expenses, Set<String> excludedIds) {
    final List<Expense> spending = personalSpending(expenses, excludedIds)
      ..sort((Expense a, Expense b) => b.expenseDate.compareTo(a.expenseDate));
    int cents = 0;
    for (final Expense e in spending) {
      cents += (e.amount * 100).round();
    }
    return TagExpenses(expenses: spending, total: cents / 100, count: spending.length);
  }

  final List<Expense> expenses;
  final double total;
  final int count;
}
