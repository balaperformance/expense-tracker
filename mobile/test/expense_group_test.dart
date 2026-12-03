// Expense groups (migration 026): totals and order held to the same fixture as
// the web app; the picker on Add/Edit Expense (pick, clear, create inline,
// reuse a name); an expense's group written only by the form and only once
// the migration is there; and deleting a group deleting the group alone,
// never an expense. Every figure is invented.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/core/utils/date_utils.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/models/expense_group.dart';
import 'package:expense_tracker/providers/expense_group_provider.dart';
import 'package:expense_tracker/repositories/expense_group_repository.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/widgets/common/collapsible_section.dart';
import 'package:expense_tracker/widgets/expense_fields.dart';
import 'package:expense_tracker/widgets/group_field.dart';

final File fixtureFile = File('../ui/src/domain/expenseGroups.fixture.json');

Map<String, dynamic> readFixture() {
  if (!fixtureFile.existsSync()) {
    fail('The shared expense-group fixture is missing: ${fixtureFile.path}');
  }
  return jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
}

DateTime? day(Object? value) =>
    value == null ? null : AppDateUtils.parseDate(value as String);

SupabaseClient testClient() => SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

const ExpenseGroup ooty = ExpenseGroup(id: 'g-ooty', userId: 'u1', name: 'Ooty Trip');
const ExpenseGroup diwali = ExpenseGroup(id: 'g-diwali', userId: 'u1', name: 'Diwali');

/// The groups and their expenses, in memory, as the database keeps them:
/// deleting a group ungroups its expenses (ON DELETE SET NULL).
class FakeGroups extends ExpenseGroupRepository {
  FakeGroups() : super(testClient(), expenses: ExpenseRepository(testClient()));

  final List<ExpenseGroup> groups = <ExpenseGroup>[ooty, diwali];
  final Map<String, String?> expenseGroup = <String, String?>{
    'e1': 'g-ooty',
    'e2': 'g-ooty',
    'e3': 'g-diwali',
  };
  final Map<String, double> amounts = <String, double>{'e1': 1200, 'e2': 800, 'e3': 2500};
  final List<String> calls = <String>[];

  @override
  Future<List<ExpenseGroup>> fetchGroups(String userId) async =>
      List<ExpenseGroup>.of(groups);

  @override
  Future<List<GroupedExpense>> fetchGroupedExpenses(String userId) async => <GroupedExpense>[
        for (final MapEntry<String, String?> e in expenseGroup.entries)
          if (e.value != null)
            GroupedExpense(
              id: e.key,
              amount: amounts[e.key]!,
              expenseDate: DateTime(2026, 10, 12),
              expenseGroupId: e.value,
            ),
      ];

  @override
  Future<Set<String>> fetchExcludedIds(String userId) async => <String>{};

  @override
  Future<void> delete({required String userId, required String id}) async {
    calls.add('delete $id');
    groups.removeWhere((ExpenseGroup g) => g.id == id);
    // What ON DELETE SET NULL does: the link goes, the expense stays.
    expenseGroup.updateAll((String _, String? g) => g == id ? null : g);
  }

  @override
  Future<void> setExpenseGroup({
    required String userId,
    required String expenseId,
    required String? groupId,
  }) async {
    calls.add('set $expenseId $groupId');
    expenseGroup[expenseId] = groupId;
  }
}

