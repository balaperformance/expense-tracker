import 'bank_account.dart';

/// Savings (migration 027 for accounts; the category rule needs no
/// migration) — the web app's `domain/savings.ts`; both are held to
/// `savings.fixture.json`.
///
/// A savings account is still tracked — its balance, statement and transfers
/// in and out — but its balance is not part of the total ("available")
/// balance, which is the day-to-day accounts and cash only. Money filed under
/// the "Savings" category is put aside, not spent: it is left out of every
/// spending figure (through the shared exclusion list) and shown on its own.

/// The category whose expenses are savings, not spending.
const String savingsCategoryName = 'Savings';

/// Whether [name] is the Savings category — ignoring case and spaces.
bool isSavingsCategoryName(String? name) =>
    (name ?? '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase() == 'savings';

/// The total balance (day-to-day accounts and cash) and what the savings
/// accounts hold, in whole cents.
({double total, double savings}) savingsLeftOut(Iterable<BankAccountBalance> balances) {
  int total = 0;
  int savings = 0;
  for (final BankAccountBalance b in balances) {
    final int cents = (b.currentBalance * 100).round();
    if (b.account.isSavings) {
      savings += cents;
    } else {
      total += cents;
    }
  }
  return (total: total / 100, savings: savings / 100);
}
