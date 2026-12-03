// The Add expense form, rendered at the Armor X8's real size (360 x 720 dp)
// over fake repositories: Quick add (frequent-expense chips) was removed from
// it, and whose money a purchase is. Nothing touches a network and every
// purchase is invented.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/models/bank_account.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/models/ledger_entry.dart';
import 'package:expense_tracker/models/payment_method.dart';
import 'package:expense_tracker/providers/auth_provider.dart';
import 'package:expense_tracker/providers/bank_account_provider.dart';
import 'package:expense_tracker/providers/category_provider.dart';
import 'package:expense_tracker/providers/credit_card_provider.dart';
import 'package:expense_tracker/providers/expense_provider.dart';
import 'package:expense_tracker/providers/payment_method_provider.dart';
import 'package:expense_tracker/providers/settings_provider.dart';
import 'package:expense_tracker/repositories/auth_repository.dart';
import 'package:expense_tracker/repositories/bank_account_repository.dart';
import 'package:expense_tracker/repositories/category_repository.dart';
import 'package:expense_tracker/repositories/credit_card_repository.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/ledger_repository.dart';
import 'package:expense_tracker/repositories/payment_method_repository.dart';
import 'package:expense_tracker/repositories/profile_repository.dart';
import 'package:expense_tracker/screens/expenses/expense_form_screen.dart';
import 'package:expense_tracker/services/preferences_service.dart';
import 'package:expense_tracker/services/schema_capabilities.dart';
import 'package:expense_tracker/widgets/common/app_fields.dart';
import 'package:expense_tracker/widgets/personal_field.dart';

const BankAccount salary = BankAccount(
  id: 'a1',
  userId: 'u1',
  bankName: 'Test Bank',
  nickname: 'Salary',
  last4: '1234',
  openingBalance: 50000,
);

DateTime daysAgo(int days) {
  final DateTime now = DateTime.now();
  return DateTime(now.year, now.month, now.day - days);
}

Expense purchase(
  String id,
  int daysBack,
  double amount, {
  required String categoryId,
  String? merchant,
  String? description,
  String? accountId,
  String? methodId,
  bool isPersonal = true,
}) =>
    Expense(
      id: id,
      userId: 'u1',
      amount: amount,
      expenseDate: daysAgo(daysBack),
      categoryId: categoryId,
      paymentMethodId: methodId,
      bankAccountId: accountId,
      merchant: merchant,
      description: description,
      isPersonal: isPersonal,
    );

final List<Expense> history = <Expense>[
  for (int i = 0; i < 3; i++)
    purchase('c$i', 2 + i * 3, 120,
        categoryId: 'food',
        description: 'Coffee',
        accountId: 'a1',
        methodId: 'upi'),
  for (final (int i, double amount) in <(int, double)>[(0, 532), (1, 845), (2, 1210)])
    purchase('g$i', 4 + i * 7, amount,
        categoryId: 'groceries',
        merchant: 'BigBasket',
        description: 'Weekly groceries'),
  // Paid for a friend each time: owed back, so never a habit to suggest.
  for (int i = 0; i < 3; i++)
    purchase('l$i', 5 + i * 7, 400,
        categoryId: 'food', description: 'Team lunch', accountId: 'a1'),
  // Bought with a friend's money each time (migration 019): not a habit.
  for (int i = 0; i < 3; i++)
    purchase('m$i', 3 + i * 7, 600,
        categoryId: 'food', description: 'Movie tickets', isPersonal: false),
];

class FakeHistory extends ExpenseRepository {
  FakeHistory(super.client);

  int reads = 0;

  @override
  Future<List<Expense>> fetchRecent({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
    required int limit,
  }) async {
    reads++;
    return history;
  }

  @override
  Future<Set<String>> fetchPaidForExpenseIds({required String userId}) async =>
      <String>{'l0', 'l1', 'l2'};

  final List<Expense> created = <Expense>[];

  @override
  Future<Expense> create(Expense expense, {MovementDetails? details}) async {
    created.add(expense);
    return expense;
  }
}

class FakeAuth extends AuthProvider {
  FakeAuth() : super(AuthRepository(GoTrueClient(autoRefreshToken: false)));

  @override
  String? get userId => 'u1';
}

class FakeCategories extends CategoryProvider {
  FakeCategories(SupabaseClient client) : super(CategoryRepository(client));

  @override
  List<ExpenseCategory> get categories => const <ExpenseCategory>[
        ExpenseCategory(
          id: 'food',
          userId: 'u1',
          name: 'Food',
          icon: 'restaurant',
          color: '#FF7043',
        ),
        ExpenseCategory(
          id: 'groceries',
          userId: 'u1',
          name: 'Groceries',
          icon: 'shopping_cart',
          color: '#43A047',
        ),
      ];
}

