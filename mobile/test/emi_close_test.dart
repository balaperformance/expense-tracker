// Closing an EMI plan (migration 025): its status (running, every instalment
// in, completed, closed early), what closing and reopening write, and that a
// closed plan is no longer offered for new instalments while its history and
// claim stay. Nothing touches a database.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/core/utils/date_utils.dart';
import 'package:expense_tracker/models/card_statement.dart';
import 'package:expense_tracker/models/credit_card.dart';
import 'package:expense_tracker/models/emi_plan.dart';
import 'package:expense_tracker/models/emi_reimbursement.dart';
import 'package:expense_tracker/models/receivable.dart';
import 'package:expense_tracker/providers/credit_card_provider.dart';
import 'package:expense_tracker/repositories/credit_card_repository.dart';
import 'package:expense_tracker/repositories/emi_plan_repository.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/ledger_repository.dart';
import 'package:expense_tracker/screens/cards/emi_close_sheet.dart';
import 'package:expense_tracker/services/schema_capabilities.dart';

EmiPlan plan({
  String id = 'p1',
  String title = 'Home loan',
  String? cardId,
  int? tenureMonths,
  double? pendingAmount,
  String? person,
  bool isClosed = false,
  DateTime? closedOn,
  String? closeReason,
}) =>
    EmiPlan(
      id: id,
      userId: 'u1',
      title: title,
      cardId: cardId,
      bankAccountId: 'a1',
      tenureMonths: tenureMonths,
      pendingAmount: pendingAmount,
      person: person,
      isClosed: isClosed,
      closedOn: closedOn,
      closeReason: closeReason,
    );

SupabaseClient _client() => SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

