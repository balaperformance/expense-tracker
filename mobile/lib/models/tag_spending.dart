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
