// Home's spending by tag: held to the same fixture as the web app, built from
// the month's own spending only (purchases paid for someone or with someone
// else's money are left out), and Home still loads when tags cannot be read.
// Nothing reaches the network; every figure is invented.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/income.dart';
import 'package:expense_tracker/models/tag.dart';
import 'package:expense_tracker/models/tag_spending.dart';
import 'package:expense_tracker/providers/dashboard_provider.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/income_repository.dart';
import 'package:expense_tracker/repositories/tag_repository.dart';
import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/widgets/charts/tag_spending_list.dart';

final File fixtureFile = File('../ui/src/domain/tagSpending.fixture.json');

Map<String, dynamic> readFixture() {
  if (!fixtureFile.existsSync()) {
    fail('The shared tag-spending fixture is missing: ${fixtureFile.path}');
  }
  return jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
}

List<Tag> tagsOf(Object? list) => <Tag>[
      for (final dynamic t in list! as List<dynamic>)
        Tag(id: t['id'] as String, name: t['name'] as String),
    ];

List<({String id, double amount})> rowsOf(Object? list) => <({String id, double amount})>[
      for (final dynamic e in list! as List<dynamic>)
        (id: e['id'] as String, amount: (e['amount'] as num).toDouble()),
    ];

Map<String, List<String>> linksOf(Object? map) => <String, List<String>>{
      for (final MapEntry<String, dynamic> e in (map! as Map<String, dynamic>).entries)
        e.key: (e.value as List<dynamic>).cast<String>(),
    };

SupabaseClient testClient() => SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

/// November: lunch (#food), a gift paid for a friend (#family, owed back),
/// groceries bought with someone else's money (#food), and fuel (#bike).
class NovemberExpenses extends ExpenseRepository {
  NovemberExpenses(super.client);

  @override
  Future<Set<String>> fetchPaidForExpenseIds({required String userId}) async =>
      <String>{'gift'};

  @override
  Future<List<Expense>> fetchForMonth({required String userId, required DateTime month}) async =>
      <Expense>[
        Expense(id: 'lunch', userId: 'u1', amount: 400, expenseDate: DateTime(2026, 11, 3)),
        Expense(id: 'gift', userId: 'u1', amount: 2000, expenseDate: DateTime(2026, 11, 5)),
        Expense(id: 'groceries', userId: 'u1', amount: 900, expenseDate: DateTime(2026, 11, 6), isPersonal: false),
        Expense(id: 'fuel', userId: 'u1', amount: 600, expenseDate: DateTime(2026, 11, 8)),
      ];

  @override
  Future<Map<String, double>> fetchMonthlyTotals({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
    Set<String> exclude = const <String>{},
  }) async =>
      <String, double>{};
}

class NoIncome extends IncomeRepository {
  NoIncome(super.client);

  @override
  Future<List<Income>> fetchForMonth({required String userId, required DateTime month}) async =>
      const <Income>[];

  @override
  Future<Map<String, double>> fetchMonthlyTotals({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
  }) async =>
      <String, double>{};
}

class NovemberTags extends TagRepository {
  NovemberTags(super.client, {this.fails = false});

  final bool fails;
  List<String>? asked;

  @override
  Future<List<Tag>> fetchTags(String userId) async => const <Tag>[
        Tag(id: 't-food', name: 'food'),
        Tag(id: 't-family', name: 'family'),
        Tag(id: 't-bike', name: 'bike'),
      ];

  @override
  Future<Map<String, List<String>>> fetchExpenseTagLinksFor({
    required String userId,
    required List<String> expenseIds,
  }) async {
    if (fails) throw Exception('offline');
    asked = expenseIds;
    return <String, List<String>>{
      'lunch': <String>['t-food'],
      'gift': <String>['t-family'],
      'groceries': <String>['t-food'],
      'fuel': <String>['t-bike'],
    };
  }
}

