// The import review's row editor with a Paytm UPI statement row: its own
// account (unmatched here, so it must be chosen), a time of day, a note, tags
// and the UPI details as printed — rendered at real phone widths, so a long
// account name or a row of chips cannot overflow. Every figure is invented.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/models/bank_account.dart';
import 'package:expense_tracker/models/credit_card.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/models/tag.dart';
import 'package:expense_tracker/providers/category_provider.dart';
import 'package:expense_tracker/providers/credit_card_provider.dart';
import 'package:expense_tracker/providers/settings_provider.dart';
import 'package:expense_tracker/providers/statement_import_provider.dart';
import 'package:expense_tracker/repositories/category_repository.dart';
import 'package:expense_tracker/repositories/credit_card_repository.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/income_repository.dart';
import 'package:expense_tracker/repositories/ledger_repository.dart';
import 'package:expense_tracker/repositories/profile_repository.dart';
import 'package:expense_tracker/repositories/tag_repository.dart';
import 'package:expense_tracker/screens/statement_import/import_row_sheet.dart';
import 'package:expense_tracker/services/preferences_service.dart';
import 'package:expense_tracker/services/schema_capabilities.dart';
import 'package:expense_tracker/services/statement_import/statement_engine.dart';

class _Engine implements StatementEngine {
  final List<(String, Map<String, Object?>)> calls = <(String, Map<String, Object?>)>[];

  @override
  Future<Object?> call(String name, Map<String, Object?> args) async {
    calls.add((name, args));
    return switch (name) {
      'kindsFor' => args['type'] == 'debit'
          ? <Object?>['expense', 'transfer']
          : <Object?>['income', 'refund', 'transfer'],
      'reduce' => <Object?>[],
      'view' => <String, Object?>{'summary': <String, Object?>{}, 'rows': <Object?>[]},
      'recheck' => <Object?>[],
      'sessionRange' => null,
      _ => null,
    };
  }

  @override
  Future<PickedStatementFile?> pickFile() async => null;

  @override
  Future<void> release(String token) async {}
}

/// The user's tags as the database has them — some added on the web.
class _Tags extends TagRepository {
  const _Tags(super.client);

  @override
  Future<List<Tag>> fetchTags(String userId) async => const <Tag>[
        Tag(id: 't1', name: 'Food'),
        Tag(id: 't2', name: 'Groceries'),
        Tag(id: 't3', name: 'Family'),
      ];
}

const List<BankAccount> _accounts = <BankAccount>[
  BankAccount(id: 'a1', userId: 'u1', bankName: 'Airtel Payments Bank', nickname: 'Airtel Payments Bank wallet', last4: '9714'),
  BankAccount(id: 'a2', userId: 'u1', bankName: 'HDFC Bank', nickname: 'HDFC Salary Account', last4: '6459'),
  BankAccount(id: 'a3', userId: 'u1', bankName: 'Indian Bank', nickname: 'Indian Bank Savings', last4: '4462'),
];

ImportRow _paytmRow({String kind = 'expense', Map<String, Object?>? target}) => ImportRow(
      <String, Object?>{
        'id': 'p1:0',
        'sourceStatementId': 'p1',
        'transactionDate': '2026-09-12',
        'description': 'Paid to Corner Cafe',
        'rawDescription': 'Paid to Corner Cafe',
        'amount': 249,
        'transactionType': 'debit',
        'kind': kind,
        'categoryId': null,
        'counterparty': 'Corner Cafe',
        'reference': '600012345678',
        'upiId': 'cornercafe@okaxis',
        'transactionTime': '13:05',
        'notes': 'Lunch with the team',
        'tags': <Object?>['food', 'office'],
        'sourceAccount': 'Unknown Bank - 99',
        'accountStatus': 'unmatched',
        'bankAccountId': '',
        if (target != null) 'transferTarget': target,
        'selected': true,
        'issues': <Object?>[],
      },
      const <String, Object?>{'problem': 'account'},
    );

