// Repayments that differ from what is owed (migration 024), the card's
// outstanding confirmed on any day (023 reused), and the bank balance
// adjustments (021) seen from the figures the phone shows. Every figure is
// invented except the ₹9,841.00 / ₹9,839.44 pair of the user's screenshot.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/core/utils/date_utils.dart';
import 'package:expense_tracker/core/utils/formatters.dart';
import 'package:expense_tracker/core/utils/money.dart';
import 'package:expense_tracker/models/bank_account.dart';
import 'package:expense_tracker/models/card_statement.dart';
import 'package:expense_tracker/models/credit_card.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/models/ledger_entry.dart';
import 'package:expense_tracker/models/movement_treatment.dart';
import 'package:expense_tracker/models/receivable.dart';
import 'package:expense_tracker/providers/category_provider.dart';
import 'package:expense_tracker/providers/credit_card_provider.dart';
import 'package:expense_tracker/providers/receivable_provider.dart';
import 'package:expense_tracker/providers/settings_provider.dart';
import 'package:expense_tracker/providers/statement_import_provider.dart';
import 'package:expense_tracker/repositories/bank_account_repository.dart';
import 'package:expense_tracker/repositories/category_repository.dart';
import 'package:expense_tracker/repositories/credit_card_repository.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/income_repository.dart';
import 'package:expense_tracker/repositories/ledger_repository.dart';
import 'package:expense_tracker/repositories/profile_repository.dart';
import 'package:expense_tracker/repositories/receivable_repository.dart';
import 'package:expense_tracker/repositories/tag_repository.dart';
import 'package:expense_tracker/screens/cards/outstanding_adjustment_sheet.dart';
import 'package:expense_tracker/screens/statement_import/import_row_sheet.dart';
import 'package:expense_tracker/services/preferences_service.dart';
import 'package:expense_tracker/services/schema_capabilities.dart';
import 'package:expense_tracker/services/statement_import/statement_engine.dart';

DateTime d(int month, int day, [int year = 2026]) => DateTime(year, month, day);
String money(double v) => Formatters.currency(v);

SupabaseClient _client() => SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

/// Princy's EMI claim: one instalment of ₹9,839.44 billed, nothing back yet.
ClaimSummary princy({double accepted = 0, double waived = 0, List<ClaimRepayment> repayments = const <ClaimRepayment>[]}) =>
    summariseClaims(
      receivables: <Receivable>[
        Receivable(
          id: 'r1',
          userId: 'u1',
          person: 'Princy',
          emiPlanId: 'p1',
          acceptedOverpayment: accepted,
          waivedShortfall: waived,
        ),
      ],
      sources: <String, ClaimSource>{
        'r1': ClaimSource(
          date: d(11, 1),
          amount: 9839.44,
          title: 'EMI · Iphone 17',
          cardId: 'c1',
          emiPlanId: 'p1',
          installments: <EmiClaimInstallment>[EmiClaimInstallment(date: d(11, 20), amount: 9839.44)],
        ),
      },
      repayments: repayments,
      today: d(12, 1),
    ).single;

ClaimRepayment repaid(double amount) => ClaimRepayment(
      entryId: 'e-$amount',
      receivableId: 'r1',
      accountId: 'a1',
      amount: amount,
      date: d(11, 24),
    );

class _Engine implements StatementEngine {
  final List<(String, Map<String, Object?>)> calls = <(String, Map<String, Object?>)>[];

