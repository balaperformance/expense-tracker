import 'bank_account.dart';
import 'ledger_entry.dart';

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

/// Icon and colour of the Savings category when the app has to make it (as
/// on the web).
const String savingsCategoryIcon = 'savings';
const String savingsCategoryColor = '#43A047';

/// Transfers that moved money into or out of savings: rows on a savings
/// account that belong to a transfer whose other side is not itself a savings
/// account (a day-to-day account, or one not tracked here). Money moved
/// between two savings accounts stays in savings, so it is neither. A balance
/// adjustment is not a movement. Totals are summed in whole cents. The web
/// app's `savingsMoves`.
({
  List<LedgerEntry> movedIn,
  List<LedgerEntry> movedOut,
  double inTotal,
  double outTotal,
}) savingsMoves(Iterable<LedgerEntry> rows, Set<String> savingsAccountIds) {
  final List<LedgerEntry> moves = rows
      .where((LedgerEntry r) =>
          savingsAccountIds.contains(r.accountId) &&
          r.transferGroupId != null &&
          r.balanceAdjustmentId == null &&
          !(r.counterpartyAccountId != null &&
              savingsAccountIds.contains(r.counterpartyAccountId)))
      .toList();
  final List<LedgerEntry> movedIn =
      moves.where((LedgerEntry r) => r.direction == LedgerDirection.credit).toList();
  final List<LedgerEntry> movedOut =
      moves.where((LedgerEntry r) => r.direction == LedgerDirection.debit).toList();
  double sum(List<LedgerEntry> list) =>
      list.fold<int>(0, (int total, LedgerEntry r) => total + (r.amount * 100).round()) / 100;
  return (movedIn: movedIn, movedOut: movedOut, inTotal: sum(movedIn), outTotal: sum(movedOut));
}
