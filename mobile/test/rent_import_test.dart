// A statement's rent payments (the engine files them under "Rent" and tags
// them famspendings) when the user has no Rent category yet: it is made, and
// the rows are filed under it rather than the catch-all. Nothing reaches the
// network; every figure is invented.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:expense_tracker/models/bank_account.dart';
import 'package:expense_tracker/models/credit_card.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/providers/statement_import_provider.dart';
import 'package:expense_tracker/repositories/expense_repository.dart';
import 'package:expense_tracker/repositories/income_repository.dart';
import 'package:expense_tracker/repositories/ledger_repository.dart';
import 'package:expense_tracker/repositories/tag_repository.dart';
import 'package:expense_tracker/services/statement_import/statement_engine.dart';

const ExpenseCategory other = ExpenseCategory(id: 'c-other', userId: 'u1', name: 'Other');

/// The engine's answer for one statement: lunch, and rent to a rent payee
/// filed under "Rent" — resolved to the catch-all, as there is no Rent yet.
class _Engine implements StatementEngine {
  @override
  Future<Object?> call(String name, Map<String, Object?> args) async => switch (name) {
        'read' => <String, Object?>{
            'statement': <String, Object?>{
              'id': 'st1',
              'transactions': <Object?>[
                <String, Object?>{'id': 'st1:0'},
                <String, Object?>{'id': 'st1:1'},
              ],
            },
            'periodLabel': '1 Dec – 3 Dec 2026',
          },
        'review' => <Object?>[
            <String, Object?>{'id': 'st1:0', 'kind': 'expense', 'category': 'Food', 'categoryId': 'c-other'},
            <String, Object?>{
              'id': 'st1:1',
              'kind': 'expense',
              'category': 'Rent',
              'categoryId': 'c-other',
              'tags': <Object?>['famspendings'],
            },
          ],
        'view' => <String, Object?>{'summary': <String, Object?>{}, 'rows': <Object?>[]},
        'paidForHints' => <String, Object?>{},
        'sessionRange' => null,
        _ => null,
      };

  @override
  Future<PickedStatementFile?> pickFile() async =>
      const PickedStatementFile(token: 'f1', name: 'Acct Statement.pdf', size: 1);

  @override
  Future<void> release(String token) async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('rent rows get the Rent category, made when there is none', () async {
    final SupabaseClient client = SupabaseClient(
      'http://localhost:54321',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final List<String> made = <String>[];
    final StatementImportProvider import = StatementImportProvider(
      engine: _Engine(),
      expenses: ExpenseRepository(client),
      income: IncomeRepository(client),
      ledger: LedgerRepository(client),
      tags: TagRepository(client),
    )..begin(
        userId: 'u1',
        account: const BankAccount(id: 'a1', userId: 'u1', bankName: 'HDFC', nickname: 'Salary Account'),
        accounts: const <BankAccount>[],
        categories: const <ExpenseCategory>[other],
        cards: const <CreditCard>[],
        ensureCategory: (String name) async {
          made.add(name);
          return ExpenseCategory(id: 'c-rent', userId: 'u1', name: name);
        },
      );

    await import.addFile();

    expect(made, <String>['Rent']);
    final Map<String, Map<String, Object?>> byId = <String, Map<String, Object?>>{
      for (final ImportRow r in import.rows) r.id: r.json,
    };
    expect(byId['st1:1']?['categoryId'], 'c-rent');
    expect(byId['st1:1']?['tags'], <Object?>['famspendings']);
    expect(byId['st1:0']?['categoryId'], 'c-other', reason: 'only rent rows move');
  });
}