void main() {
  group('the same as the web app', () {
    final Map<String, dynamic> fixture = readFixture();

    test('only tags in use, highest first', () {
      final List<TagSpend> result = tagSpending(
        rowsOf(fixture['expenses']),
        linksOf(fixture['links']),
        tagsOf(fixture['known']),
      );
      expect(
        <Map<String, Object>>[
          for (final TagSpend r in result)
            <String, Object>{'tagId': r.tagId, 'name': r.name, 'total': r.total, 'count': r.count},
        ],
        <Map<String, Object>>[
          for (final dynamic e in fixture['expect'] as List<dynamic>)
            <String, Object>{
              'tagId': e['tagId'] as String,
              'name': e['name'] as String,
              'total': (e['total'] as num).toDouble(),
              'count': e['count'] as int,
            },
        ],
      );
      final double total = (fixture['total'] as num).toDouble();
      for (final TagSpend r in result) {
        expect(r.share, closeTo(r.total / total, 1e-9));
      }
    });

    test('equal totals by name, ignoring case', () {
      final Map<String, dynamic> ties = fixture['ties'] as Map<String, dynamic>;
      final List<TagSpend> result = tagSpending(
        rowsOf(ties['expenses']),
        linksOf(ties['links']),
        tagsOf(ties['known']),
      );
      expect(
        result.map((TagSpend r) => r.tagId).toList(),
        (ties['expectOrder'] as List<dynamic>).cast<String>(),
      );
    });
  });

  group("Home's spending by tag", () {
    test('counts only the month\'s own spending', () async {
      final NovemberTags tags = NovemberTags(testClient());
      final DashboardProvider dashboard = DashboardProvider(
        expenses: NovemberExpenses(testClient()),
        income: NoIncome(testClient()),
        tags: tags,
      )..setMonth(DateTime(2026, 11));
      await dashboard.load(userId: 'u1', categories: const []);

      final List<TagSpend> byTag = dashboard.data!.tagSpending;
      // The gift is owed back and the groceries were someone else's money:
      // neither is spending, so #family is not listed and #food is lunch only.
      expect(byTag.map((TagSpend t) => '#${t.name} ${t.total.toStringAsFixed(0)}'),
          <String>['#bike 600', '#food 400']);
      expect(tags.asked, <String>['lunch', 'fuel']);
      expect(byTag.first.share, closeTo(0.6, 1e-9));
    });

    test('Home still loads when the tags cannot be read', () async {
      final DashboardProvider dashboard = DashboardProvider(
        expenses: NovemberExpenses(testClient()),
        income: NoIncome(testClient()),
        tags: NovemberTags(testClient(), fails: true),
      )..setMonth(DateTime(2026, 11));
      await dashboard.load(userId: 'u1', categories: const []);

      expect(dashboard.hasError, isFalse);
      expect(dashboard.data!.totalExpense, 1000);
      expect(dashboard.data!.tagSpending, isEmpty);
    });
  });

  group('the card keeps to the top 5 tags', () {
    List<TagSpend> tagsN(int n) => <TagSpend>[
          for (int i = 0; i < n; i++)
            TagSpend(tagId: 't$i', name: 'tag$i', total: 1000.0 - i * 100, count: 1, share: 0.1),
        ];

    Future<void> pump(WidgetTester tester, List<TagSpend> tags, {Key? key}) async {
      tester.view.physicalSize = const Size(720, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: TagSpendingList(key: key, tags: tags, currency: 'INR', limit: 5),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('shows the top 5, then all, then the top 5 again', (WidgetTester tester) async {
      await pump(tester, tagsN(7));
      expect(find.textContaining('#tag'), findsNWidgets(5));
      expect(find.text('#tag5'), findsNothing);

      await tester.tap(find.text('See all tags (7)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('#tag'), findsNWidgets(7));

      await tester.tap(find.text('Show less'));
      await tester.pumpAndSettle();
      expect(find.textContaining('#tag'), findsNWidgets(5));
    });

    testWidgets('a tapped tag opens its own expenses', (WidgetTester tester) async {
      final List<String> opened = <String>[];
      tester.view.physicalSize = const Size(720, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: TagSpendingList(
            tags: tagsN(3),
            currency: 'INR',
            limit: 5,
            onTap: (TagSpend tag) => opened.add(tag.tagId),
          ),
        ),
      ));
      await tester.tap(find.text('#tag1'));
      expect(opened, <String>['t1']);
    });

    testWidgets('five tags or fewer need no toggle', (WidgetTester tester) async {
      await pump(tester, tagsN(5));
      expect(find.textContaining('#tag'), findsNWidgets(5));
      expect(find.textContaining('See all tags'), findsNothing);
    });

    testWidgets('another month opens on its top tags again', (WidgetTester tester) async {
      await pump(tester, tagsN(8), key: const ValueKey<String>('2026-11'));
      await tester.tap(find.text('See all tags (8)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('#tag'), findsNWidgets(8));

      await pump(tester, tagsN(8), key: const ValueKey<String>('2026-10'));
      expect(find.textContaining('#tag'), findsNWidgets(5));
    });
  });
}