  @override
  Future<Object?> call(String name, Map<String, Object?> args) async {
    calls.add((name, args));
    return switch (name) {
      'kindsFor' => args['type'] == 'debit'
          ? <Object?>['expense', 'transfer']
          : <Object?>['income', 'refund', 'transfer', 'reimbursement'],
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

class _Claims extends ReceivableProvider {
  _Claims(this._list) : super(ReceivableRepository(_client()));

  final List<ClaimSummary> _list;

  @override
  List<ClaimSummary> get claims => _list;
}

/// The bank row of the screenshot: ₹9,841.00 from Princy, a repayment of her EMI.
ImportRow repaymentRow({bool accept = false, String? error}) => ImportRow(
      <String, Object?>{
        'id': 's1:0',
        'sourceStatementId': 's1',
        'transactionDate': '2026-11-24',
        'description': 'PRINCY',
        'rawDescription': 'PRINCY',
        'amount': 9841,
        'transactionType': 'credit',
        'kind': 'reimbursement',
        'person': 'Princy',
        'counterparty': 'Princy',
        'settles': <String, Object?>{
          'type': 'claim',
          'receivableId': 'r1',
          'left': 9839.44,
          'allowance': 1,
          if (accept) 'acceptDifference': true,
        },
        'bankAccountId': 'a1',
        'selected': true,
        'issues': <Object?>[],
        if (error != null) 'importError': <String, Object?>{'message': error},
      },
      const <String, Object?>{},
    );

const CreditCard card = CreditCard(
  id: 'c1',
  userId: 'u1',
  cardName: 'ICICI Amazon Pay',
  issuer: 'ICICI',
  last4: '2008',
  creditLimit: 371000,
  statementDay: 20,
  paymentDueDay: 8,
  openingOutstanding: 1000,
);

CardEntry purchase(String id, double amount, DateTime date) => CardEntry.fromExpense(Expense(
      id: id,
      userId: 'u1',
      amount: amount,
      expenseDate: date,
      categoryId: 'food',
      creditCardId: 'c1',
    ))!;

CardEntry adjustmentRow(String id, double amount, DateTime date,
        {LedgerDirection direction = LedgerDirection.debit, String description = 'Statement adjustment'}) =>
    CardEntry.fromCardTransaction(CardTransaction(
      id: 't-$id',
      userId: 'u1',
      cardId: 'c1',
      kind: CardTransactionKind.adjustment,
      direction: direction,
      amount: amount,
      txnDate: date,
      statementDate: date,
      description: description,
      statementAdjustmentId: id,
    ));

// ---------------------------------------------------------------------------
// A bank account's ledger with the one row the database keeps behind each
// balance adjustment (021): equal to the target minus everything before the
// adjustment's point (earlier days, and that day's rows recorded before it).
// ---------------------------------------------------------------------------

class BalancePoint {
  BalancePoint(this.on, this.at, this.target);

  final DateTime on;
  final DateTime at;
  final double target;
}

List<LedgerEntry> reanchored(BankAccount account, List<LedgerEntry> ordinary, List<BalancePoint> adjustments) {
  final List<LedgerEntry> rows = List<LedgerEntry>.of(ordinary);
  final List<BalancePoint> sorted = List<BalancePoint>.of(adjustments)
    ..sort((BalancePoint a, BalancePoint b) => a.on.compareTo(b.on) != 0 ? a.on.compareTo(b.on) : a.at.compareTo(b.at));
  for (int i = 0; i < sorted.length; i++) {
    final BalancePoint a = sorted[i];
    bool before(LedgerEntry e) =>
        e.txnDate.isBefore(a.on) || (e.txnDate == a.on && !e.createdAt!.isAfter(a.at));
    final int net = rows.where(before).fold<int>(0, (int s, LedgerEntry e) => s + toCents(e.signedAmount));
    final int diff = toCents(a.target) - toCents(account.openingBalance) - net;
    if (diff == 0) continue;
    rows.add(LedgerEntry(
      id: 'adj-$i',
      userId: 'u1',
      accountId: account.id,
      direction: diff > 0 ? LedgerDirection.credit : LedgerDirection.debit,
      amount: diff.abs() / 100,
      txnDate: a.on,
      createdAt: a.at,
      description: 'Balance adjustment',
      balanceAdjustmentId: 'b$i',
    ));
  }
  return rows;
}

LedgerEntry movement(String id, double amount, DateTime date, DateTime recorded,
        {bool credit = false, String? cardId}) =>
    LedgerEntry(
      id: id,
      userId: 'u1',
      accountId: 'a1',
      direction: credit ? LedgerDirection.credit : LedgerDirection.debit,
      amount: amount,
      txnDate: date,
      createdAt: recorded,
      creditCardId: cardId,
    );

double balanceOf(BankAccount account, List<LedgerEntry> rows) => BankAccountRepository.balancesFrom(
      <BankAccount>[account],
      <Map<String, dynamic>>[
        for (final LedgerEntry e in rows)
          <String, dynamic>{'account_id': e.accountId, 'direction': e.direction.wire, 'amount': e.amount},
      ],
    ).single.currentBalance;

void main() {
  group('repayment differences (024)', () {
    test('without an accepted difference, ₹9,841.00 for ₹9,839.44 is too much', () {
      final ClaimSummary claim = princy();
      expect(claim.allowance, 1);
      final RepaymentDifference diff = repaymentDifference(9841, amountLeft(claim), claim.allowance);
      expect(diff.kind, RepaymentDifferenceKind.over);
      expect(diff.difference, closeTo(1.56, 0.001));
      expect(repaymentProblem(claim, 9841), RepaymentProblem.tooMuch);
    });

    test('an accepted overpayment settles the claim instead of overpaying it', () {
      final ClaimSummary claim = princy(accepted: 0.56, repayments: <ClaimRepayment>[repaid(9841)]);
      // 9,841.00 − 9,839.44 = 1.56: ₹1 rounding + ₹0.56 accepted — as the SQL allowance.
      expect(claim.allowance, closeTo(1.56, 0.001));
      expect(claim.status, ClaimStatus.settled);
      expect(acceptedDifferenceLabel(claim, money), 'Settled · ₹0.56 extra accepted');
      // The same repayment again is still too much.
      expect(repaymentProblem(claim, 9841), RepaymentProblem.settled);
    });

    test('a waived shortfall settles a claim repaid a little short', () {
      final ClaimSummary claim = princy(waived: 0.44, repayments: <ClaimRepayment>[repaid(9839)]);
      expect(claim.outstanding, 0);
      expect(claim.status, ClaimStatus.settled);
      expect(acceptedDifferenceLabel(claim, money), 'Settled · ₹0.44 waived');
    });

    test('approximately the same: within ₹10 or 1% of what is owed', () {
      expect(isApproximate(9841, 9839.44), isTrue);
      expect(isApproximate(9849.44, 9839.44), isTrue); // ₹10
      expect(isApproximate(9935, 9839.44), isTrue); // 1% ≈ ₹98
      expect(isApproximate(9940, 9839.44), isFalse);
      expect(isApproximate(509, 500), isTrue);
      expect(isApproximate(511, 500), isFalse);
    });

    test('the approval says what happens to the difference', () {
      final ({String title, String message, String action}) over =
          acceptDifferenceText(person: 'Princy', amount: 9841, owed: 9839.44, format: money);
      expect(over.title, 'Accept the difference?');
      expect(over.message,
          'Princy sent ₹9,841.00, ₹1.56 more than the ₹9,839.44 owed. Record the full ₹9,841.00 as the '
          'repayment and mark it settled? The extra is not income.');
      expect(over.action, 'Accept difference');
      final ({String title, String message, String action}) short =
          acceptDifferenceText(person: 'Princy', amount: 9839, owed: 9839.44, format: money);
      expect(short.message,
          'Princy sent ₹9,839.00, ₹0.44 less than the ₹9,839.44 owed. Record it and mark the rest as waived?');
      expect(short.action, 'Waive and settle');
    });

    test('the treatment carries accept_difference only when accepted', () {
      expect(repaymentTreatment('r1'), <String, Object?>{'type': 'settlement', 'receivable_id': 'r1'});
      expect(repaymentTreatment('r1', acceptDifference: true),
          <String, Object?>{'type': 'settlement', 'receivable_id': 'r1', 'accept_difference': true});
    });

    test('a movement edit sees the claim as owed less what was waived', () {
      final List<SettleOption> options = claimOptions(
        claims: <ClaimSummary>[princy(waived: 0.44)],
        current: null,
        excludeEntryId: null,
        currency: 'INR',
      );
      expect(options.single.principal, closeTo(9839.00, 0.001));
      expect(leftAfter(options.single, 9839), 0);
    });

    test('a refused import row says the difference can be accepted', () {
      SchemaCapabilities.debugReset();
      SchemaCapabilities.debugOverride(treatments: true, repaymentDifferences: true);
      addTearDown(SchemaCapabilities.debugReset);
      final ImportRow row = repaymentRow(
          error: 'Only 9839.44 is still owed on this. The repayment may already be recorded.');
      expect(row.isOwedRefusal, isTrue);
      expect(row.importError!.reason,
          'Could not be saved: Only 9839.44 is still owed on this. The repayment may already be '
          'recorded. Open it to accept the difference');
      expect(repaymentRow(accept: true).acceptDifference, isTrue);
    });

    test('the column is read only once the migration is in', () {
      final Receivable r = Receivable.fromMap(<String, dynamic>{
        'id': 'r1',
        'user_id': 'u1',
        'person': 'Princy',
        'accepted_overpayment': 0.56,
        'waived_shortfall': '0',
      });
      expect(r.acceptedOverpayment, 0.56);
      expect(r.waivedShortfall, 0);
    });
  });

  group('the import row editor', () {
    late _Engine engine;
    late StatementImportProvider import;
    late PreferencesService preferences;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      preferences = await PreferencesService.create();
      final SupabaseClient client = _client();
      engine = _Engine();
      import = StatementImportProvider(
        engine: engine,
        expenses: ExpenseRepository(client),
        income: IncomeRepository(client),
        ledger: LedgerRepository(client),
        tags: TagRepository(client),
      )..begin(
          userId: 'u1',
          account: const BankAccount(id: 'a1', userId: 'u1', bankName: 'HDFC', nickname: 'Salary Account'),
          accounts: const <BankAccount>[BankAccount(id: 'a1', userId: 'u1', bankName: 'HDFC', nickname: 'Salary Account')],
          categories: const <ExpenseCategory>[],
          cards: const <CreditCard>[],
        );
      SchemaCapabilities.debugReset();
      SchemaCapabilities.debugOverride(transfers: true, treatments: true, creditCards: true, repaymentDifferences: true);
    });

    tearDown(SchemaCapabilities.debugReset);

    Future<void> pump(WidgetTester tester, ImportRow row) async {
      tester.view.physicalSize = const Size(360 * 2, 720 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final SupabaseClient client = _client();
      final ExpenseRepository expenses = ExpenseRepository(client);
      final LedgerRepository ledger = LedgerRepository(client);
      await tester.pumpWidget(MultiProvider(
        providers: <ChangeNotifierProvider<dynamic>>[
          ChangeNotifierProvider<StatementImportProvider>.value(value: import),
          ChangeNotifierProvider<CategoryProvider>(create: (_) => CategoryProvider(CategoryRepository(client))),
          ChangeNotifierProvider<CreditCardProvider>(
            create: (_) => CreditCardProvider(
              repository: CreditCardRepository(client, expenses: expenses, ledger: ledger),
              ledger: ledger,
            ),
          ),
          ChangeNotifierProvider<ReceivableProvider>(create: (_) => _Claims(<ClaimSummary>[princy()])),
          ChangeNotifierProvider<SettingsProvider>(
            create: (_) => SettingsProvider(repository: ProfileRepository(client), preferences: preferences),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => Scaffold(body: ImportRowSheet(row: row)),
              )),
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    testWidgets('₹9,841.00 for ₹9,839.44 owed asks to accept the difference at 360 dp', (WidgetTester tester) async {
      await pump(tester, repaymentRow());
      final Finder line = find.text('Repays ₹1.56 more than Princy owes (₹9,839.44). Accept the difference?');
      await tester.scrollUntilVisible(line, 200, scrollable: find.byType(Scrollable).first);
      expect(line, findsOneWidget);
      expect(find.text('Accept difference'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('accepting it sends acceptDifference inside what the row pays back', (WidgetTester tester) async {
      await pump(tester, repaymentRow());
      final Finder toggle = find.text('Accept difference');
      await tester.scrollUntilVisible(toggle, 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      final Map<String, Object?> action = engine.calls
          .where(((String, Map<String, Object?>) c) => c.$1 == 'reduce')
          .map(((String, Map<String, Object?>) c) => c.$2['action'] as Map<String, Object?>)
          .last;
      final Map<String, Object?> patch = action['patch']! as Map<String, Object?>;
      expect((patch['settles']! as Map<String, Object?>)['acceptDifference'], isTrue);
      expect(patch.containsKey('acceptDifference'), isFalse);
    });

    testWidgets('without accepting, Done says to accept it', (WidgetTester tester) async {
      await pump(tester, repaymentRow());
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(
        find.text('This is more than is still owed on what it pays back. Accept the difference to '
            'record it, or choose something else.'),
        findsOneWidget,
      );
    });
  });

  group('card outstanding adjustments (023 on any day)', () {
    final CardStatementAdjustment bill = CardStatementAdjustment(
      id: 'adj-bill',
      cardId: 'c1',
      statementDate: d(11, 20),
      targetBalance: 16000,
      calculatedBalance: 15000,
      remarks: 'As per HDFC statement',
    );
    final CardStatementAdjustment outstanding = CardStatementAdjustment(
      id: 'adj-out',
      cardId: 'c1',
      statementDate: d(12, 1),
      targetBalance: 5200,
      calculatedBalance: 5000,
    );

    test('a statement date is a bill; any other day is the outstanding', () {
      expect(isBillAdjustment(bill, card), isTrue);
      expect(isBillAdjustment(outstanding, card), isFalse);
      expect(
        cardAdjustmentTitle(bill, card, statementDate: Formatters.dayMonthYear, day: (DateTime x) => Formatters.dayDate(x, today: d(12, 1))),
        'Bill · Statement of 20 Nov 2026',
      );
      expect(
        cardAdjustmentTitle(outstanding, card, statementDate: Formatters.dayMonthYear, day: (DateTime x) => Formatters.dayDate(x, today: d(12, 1))),
        'Outstanding · 1 Dec · Tuesday',
      );
      expect(cardAdjustmentSubtitle(bill, money), 'Set to ₹16,000.00 · app had ₹15,000.00 · As per HDFC statement');
      expect(cardAdjustmentSubtitle(outstanding, money), 'Set to ₹5,200.00 · app had ₹5,000.00');
      expect(adjustmentsOfCard(<CardStatementAdjustment>[bill, outstanding], 'c1').first.id, 'adj-out');
    });

    test('its row is listed as an outstanding adjustment', () {
      expect(cardEntryDisplayTitle(adjustmentRow('adj-out', 200, d(12, 1)), card), 'Outstanding adjustment');
      expect(
        cardEntryDisplayTitle(adjustmentRow('adj-out', 200, d(12, 1), description: 'Statement adjustment · card app'), card),
        'Outstanding adjustment · card app',
      );
      expect(cardEntryDisplayTitle(adjustmentRow('adj-bill', 1000, d(11, 20)), card), 'Statement adjustment');
    });

    test('it moves the outstanding, never the charges of the cycle', () {
      final List<CardEntry> entries = <CardEntry>[
        purchase('x1', 4000, d(11, 25)),
        adjustmentRow('adj-out', 200, d(12, 1)),
        purchase('x2', 300, d(12, 2)),
      ];
      final CardSummary summary = summariseCard(card, entries, d(12, 3));
      // 1,000 opening + 4,000 + 200 + 300.
      expect(summary.outstanding, 5500);
      // Charged so far this cycle (21 Nov – 20 Dec): the purchases only.
      expect(summary.unbilled, 4300);
      // The outstanding on 1 Dec is what was confirmed; the app's own figure leaves the row out.
      expect(cardOutstandingOn(card, entries, d(12, 1)), 5200);
      expect(appOutstandingOn(card, entries, d(12, 1)), 5000);
      // A purchase after it counts from the confirmed figure.
      expect(cardOutstandingOn(card, entries, d(12, 2)), 5500);
    });

    test('the live line says what the typed figure does', () {
      expect(billAdjustmentLine(5000, 5200, money, outstanding: true), 'Adds ₹200.00 to the outstanding');
      expect(billAdjustmentLine(5000, 4800, money, outstanding: true), 'Lowers the outstanding by ₹200.00');
      expect(billAdjustmentLine(5000, 5000, money, outstanding: true), 'Already matches');
    });

    group('screens', () {
      late PreferencesService preferences;

      setUp(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        preferences = await PreferencesService.create();
        SchemaCapabilities.debugReset();
        SchemaCapabilities.debugOverride(creditCards: true, cardStatementAdjustments: true);
      });

      tearDown(SchemaCapabilities.debugReset);

      Future<void> pump(WidgetTester tester, Widget child) async {
        tester.view.physicalSize = const Size(360 * 2, 720 * 2);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final SupabaseClient client = _client();
        await tester.pumpWidget(MultiProvider(
          providers: <ChangeNotifierProvider<dynamic>>[
            ChangeNotifierProvider<SettingsProvider>(
              create: (_) => SettingsProvider(repository: ProfileRepository(client), preferences: preferences),
            ),
            ChangeNotifierProvider<CreditCardProvider>(
              create: (_) => CreditCardProvider(
                repository: CreditCardRepository(client, expenses: ExpenseRepository(client), ledger: LedgerRepository(client)),
                ledger: LedgerRepository(client),
              ),
            ),
          ],
          child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: child)),
        ));
        await tester.pumpAndSettle();
      }

      testWidgets('Adjust outstanding shows the app figure and what the typed one does', (WidgetTester tester) async {
        await pump(tester, const OutstandingAdjustmentSheet(card: card));
        expect(find.text('Adjust outstanding'), findsOneWidget);
        expect(find.text('Outstanding in the app'), findsOneWidget);
        // No rows loaded: the opening outstanding.
        expect(find.text('₹1,000.00'), findsOneWidget);
        expect(find.text('The day your card app showed this outstanding'), findsOneWidget);
        expect(
          find.text('Purchases, bills and payments after this date count from this amount. No expense is added.'),
          findsOneWidget,
        );
        await tester.enterText(find.byKey(const ValueKey<String>('adjust-outstanding-amount')), '1200');
        await tester.pump();
        expect(find.text('Adds ₹200.00 to the outstanding'), findsOneWidget);
        await tester.enterText(find.byKey(const ValueKey<String>('adjust-outstanding-amount')), '1000');
        await tester.pump();
        expect(find.text('Already matches'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('an adjustment shows what was set and can be removed', (WidgetTester tester) async {
        await pump(tester, CardAdjustmentSheet(card: card, adjustment: outstanding));
        expect(find.text('Outstanding adjustment'), findsOneWidget);
        expect(find.text('Set to'), findsOneWidget);
        expect(find.text('₹5,200.00'), findsOneWidget);
        expect(find.text('App had'), findsOneWidget);
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        expect(find.text('Remove adjustment?'), findsOneWidget);
        expect(find.text('The card goes back to what its recorded rows add up to. No transaction is changed.'),
            findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  });

  group('bank balance adjustments (021) in the figures the phone shows', () {
    const BankAccount account = BankAccount(
      id: 'a1',
      userId: 'u1',
      bankName: 'HDFC',
      nickname: 'Salary Account',
      openingBalance: 7320.67,
    );
    // Everything up to 30 Nov recorded, then the balance set to the bank's ₹2,000 on 30 Nov.
    final List<LedgerEntry> history = <LedgerEntry>[
      movement('m1', 50000, d(11, 1), d(11, 1, 2026), credit: true),
      movement('m2', 1200, d(11, 5), d(11, 5)),
      movement('m3', 9862.38, d(11, 10), d(11, 10), cardId: 'c1'),
    ];
    final BalancePoint adjusted = BalancePoint(d(11, 30), DateTime(2026, 11, 30, 21), 2000);

    test('the adjusted balance is the bank figure', () {
      expect(balanceOf(account, reanchored(account, history, <BalancePoint>[adjusted])), 2000);
    });

    test('income, expenses and card bills after it count from the adjusted balance', () {
      final List<LedgerEntry> later = <LedgerEntry>[
        ...history,
        movement('n1', 30000, d(12, 1), d(12, 1, 2026), credit: true),
        movement('n2', 450, d(12, 1), DateTime(2026, 12, 1, 10)),
        movement('n3', 15911.37, d(12, 2), d(12, 2), cardId: 'c1'), // a card bill from the bank
      ];
      final List<LedgerEntry> rows = reanchored(account, later, <BalancePoint>[adjusted]);
      expect(balanceOf(account, rows), closeTo(2000 + 30000 - 450 - 15911.37, 0.001));
      // The running balance on the account statement reaches the same figure,
      // and passes through ₹2,000 at the adjustment.
      final AccountStatement statement = buildStatement(openingBalance: account.openingBalance, entries: rows);
      expect(statement.rows.first.balanceAfter, closeTo(balanceOf(account, rows), 0.001));
      final StatementRow atAdjustment =
          statement.rows.firstWhere((StatementRow r) => r.entry.isBalanceAdjustment);
      expect(atAdjustment.balanceAfter, closeTo(2000, 0.001));
    });

    test('a row dated before it, recorded later, does not move the balance', () {
      final List<LedgerEntry> late = <LedgerEntry>[
        ...history,
        movement('late', 640, d(11, 20), d(12, 1)), // a forgotten 20 Nov expense, typed on 1 Dec
      ];
      expect(balanceOf(account, reanchored(account, late, <BalancePoint>[adjusted])), 2000);
    });

    test('a same-day row recorded after it counts', () {
      final List<LedgerEntry> sameDay = <LedgerEntry>[
        ...history,
        movement('evening', 300, d(11, 30), DateTime(2026, 11, 30, 22)),
      ];
      expect(balanceOf(account, reanchored(account, sameDay, <BalancePoint>[adjusted])), 1700);
    });

    test('changing the opening balance keeps the adjusted balance', () {
      final BankAccount edited = account.copyWith(openingBalance: 10000);
      expect(balanceOf(edited, reanchored(edited, history, <BalancePoint>[adjusted])), 2000);
    });

    test('a later adjustment counts from the earlier one', () {
      final List<LedgerEntry> later = <LedgerEntry>[
        ...history,
        movement('n1', 500, d(12, 3), d(12, 3)),
      ];
      final List<LedgerEntry> rows = reanchored(account, later, <BalancePoint>[
        adjusted,
        BalancePoint(d(12, 5), DateTime(2026, 12, 5, 9), 1400),
      ]);
      expect(balanceOf(account, rows), 1400);
      expect(AppDateUtils.toDateString(rows.where((LedgerEntry e) => e.isBalanceAdjustment).last.txnDate), '2026-12-05');
    });
  });
}
