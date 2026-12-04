// A tag's own screen, opened from Home's Spending by tag: it opens on the
// month Home shows, then lists all time or chosen dates; only spending is
// listed and counted. Over fake repositories; every figure is invented.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/tag_spending.dart';
import 'package:expense_tracker/providers/auth_provider.dart';
import 'package:expense_tracker/providers/expense_provider.dart';
import 'package:expense_tracker/providers/settings_provider.dart';
import 'package:expense_tracker/repositories/auth_repository.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/profile_repository.dart';
import 'package:expense_tracker/screens/dashboard/tag_expenses_screen.dart';
import 'package:expense_tracker/services/preferences_service.dart';

SupabaseClient testClient() => SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

/// #food: lunch and dinner in November, a gift paid for a friend in
/// November (owed back), and groceries in October. Each read is kept.
class FoodExpenses extends ExpenseRepository {
  FoodExpenses(super.client);

  final List<({String tagId, DateTime? from, DateTime? to})> reads =
      <({String tagId, DateTime? from, DateTime? to})>[];

  static final List<Expense> all = <Expense>[
    Expense(id: 'lunch', userId: 'u1', amount: 400, expenseDate: DateTime(2026, 11, 3), merchant: 'Lunch'),
    Expense(id: 'gift', userId: 'u1', amount: 2000, expenseDate: DateTime(2026, 11, 5), merchant: 'Gift'),
    Expense(id: 'dinner', userId: 'u1', amount: 650, expenseDate: DateTime(2026, 11, 20), merchant: 'Dinner'),
    Expense(id: 'groceries', userId: 'u1', amount: 1200, expenseDate: DateTime(2026, 10, 12), merchant: 'Groceries'),
  ];

  @override
  Future<List<Expense>> fetchForTag({
    required String userId,
    required String tagId,
    DateTime? from,
    DateTime? to,
  }) async {
    reads.add((tagId: tagId, from: from, to: to));
    return all
        .where((Expense e) =>
            (from == null || !e.expenseDate.isBefore(from)) && (to == null || !e.expenseDate.isAfter(to)))
        .toList();
  }

  @override
  Future<Set<String>> fetchPaidForExpenseIds({required String userId}) async => <String>{'gift'};
}

class FakeAuth extends AuthProvider {
  FakeAuth() : super(AuthRepository(GoTrueClient(autoRefreshToken: false)));

  @override
  String? get userId => 'u1';
}

Future<FoodExpenses> pumpScreen(WidgetTester tester) async {
  tester.view.physicalSize = const Size(720, 1440);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final PreferencesService preferences = await PreferencesService.create();
  final FoodExpenses expenses = FoodExpenses(testClient());
  await tester.pumpWidget(
    MultiProvider(
      providers: <ChangeNotifierProvider<dynamic>>[
        ChangeNotifierProvider<SettingsProvider>.value(
          value: SettingsProvider(repository: ProfileRepository(testClient()), preferences: preferences),
        ),
        ChangeNotifierProvider<AuthProvider>.value(value: FakeAuth()),
        ChangeNotifierProvider<ExpenseProvider>.value(value: ExpenseProvider(expenses)),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: TagExpensesScreen(tagId: 't-food', tagName: 'food', month: DateTime(2026, 11)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return expenses;
}

void main() {
  group('the period', () {
    test('a month, all time, a day, a range, ends the wrong way round', () {
      final TagPeriod month = TagPeriod.month(DateTime(2026, 11));
      expect(month.range, (from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 30)));
      expect(month.label, 'November 2026');
      expect(const TagPeriod.all().range, (from: null, to: null));
      expect(const TagPeriod.all().label, 'All time');
      expect(TagPeriod.dates(DateTime(2026, 11, 5), DateTime(2026, 11, 5)).label, '5 Nov 2026');
      expect(
        TagPeriod.dates(DateTime(2026, 11, 15), DateTime(2026, 11, 1)).range,
        (from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 15)),
      );
      expect(TagPeriod.dates(DateTime(2026, 11, 1), DateTime(2026, 11, 15)).label, '1 Nov – 15 Nov 2026');
      expect(TagPeriod.dates(DateTime(2026, 11, 5), null).label, 'From 5 Nov 2026');
      expect(const TagPeriod.dates(null, null).label, 'Any date');
    });

    test('only spending is listed and counted, newest first', () {
      final TagExpenses figures = TagExpenses.of(FoodExpenses.all, <String>{'gift'});
      expect(figures.expenses.map((Expense e) => e.id), <String>['dinner', 'lunch', 'groceries']);
      expect(figures.total, 2250);
      expect(figures.count, 3);
    });
  });

  group('the screen', () {
    testWidgets('opens on the month Home shows', (WidgetTester tester) async {
      final FoodExpenses expenses = await pumpScreen(tester);
      expect(expenses.reads.single, (tagId: 't-food', from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 30)));
      expect(find.text('#food'), findsOneWidget);
      expect(find.text('2 expenses tagged #food'), findsOneWidget, reason: 'the gift is owed back, not spent');
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.text('Groceries'), findsNothing);
    });

    testWidgets('All time lists every month', (WidgetTester tester) async {
      final FoodExpenses expenses = await pumpScreen(tester);
      await tester.tap(find.text('All time'));
      await tester.pumpAndSettle();
      expect(expenses.reads.last, (tagId: 't-food', from: null, to: null));
      expect(find.text('3 expenses tagged #food'), findsOneWidget);
      expect(find.text('Groceries'), findsOneWidget);
    });

    testWidgets('Dates starts on a single day, today', (WidgetTester tester) async {
      final FoodExpenses expenses = await pumpScreen(tester);
      await tester.tap(find.text('Dates'));
      await tester.pumpAndSettle();
      final DateTime now = DateTime.now();
      final DateTime today = DateTime(now.year, now.month, now.day);
      expect(expenses.reads.last, (tagId: 't-food', from: today, to: today));
      expect(find.text('Date range'), findsOneWidget, reason: 'the date fields are offered');
    });
  });
}