void main() {
  tearDown(SchemaCapabilities.debugReset);

  group('status', () {
    test('a running plan is active', () {
      expect(emiStatus(plan(tenureMonths: 12), monthsDone: 3), EmiStatus.active);
      expect(emiStatus(plan()), EmiStatus.active);
      expect(emiStatusLabel(plan(), EmiStatus.active), 'Active');
    });

    test('every month of the tenure billed or paid: all instalments paid', () {
      expect(emiStatus(plan(tenureMonths: 12), monthsDone: 12), EmiStatus.allPaid);
      expect(emiStatus(plan(tenureMonths: 6), monthsDone: 6), EmiStatus.allPaid);
      expect(emiStatusLabel(plan(), EmiStatus.allPaid), 'All instalments paid');
    });

    test('nothing left of the pending amount: all instalments paid', () {
      expect(emiStatus(plan(pendingAmount: 50000), pendingLeft: 0), EmiStatus.allPaid);
      expect(emiStatus(plan(pendingAmount: 50000), pendingLeft: 1200), EmiStatus.active);
      // No pending amount was given: nothing to have run out.
      expect(emiStatus(plan(), pendingLeft: null), EmiStatus.active);
    });

    test('closed as completed, settled early, cancelled, or before 025', () {
      final EmiPlan completed = plan(isClosed: true, closeReason: 'completed', closedOn: DateTime(2026, 12, 1));
      final EmiPlan settled = plan(isClosed: true, closeReason: 'settled', closedOn: DateTime(2026, 12, 1));
      final EmiPlan cancelled = plan(isClosed: true, closeReason: 'cancelled');
      final EmiPlan old = plan(isClosed: true);
      expect(emiStatus(completed), EmiStatus.completed);
      expect(emiStatus(settled), EmiStatus.closed);
      expect(emiStatusLabel(completed, emiStatus(completed)), 'Completed');
      expect(emiStatusLabel(settled, emiStatus(settled)), 'Closed · settled early');
      expect(emiStatusLabel(cancelled, emiStatus(cancelled)), 'Closed · cancelled');
      expect(emiStatusLabel(old, emiStatus(old)), 'Closed');
      // A closed plan stays closed whatever its months say.
      expect(emiStatus(plan(isClosed: true, tenureMonths: 12), monthsDone: 3), EmiStatus.closed);
    });

    test('the closed line carries the date when there is one', () {
      String date(DateTime d) => '${d.day}/${d.month}';
      expect(
        emiClosedLine(plan(isClosed: true, closeReason: 'completed', closedOn: DateTime(2026, 12, 1)), date),
        'Completed · 1/12',
      );
      expect(
        emiClosedLine(plan(isClosed: true, closeReason: 'settled', closedOn: DateTime(2026, 11, 5)), date),
        'Closed · settled early · 5/11',
      );
      expect(emiClosedLine(plan(isClosed: true), date), 'Closed');
    });
  });

  group('what is stored', () {
    test('a save never writes when or why a plan was closed', () {
      final Map<String, dynamic> saved =
          plan(isClosed: true, closedOn: DateTime(2026, 12, 1), closeReason: 'settled').toWriteMap();
      expect(saved['is_closed'], isTrue);
      expect(saved.containsKey('closed_on'), isFalse);
      expect(saved.containsKey('close_reason'), isFalse);
    });

    test('reads the columns, ignoring an unknown reason', () {
      final EmiPlan read = EmiPlan.fromMap(<String, dynamic>{
        'id': 'p1',
        'title': 'Car loan',
        'is_closed': true,
        'closed_on': '2026-11-30',
        'close_reason': 'completed',
      });
      expect(read.closedOn, DateTime(2026, 11, 30));
      expect(read.closeReason, 'completed');
      expect(
        EmiPlan.fromMap(<String, dynamic>{'id': 'p2', 'title': 'x', 'is_closed': true, 'close_reason': 'other'}).closeReason,
        isNull,
      );
    });

    test('closing writes when and why from 025; reopening clears them', () {
      SchemaCapabilities.debugOverride(emi: true, emiClose: true);
      expect(
        EmiPlanRepository.closePatch(close: true, on: DateTime(2026, 12, 1), reason: 'cancelled'),
        <String, dynamic>{'is_closed': true, 'closed_on': '2026-12-01', 'close_reason': 'cancelled'},
      );
      expect(
        EmiPlanRepository.closePatch(close: false),
        <String, dynamic>{'is_closed': false, 'closed_on': null, 'close_reason': null},
      );
    });

    test('before 025 closing only sets is_closed', () {
      SchemaCapabilities.debugOverride(emi: true, emiClose: false);
      expect(
        EmiPlanRepository.closePatch(close: true, on: DateTime(2026, 12, 1), reason: 'completed'),
        <String, dynamic>{'is_closed': true},
      );
    });
  });

  group('a closed plan', () {
    test('is not offered for new expenses, unless the expense already names it', () async {
      final _Plans plans = _Plans(_client(), <EmiPlan>[
        plan(id: 'open'),
        plan(id: 'shut', isClosed: true, closeReason: 'completed'),
      ]);
      final CreditCardProvider provider = await _loaded(plans);
      expect(provider.plansForExpense().map((EmiPlan p) => p.id), <String>['open']);
      expect(provider.plansForExpense(keepId: 'shut').map((EmiPlan p) => p.id), <String>['open', 'shut']);
    });

    test('is not offered for a reimbursement, but its claim keeps its history', () {
      final List<EmiPlan> all = <EmiPlan>[
        plan(id: 'open', person: 'Arun', cardId: 'c1'),
        plan(id: 'shut', person: 'Princy', cardId: 'c1', isClosed: true, closeReason: 'settled'),
      ];
      final List<String> offered = emiReimbursementOptions(
        plans: all,
        claims: const <ClaimSummary>[],
        cards: const <CreditCard>[],
        entries: const <CardEntry>[],
      ).map((EmiReimbursementOption o) => o.plan.id).toList();
      expect(offered, isNot(contains('shut')));
      expect(
        emiReimbursementOptions(
          plans: all,
          claims: const <ClaimSummary>[],
          cards: const <CreditCard>[],
          entries: const <CardEntry>[],
          keepPlanId: 'shut',
        ).map((EmiReimbursementOption o) => o.plan.id),
        contains('shut'),
      );
    });

    test('closing and reopening write only the plan, then reload', () async {
      final _Plans plans = _Plans(_client(), <EmiPlan>[plan(id: 'p1', tenureMonths: 2)]);
      final CreditCardProvider provider = await _loaded(plans);
      expect(await provider.closePlan(provider.allPlans.single, on: DateTime(2026, 12, 1), reason: 'completed'), isTrue);
      expect(plans.calls.single, 'close p1 true 2026-12-01 completed');
      expect(provider.allPlans.single.isClosed, isTrue);
      expect(provider.statusOf(provider.allPlans.single), EmiStatus.completed);
      expect(await provider.reopenPlan(provider.allPlans.single), isTrue);
      expect(plans.calls.last, 'close p1 false null null');
      expect(provider.statusOf(provider.allPlans.single), EmiStatus.active);
    });
  });

  group('Close EMI sheet', () {
    Future<void> pump(WidgetTester tester, EmiPlan subject, CreditCardProvider provider) async {
      tester.view.physicalSize = const Size(360 * 2, 720 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ChangeNotifierProvider<CreditCardProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: CloseEmiSheet(plan: subject)),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('fits 360 dp and offers the three reasons', (WidgetTester tester) async {
      final EmiPlan subject = plan(tenureMonths: 12);
      final CreditCardProvider provider = await tester.runAsync(() => _loaded(_Plans(_client(), <EmiPlan>[subject]))) as CreditCardProvider;
      await pump(tester, subject, provider);
      expect(tester.takeException(), isNull);
      expect(find.text('Completed — all instalments paid'), findsOneWidget);
      expect(find.text('Settled early'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.textContaining('Every instalment and payment stays as it is.'), findsOneWidget);
      expect(find.text('Close EMI'), findsWidgets);
      expect(find.textContaining('still owes'), findsNothing);
    });

    testWidgets("someone else's plan says what they owe stays", (WidgetTester tester) async {
      final EmiPlan subject = plan(person: 'Princy', pendingAmount: 1000);
      final CreditCardProvider provider = await tester.runAsync(() => _loaded(_Plans(_client(), <EmiPlan>[subject]))) as CreditCardProvider;
      await pump(tester, subject, provider);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('What Princy still owes stays on their list.'), findsOneWidget);
    });
  });
}

Future<CreditCardProvider> _loaded(_Plans plans) async {
  SchemaCapabilities.debugOverride(creditCards: true, treatments: true, emi: true, emiBank: true, emiClose: true);
  final SupabaseClient client = _client();
  final LedgerRepository ledger = LedgerRepository(client);
  final CreditCardProvider provider = CreditCardProvider(
    repository: _NoCards(client, expenses: ExpenseRepository(client), ledger: ledger),
    ledger: ledger,
    plans: plans,
  );
  await provider.load(userId: 'u1');
  return provider;
}

class _NoCards extends CreditCardRepository {
  _NoCards(super.client, {required super.expenses, required super.ledger});

  @override
  Future<void> refreshCapabilities() async {}

  @override
  Future<List<CreditCard>> fetchCards(String userId) async => const <CreditCard>[];

  @override
  Future<List<CardEntry>> fetchEntries({required String userId, String? cardId}) async => const <CardEntry>[];
}

/// Plans in memory; closing and reopening change them and are recorded.
class _Plans extends EmiPlanRepository {
  _Plans(super.client, this.plans);

  List<EmiPlan> plans;
  final List<String> calls = <String>[];

  @override
  Future<List<EmiPlan>> fetchPlans({required String userId, String? cardId}) async => plans;

  @override
  Future<Map<String, EmiBalance>> fetchBalances() async => const <String, EmiBalance>{};

  @override
  Future<void> setClosed({
    required String userId,
    required String id,
    required bool close,
    DateTime? on,
    String? reason,
  }) async {
    calls.add('close $id $close ${on == null ? 'null' : AppDateUtils.toDateString(on)} $reason');
    plans = plans.map((EmiPlan p) => p.id == id ? _withClosure(p, close, on, reason) : p).toList();
  }
}

/// [p] closed on [on] for [reason], or reopened (losing both) — what the
/// fake repository stores.
EmiPlan _withClosure(EmiPlan p, bool close, DateTime? on, String? reason) => EmiPlan(
      id: p.id,
      userId: p.userId,
      cardId: p.cardId,
      title: p.title,
      reference: p.reference,
      person: p.person,
      includeCharges: p.includeCharges,
      purchaseAmount: p.purchaseAmount,
      monthlyAmount: p.monthlyAmount,
      tenureMonths: p.tenureMonths,
      startDate: p.startDate,
      categoryId: p.categoryId,
      notes: p.notes,
      isClosed: close,
      bankAccountId: p.bankAccountId,
      pendingAmount: p.pendingAmount,
      pendingSetAt: p.pendingSetAt,
      closedOn: close ? on : null,
      closeReason: close ? reason : null,
      createdAt: p.createdAt,
    );
