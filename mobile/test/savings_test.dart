// Savings: held to the same fixture as the web app. Savings accounts are
// tracked but left out of the total balance; money filed under the "Savings"
// category (any letter case) is left out of spending and shown on its own.
// Nothing reaches the network; every figure is invented.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/models/bank_account.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/models/ledger_entry.dart';
import 'package:expense_tracker/models/savings.dart';
import 'package:expense_tracker/providers/category_spending_provider.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';

final File fixtureFile = File('../ui/src/domain/savings.fixture.json');

Map<String, dynamic> readFixture() {
  if (!fixtureFile.existsSync()) {
    fail('The shared savings fixture is missing: ${fixtureFile.path}');
  }
  return jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
}

SupabaseClient testClient() => SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

const ExpenseCategory food = ExpenseCategory(id: 'c-food', userId: 'u1', name: 'Food');
const ExpenseCategory savings = ExpenseCategory(id: 'c-save', userId: 'u1', name: 'savings');

/// December: lunch, and two sums put into savings — which the exclusion list
/// (as the repository builds it) leaves out of spending.
class DecemberExpenses extends ExpenseRepository {
  DecemberExpenses(super.client);

  @override
  Future<Set<String>> fetchPaidForExpenseIds({required String userId}) async =>
      <String>{'rd', 'ppf'};

  @override
  Future<List<Expense>> fetchForMonth({required String userId, required DateTime month}) async =>
      <Expense>[
        Expense(
          id: 'lunch',
          userId: 'u1',
          amount: 400,
          expenseDate: DateTime(2026, 12, 3),
          categoryId: food.id,
          category: food,
        ),
        Expense(
          id: 'rd',
          userId: 'u1',
          amount: 5000,
          expenseDate: DateTime(2026, 12, 1),
          categoryId: savings.id,
          category: savings,
        ),
        Expense(
          id: 'ppf',
          userId: 'u1',
          amount: 1500.25,
          expenseDate: DateTime(2026, 12, 2),
          categoryId: savings.id,
          category: savings,
        ),
      ];

  @override
  Future<DateTime?> fetchEarliestDate({required String userId}) async =>
      DateTime(2026, 1, 1);
}

void main() {
  final Map<String, dynamic> fixture = readFixture();

  test('the Savings category is recognised whatever its letter case', () {
    for (final dynamic c in fixture['categoryNames'] as List<dynamic>) {
      expect(
        isSavingsCategoryName(c['name'] as String?),
        c['savings'] as bool,
        reason: '"${c['name']}"',
      );
    }
  });

  test('savings accounts are left out of the total balance', () {
    final List<BankAccountBalance> balances = <BankAccountBalance>[
      for (final dynamic a in fixture['accounts'] as List<dynamic>)
        BankAccountBalance(
          account: BankAccount(
            id: a['id'] as String,
            userId: 'u1',
            bankName: 'Bank',
            nickname: a['id'] as String,
            openingBalance: (a['opening'] as num).toDouble(),
            isSavings: a['savings'] as bool,
          ),
          totalCredits: (a['credits'] as num).toDouble(),
          totalDebits: (a['debits'] as num).toDouble(),
        ),
    ];
    final Map<String, dynamic> expected = fixture['expect'] as Map<String, dynamic>;
    final ({double total, double savings}) split = savingsLeftOut(balances);
    expect(split.total, (expected['total'] as num).toDouble());
    expect(split.savings, (expected['savings'] as num).toDouble());
    expect(
      balances.where((BankAccountBalance b) => b.account.isSavings).length,
      expected['savingsCount'],
    );
  });

  test('the savings flag is read, and written only once migration 027 is in', () {
    final BankAccount account = BankAccount.fromMap(<String, dynamic>{
      'id': 'rd',
      'user_id': 'u1',
      'bank_name': 'Bank',
      'nickname': 'RD',
      'opening_balance': 0,
      'is_savings': true,
    });
    expect(account.isSavings, isTrue);
    expect(account.toInsertMap().containsKey('is_savings'), isFalse);
    expect(account.toUpdateMap().containsKey('is_savings'), isFalse);
    expect(account.toInsertMap(includeSavings: true)['is_savings'], isTrue);
    expect(account.toUpdateMap(includeSavings: true)['is_savings'], isTrue);
    expect(account.copyWith(isSavings: false).isSavings, isFalse);
  });

  test('a month keeps savings out of spending and lists them on their own', () async {
    final CategorySpendingProvider provider =
        CategorySpendingProvider(expenses: DecemberExpenses(testClient()));
    await provider.load(
      userId: 'u1',
      month: DateTime(2026, 12, 1),
      categories: const <ExpenseCategory>[food, savings],
    );
    final month = provider.spendingFor(DateTime(2026, 12, 1))!;
    expect(month.total, 400);
    expect(month.breakdown.map((c) => c.categoryId), <String?>['c-food']);
    expect(month.savings.map((Expense e) => e.id).toSet(), <String>{'rd', 'ppf'});
    expect(month.savingsTotal, 6500.25);
  });

  test('transfers into and out of savings are counted, not those between savings accounts', () {
    final Map<String, dynamic> movements = fixture['movements'] as Map<String, dynamic>;
    final List<LedgerEntry> rows = <LedgerEntry>[
      for (final dynamic r in movements['rows'] as List<dynamic>)
        LedgerEntry(
          id: r['id'] as String,
          userId: 'u1',
          accountId: r['accountId'] as String,
          direction: LedgerDirectionWire.parse(r['direction'] as String),
          amount: (r['amount'] as num).toDouble(),
          txnDate: DateTime(2026, 12, 2),
          transferGroupId: r['transferGroupId'] as String?,
          counterpartyAccountId: r['counterpartyAccountId'] as String?,
          balanceAdjustmentId: r['balanceAdjustmentId'] as String?,
        ),
    ];
    final Map<String, dynamic> expected = movements['expect'] as Map<String, dynamic>;
    final moves = savingsMoves(
      rows,
      (movements['savingsAccounts'] as List<dynamic>).cast<String>().toSet(),
    );
    expect(moves.movedIn.map((LedgerEntry r) => r.id).toList(), expected['movedIn']);
    expect(moves.movedOut.map((LedgerEntry r) => r.id).toList(), expected['movedOut']);
    expect(moves.inTotal, (expected['inTotal'] as num).toDouble());
    expect(moves.outTotal, (expected['outTotal'] as num).toDouble());
  });
}