class FakeMethods extends PaymentMethodProvider {
  FakeMethods(SupabaseClient client) : super(PaymentMethodRepository(client));

  @override
  List<PaymentMethod> get methods => const <PaymentMethod>[
        PaymentMethod(id: 'upi', userId: 'u1', name: 'UPI'),
      ];
}

class FakeAccounts extends BankAccountProvider {
  FakeAccounts(SupabaseClient client, LedgerRepository ledger)
      : super(accounts: BankAccountRepository(client), ledger: ledger);

  @override
  List<BankAccount> get accounts => const <BankAccount>[salary];
}

Future<FakeHistory> pumpForm(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(720, 1440);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues(<String, Object>{});
  final PreferencesService preferences = await PreferencesService.create();
  final SupabaseClient client = SupabaseClient(
    'http://localhost:54321',
    'test-anon-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  final LedgerRepository ledger = LedgerRepository(client);
  final FakeHistory expenses = FakeHistory(client);

  await tester.pumpWidget(
    MultiProvider(
      providers: <ChangeNotifierProvider<dynamic>>[
        ChangeNotifierProvider<SettingsProvider>.value(
          value: SettingsProvider(
            repository: ProfileRepository(client),
            preferences: preferences,
          ),
        ),
        ChangeNotifierProvider<AuthProvider>.value(value: FakeAuth()),
        ChangeNotifierProvider<CategoryProvider>.value(
          value: FakeCategories(client),
        ),
        ChangeNotifierProvider<PaymentMethodProvider>.value(
          value: FakeMethods(client),
        ),
        ChangeNotifierProvider<BankAccountProvider>.value(
          value: FakeAccounts(client, ledger),
        ),
        ChangeNotifierProvider<CreditCardProvider>.value(
          value: CreditCardProvider(
            repository: CreditCardRepository(
              client,
              expenses: ExpenseRepository(client),
              ledger: ledger,
            ),
            ledger: ledger,
          ),
        ),
        ChangeNotifierProvider<ExpenseProvider>.value(
          value: ExpenseProvider(expenses),
        ),
      ],
      child: MaterialApp(theme: AppTheme.light, home: screen),
    ),
  );
  await tester.pumpAndSettle();
  return expenses;
}

/// Scrolls [finder] into view. The form's fields are built in one piece, so
/// a chip can exist off-screen: it is also brought fully into view.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200,
      scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SchemaCapabilities.debugOverride(
        merchant: true,
        bankAccounts: true,
        expenseBankLink: true,
        treatments: true,
      ));
  tearDown(SchemaCapabilities.debugReset);

  testWidgets('the form offers no Quick add and reads no purchase history',
      (WidgetTester tester) async {
    final FakeHistory expenses = await pumpForm(tester, const ExpenseFormScreen());

    expect(tester.takeException(), isNull);
    expect(find.text('Quick add'), findsNothing);
    expect(find.text('Coffee · ₹120.00'), findsNothing);
    expect(expenses.reads, 0);
  });

  group('whose money (migration 019)', () {
    testWidgets('not asked before the migration', (WidgetTester tester) async {
      await pumpForm(tester, const ExpenseFormScreen());
      expect(find.text('Whose money?'), findsNothing);
    });

    testWidgets('a new expense is mine; "For someone else" is saved as non-personal',
        (WidgetTester tester) async {
      SchemaCapabilities.debugOverride(personal: true);
      final FakeHistory expenses = await pumpForm(
        tester,
        Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const ExpenseFormScreen(),
            )),
            child: const Text('Open'),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, '600');
      await tester.tap(find.widgetWithText(AppChoiceChip, 'Food'));
      await tester.pumpAndSettle();

      await scrollTo(tester, find.text('Whose money?'));
      expect(
        tester.widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>)).selected,
        <bool>{true},
      );
      expect(find.textContaining('left out of your income'), findsNothing);

      await tester.tap(find.text('For someone else'));
      await tester.pumpAndSettle();
      expect(find.text(PersonalField.helper), findsOneWidget);

      await tester.tap(find.text('Add expense').last);
      await tester.pumpAndSettle();

      expect(expenses.created.single.isPersonal, isFalse);
      expect(expenses.created.single.amount, 600);
    });

    testWidgets("an edit opens on the expense's own value", (WidgetTester tester) async {
      SchemaCapabilities.debugOverride(personal: true);
      await pumpForm(
        tester,
        ExpenseFormScreen(
          expense: purchase('m9', 1, 600,
              categoryId: 'food', description: 'Movie tickets', isPersonal: false),
        ),
      );
      await scrollTo(tester, find.text('Whose money?'));
      expect(
        tester.widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>)).selected,
        <bool>{false},
      );
      expect(find.text(PersonalField.helper), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