void main() {
  late SupabaseClient client;
  late _Engine engine;
  late StatementImportProvider import;
  late PreferencesService preferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    preferences = await PreferencesService.create();
    client = SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    engine = _Engine();
    import = StatementImportProvider(
      engine: engine,
      expenses: ExpenseRepository(client),
      income: IncomeRepository(client),
      ledger: LedgerRepository(client),
      tags: TagRepository(client),
    )..begin(
        userId: 'u1',
        account: _accounts.first,
        accounts: _accounts,
        categories: const <ExpenseCategory>[],
        cards: const <CreditCard>[],
      );
    SchemaCapabilities.debugReset();
    SchemaCapabilities.debugOverride(transfers: true, tags: true, creditCards: true);
  });

  tearDown(SchemaCapabilities.debugReset);

  /// [opened]: the sheet is pushed over a page, as the review opens it, so
  /// Done has somewhere to pop to.
  Future<void> pump(WidgetTester tester, ImportRow row, double width,
      {bool opened = false}) async {
    tester.view.physicalSize = Size(width * 2, 720 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ExpenseRepository expenses = ExpenseRepository(client);
    final LedgerRepository ledger = LedgerRepository(client);
    await tester.pumpWidget(MultiProvider(
      providers: <ChangeNotifierProvider<dynamic>>[
        ChangeNotifierProvider<StatementImportProvider>.value(value: import),
        ChangeNotifierProvider<CategoryProvider>(
          create: (_) => CategoryProvider(CategoryRepository(client)),
        ),
        ChangeNotifierProvider<CreditCardProvider>(
          create: (_) => CreditCardProvider(
            repository: CreditCardRepository(client, expenses: expenses, ledger: ledger),
            ledger: ledger,
          ),
        ),
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(
            repository: ProfileRepository(client),
            preferences: preferences,
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: opened
            ? Builder(
                builder: (BuildContext context) => TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => Scaffold(body: ImportRowSheet(row: row)),
                  )),
                  child: const Text('Open'),
                ),
              )
            : Scaffold(body: ImportRowSheet(row: row)),
      ),
    ));
    await tester.pumpAndSettle();
    if (opened) {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }
  }

  for (final double width in <double>[320, 360, 411]) {
    testWidgets('a Paytm row shows its account, time, note, tags and UPI '
        'details at $width dp', (WidgetTester tester) async {
      await pump(tester, _paytmRow(), width);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Paid from'), findsOneWidget);
      expect(find.text('Choose one'), findsOneWidget);
      expect(find.text('The statement says: Unknown Bank - 99'), findsOneWidget);
      expect(find.text('1:05 PM'), findsOneWidget);
      expect(find.text('Lunch with the team'), findsOneWidget);
      expect(find.text('#food'), findsOneWidget);
      expect(find.text('#office'), findsOneWidget);

      // The sheet's own list, not a text field's inner scroller.
      await tester.scrollUntilVisible(
        find.text('UPI Ref No: 600012345678'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('UPI ID: cornercafe@okaxis'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a self transfer offers your other accounts, a card bill and cash',
      (WidgetTester tester) async {
    await pump(
      tester,
      _paytmRow(kind: 'transfer', target: <String, Object?>{'type': 'account', 'accountId': 'a2'}),
      360,
    );
    expect(find.textContaining('Transfer to'), findsOneWidget);
    expect(find.text('HDFC Salary Account •••• 6459'), findsNWidgets(2),
        reason: 'once to choose the row\'s account, once as the transfer target');
    expect(find.text('Cash or other'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  ImportRow possibleRow({String? decision}) => ImportRow(
        <String, Object?>{
          ..._paytmRow().json,
          'bankAccountId': 'a1',
          'accountStatus': 'matched',
          'duplicate': <String, Object?>{'type': 'possible', 'entryId': 'e1'},
        },
        <String, Object?>{
          'possible': true,
          'unchecked': decision == null,
          'decision': decision,
          'duplicateText': decision == null
              ? 'Possible duplicate. Looks like "Lunch", an expense you recorded on 10 Sept 2026. Same amount, 2 days apart. Is it the same payment?'
              : 'You marked this as the same as "Lunch", so it is left out.',
        },
      );

  for (final double width in <double>[320, 360]) {
    testWidgets('a possible duplicate asks whether it is the same payment at $width dp',
        (WidgetTester tester) async {
      await pump(tester, possibleRow(), width);
      expect(find.textContaining('Possible duplicate.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text("Yes, it's a duplicate"));
      await tester.pumpAndSettle();
      final Map<String, Object?> action = engine.calls
          .lastWhere(((String, Map<String, Object?>) c) => c.$1 == 'reduce')
          .$2['action']! as Map<String, Object?>;
      expect(action, <String, Object?>{'type': 'decideDuplicate', 'id': 'p1:0', 'decision': 'duplicate'});

      await tester.tap(find.text('No, keep it'));
      await tester.pumpAndSettle();
      expect(
        engine.calls.where(((String, Map<String, Object?>) c) => c.$1 == 'reduce').last.$2['action'],
        <String, Object?>{'type': 'decideDuplicate', 'id': 'p1:0', 'decision': 'notDuplicate'},
      );
    });
  }

  testWidgets('an answered duplicate can be changed', (WidgetTester tester) async {
    await pump(tester, possibleRow(decision: 'duplicate'), 360);
    expect(find.text("Yes, it's a duplicate"), findsNothing);
    await tester.tap(find.text('Change answer'));
    await tester.pumpAndSettle();
    expect(
      engine.calls.where(((String, Map<String, Object?>) c) => c.$1 == 'reduce').last.$2['action'],
      <String, Object?>{'type': 'decideDuplicate', 'id': 'p1:0', 'decision': null},
    );
  });

  testWidgets('saving without an account says which one to choose',
      (WidgetTester tester) async {
    await pump(tester, _paytmRow(), 360);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Choose the account it was paid from.'), findsOneWidget);
    expect(engine.calls.where(((String, Map<String, Object?>) c) => c.$1 == 'reduce'), isEmpty);
  });

  // Migration 019: money received for a friend, recorded but never income.
  ImportRow incomeRow({bool personal = true}) => ImportRow(
        <String, Object?>{
          'id': 's1:3',
          'transactionDate': '2026-09-14',
          'description': 'From Arun',
          'amount': 1500,
          'transactionType': 'credit',
          'kind': 'income',
          'bankAccountId': 'a1',
          'selected': true,
          if (!personal) 'isPersonal': false,
        },
        const <String, Object?>{},
      );

  Map<String, Object?> lastPatch() =>
      (engine.calls.lastWhere(((String, Map<String, Object?>) c) => c.$1 == 'reduce').$2['action']!
          as Map<String, Object?>)['patch']! as Map<String, Object?>;

  testWidgets('"Whose money?" is offered only once migration 019 is in place',
      (WidgetTester tester) async {
    await pump(tester, incomeRow(), 360);
    expect(find.text('Whose money?'), findsNothing);

    SchemaCapabilities.debugOverride(personal: true);
    await pump(tester, incomeRow(), 360);
    expect(find.text('Whose money?'), findsOneWidget);
    expect(find.text('Mine'), findsOneWidget);
    expect(find.text('For someone else'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('"For someone else" goes to the row as non-personal',
      (WidgetTester tester) async {
    SchemaCapabilities.debugOverride(personal: true);
    await pump(tester, incomeRow(), 320, opened: true);
    await tester.ensureVisible(find.text('For someone else'));
    await tester.tap(find.text('For someone else'));
    await tester.pumpAndSettle();
    expect(find.textContaining('left out of your income, spending'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(lastPatch(), <String, Object?>{'isPersonal': false});
    expect(tester.takeException(), isNull);
  });

  testWidgets('recording it as something else makes it personal again',
      (WidgetTester tester) async {
    SchemaCapabilities.debugOverride(personal: true);
    await pump(tester, incomeRow(personal: false), 360, opened: true);
    await tester.tap(find.text('Refund'));
    await tester.pumpAndSettle();
    expect(find.text('Whose money?'), findsNothing);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(lastPatch(), <String, Object?>{'kind': 'refund', 'isPersonal': true});
  });

  testWidgets("the user's existing tags are offered, and reused with their spelling",
      (WidgetTester tester) async {
    import = StatementImportProvider(
      engine: engine,
      expenses: ExpenseRepository(client),
      income: IncomeRepository(client),
      ledger: LedgerRepository(client),
      tags: _Tags(client),
    )..begin(
        userId: 'u1',
        account: _accounts.first,
        accounts: _accounts,
        categories: const <ExpenseCategory>[],
        cards: const <CreditCard>[],
      );
    await pump(tester, _paytmRow(), 360);
    // "food" is already on the row, so only the others are offered.
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Family'), findsOneWidget);
    expect(find.text('Food'), findsNothing);

    await tester.ensureVisible(find.text('Groceries'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    expect(find.text('#Groceries'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Add tags'), 'family');
    await tester.pumpAndSettle();
    expect(find.text('Family'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Savings in Record as: into a tracked savings account it is a transfer;
  // somewhere not tracked here, an expense in the Savings category.
  const List<BankAccount> withSavings = <BankAccount>[
    BankAccount(id: 'a2', userId: 'u1', bankName: 'HDFC Bank', nickname: 'Salary Account', last4: '6459'),
    BankAccount(id: 'a3', userId: 'u1', bankName: 'Indian Bank', nickname: 'Savings Account', last4: '4462', isSavings: true),
  ];
  const ExpenseCategory savingsCategory =
      ExpenseCategory(id: 'c-save', userId: 'u1', name: 'Savings');

  ImportRow salaryRow({String kind = 'expense', Map<String, Object?>? target, String? categoryId}) => ImportRow(
        <String, Object?>{
          'id': 's2:4',
          'transactionDate': '2026-12-02',
          'description': 'UPI-MR BALAMURUGANS-INCENTIVE',
          'rawDescription': 'UPI-MR BALAMURUGANS-INCENTIVE',
          'amount': 20000,
          'transactionType': 'debit',
          'kind': kind,
          'categoryId': categoryId,
          'bankAccountId': 'a2',
          'accountStatus': 'matched',
          if (target != null) 'transferTarget': target,
          'selected': true,
          'issues': <Object?>[],
        },
        const <String, Object?>{},
      );

  void beginWith(List<BankAccount> accounts, List<ExpenseCategory> categories) => import.begin(
        userId: 'u1',
        account: _accounts.first,
        accounts: accounts,
        categories: categories,
        cards: const <CreditCard>[],
      );

  testWidgets('Savings moves the money into the savings account as a transfer',
      (WidgetTester tester) async {
    SchemaCapabilities.debugOverride(savingsAccounts: true);
    beginWith(withSavings, const <ExpenseCategory>[]);
    await pump(tester, salaryRow(), 360, opened: true);
    await tester.tap(find.text('Savings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Put into'), findsOneWidget);
    expect(find.textContaining('Moved into your savings account'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(lastPatch()['kind'], 'transfer');
    expect(lastPatch()['transferTarget'], <String, Object?>{'type': 'account', 'accountId': 'a3'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('a transfer into a savings account opens with Savings picked',
      (WidgetTester tester) async {
    SchemaCapabilities.debugOverride(savingsAccounts: true);
    beginWith(withSavings, const <ExpenseCategory>[]);
    await pump(
      tester,
      salaryRow(kind: 'transfer', target: <String, Object?>{'type': 'account', 'accountId': 'a3'}),
      360,
    );
    expect(find.textContaining('Put into'), findsOneWidget);
    expect(find.textContaining('Transfer to'), findsNothing);
  });

  testWidgets('without a savings account, Savings is an expense in the Savings category',
      (WidgetTester tester) async {
    beginWith(_accounts, const <ExpenseCategory>[savingsCategory]);
    await pump(tester, salaryRow(), 360, opened: true);
    await tester.tap(find.text('Savings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Recorded in the Savings category'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(lastPatch()['categoryId'], 'c-save');
    expect(lastPatch().containsKey('kind'), isFalse, reason: 'it stays an expense');
  });
}