void main() {
  group('totals, the same as the web app', () {
    final Map<String, dynamic> fixture = readFixture();
    final List<ExpenseGroup> groups = <ExpenseGroup>[
      for (final dynamic g in fixture['groups'] as List<dynamic>)
        ExpenseGroup(
          id: g['id'] as String,
          userId: 'u1',
          name: g['name'] as String,
          startDate: day(g['startDate']),
          endDate: day(g['endDate']),
          createdAt: DateTime.parse(g['createdAt'] as String),
        ),
    ];
    final List<GroupedExpense> expenses = <GroupedExpense>[
      for (final dynamic e in fixture['expenses'] as List<dynamic>)
        GroupedExpense(
          id: e['id'] as String,
          amount: (e['amount'] as num).toDouble(),
          expenseDate: day(e['expenseDate'])!,
          isPersonal: e['isPersonal'] != false,
          expenseGroupId: e['groupId'] as String?,
        ),
    ];
    final Set<String> excluded =
        (fixture['excludedIds'] as List<dynamic>).cast<String>().toSet();
    final List<GroupSummary> summaries = summariseGroups(groups, expenses, excluded);
    final List<dynamic> expected = fixture['summaries'] as List<dynamic>;

    test('every group, the most recent first, an empty one too', () {
      expect(
        summaries.map((GroupSummary s) => s.group.id).toList(),
        expected.map((dynamic s) => s['groupId']).toList(),
      );
    });

    for (final dynamic s in expected) {
      test('${s['groupId']}: total, count and dates', () {
        final GroupSummary summary =
            summaries.firstWhere((GroupSummary x) => x.group.id == s['groupId']);
        expect(summary.total, (s['total'] as num).toDouble());
        expect(summary.count, s['count']);
        expect(summary.notSpendingCount, s['notSpendingCount']);
        expect(summary.firstDate, day(s['firstDate']));
        expect(summary.lastDate, day(s['lastDate']));
        expect(summary.dateLabel, s['dateLabel']);
      });
    }

    for (final dynamic n in fixture['names'] as List<dynamic>) {
      test('the name “${n['name']}”', () {
        expect(
          ExpenseGroup.nameProblem(
            n['name'] as String,
            groups,
            exceptId: n['exceptId'] as String?,
          ),
          n['problem'],
        );
      });
    }

    test('deleting says the expenses are kept', () {
      final ({String title, String message, String confirmLabel}) prompt =
          ExpenseGroup.deletePrompt('Ooty Trip', 4);
      expect(prompt.message, contains('4 expenses are kept'));
      expect(prompt.message, contains('No expense is deleted'));
    });
  });

  group("an expense's group on save", () {
    final Expense lunch = Expense(
      id: 'e1',
      userId: 'u1',
      amount: 450,
      expenseDate: DateTime(2026, 10, 12),
      expenseGroupId: 'g-ooty',
    );

    test('a new expense from the form carries its group', () {
      expect(
        lunch.toInsertMap(includeMerchant: false, includeBankLink: false, includeGroup: true),
        containsPair('expense_group_id', 'g-ooty'),
      );
    });

    test('an edit that took it out writes null; other editors leave it alone', () {
      final Expense ungrouped = Expense(
        id: 'e1',
        userId: 'u1',
        amount: 450,
        expenseDate: DateTime(2026, 10, 12),
      );
      expect(
        ungrouped.toUpdateMap(includeMerchant: false, includeBankLink: false, includeGroup: true),
        containsPair('expense_group_id', null),
      );
      expect(
        lunch.toUpdateMap(includeMerchant: false, includeBankLink: false),
        isNot(contains('expense_group_id')),
      );
    });

    test('the group is read back from the row', () {
      final Expense read = Expense.fromMap(<String, dynamic>{
        'id': 'e1',
        'user_id': 'u1',
        'amount': 450,
        'expense_date': '2026-10-12',
        'expense_group_id': 'g-ooty',
      });
      expect(read.expenseGroupId, 'g-ooty');
      expect(read.copyWith(amount: 500).expenseGroupId, 'g-ooty');
    });
  });

  group('deleting a group', () {
    test('deletes the group only: its expenses stay, ungrouped', () async {
      final FakeGroups repository = FakeGroups();
      final ExpenseGroupProvider provider = ExpenseGroupProvider(repository);
      await provider.load(userId: 'u1');
      expect(provider.summaries.firstWhere((GroupSummary s) => s.group.id == 'g-ooty').count, 2);

      expect(await provider.delete(userId: 'u1', id: 'g-ooty'), isTrue);

      expect(repository.calls, <String>['delete g-ooty']);
      expect(provider.groups.map((ExpenseGroup g) => g.id), <String>['g-diwali']);
      // Both trip expenses are still there, just in no group.
      expect(repository.amounts.keys, containsAll(<String>['e1', 'e2']));
      expect(repository.expenseGroup['e1'], isNull);
      expect(repository.expenseGroup['e2'], isNull);
      expect(repository.expenseGroup['e3'], 'g-diwali');
    });

    test('removing one expense from a group keeps it and updates the total', () async {
      final FakeGroups repository = FakeGroups();
      final ExpenseGroupProvider provider = ExpenseGroupProvider(repository);
      await provider.load(userId: 'u1');

      expect(await provider.setExpenseGroup(userId: 'u1', expenseId: 'e2', groupId: null), isTrue);

      final GroupSummary trip =
          provider.summaries.firstWhere((GroupSummary s) => s.group.id == 'g-ooty');
      expect(trip.count, 1);
      expect(trip.total, 1200);
      expect(repository.amounts, contains('e2'));
    });
  });

  group('the picker on Add/Edit Expense', () {
    Future<List<String?>> pumpField(
      WidgetTester tester, {
      String? initial,
      List<ExpenseGroup> groups = const <ExpenseGroup>[ooty, diwali],
      List<String>? created,
    }) async {
      final List<String?> picks = <String?>[];
      String? value = initial;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) => SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: GroupField(
                groups: groups,
                value: value,
                onChanged: (String? id) => setState(() {
                  value = id;
                  picks.add(id);
                }),
                onCreate: (String name) async {
                  created?.add(name);
                  return (
                    group: ExpenseGroup(id: 'g-new', userId: 'u1', name: name),
                    error: null,
                  );
                },
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return picks;
    }

    testWidgets('picks a group, and takes it out again', (WidgetTester tester) async {
      final List<String?> picks = await pumpField(tester);
      await tester.tap(find.text('Ooty Trip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ooty Trip'));
      await tester.pumpAndSettle();
      expect(picks, <String?>['g-ooty', null]);
    });

    testWidgets('an edit opens on its group; "No group" clears it', (WidgetTester tester) async {
      final List<String?> picks = await pumpField(tester, initial: 'g-diwali');
      await tester.tap(find.text('No group'));
      await tester.pumpAndSettle();
      expect(picks, <String?>[null]);
    });

    testWidgets('a new group is made right here and picked', (WidgetTester tester) async {
      final List<String> created = <String>[];
      final List<String?> picks = await pumpField(tester, created: created);
      await tester.enterText(find.byType(TextField), '  Munnar   trip ');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(created, <String>['Munnar trip']);
      expect(picks, <String?>['g-new']);
    });

    testWidgets('a name that is already a group picks it instead', (WidgetTester tester) async {
      final List<String> created = <String>[];
      final List<String?> picks = await pumpField(tester, created: created);
      await tester.enterText(find.byType(TextField), 'ooty trip');
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(created, isEmpty);
      expect(picks, <String?>['g-ooty']);
    });

    testWidgets('folded on the compact form, naming the group chosen', (WidgetTester tester) async {
      final TextEditingController draft = TextEditingController();
      addTearDown(draft.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ExpenseFields(
              compact: true,
              categories: const <ExpenseCategory>[
                ExpenseCategory(id: 'c1', userId: 'u1', name: 'Food'),
              ],
              categoryId: 'c1',
              onCategory: (_) {},
              groupField: GroupField(
                groups: const <ExpenseGroup>[ooty],
                value: 'g-ooty',
                onChanged: (_) {},
                onCreate: (String name) async => (group: null, error: 'no'),
              ),
              groupSummary: groupSummary(const <ExpenseGroup>[ooty], 'g-ooty'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(CollapsibleSection), findsOneWidget);
      expect(find.textContaining('Ooty Trip', findRichText: true), findsOneWidget);
      expect(find.text('No group'), findsNothing, reason: 'folded until opened');
      expect(groupSummary(const <ExpenseGroup>[ooty], null), 'Optional · a trip or an event');
    });
  });
}
