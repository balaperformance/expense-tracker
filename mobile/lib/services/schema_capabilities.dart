import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors/retry.dart';

/// Detects which optional schema objects exist, once per app launch.
///
/// Phase 2 adds tables and columns through a migration the developer runs by
/// hand. Rather than hard-failing every query until that happens, the app
/// asks the database what it actually has and degrades to the Phase 1
/// feature set when the migration has not been applied.
///
/// The probes are cheap: PostgREST validates the requested columns before it
/// reads any rows, so an empty result still proves the shape exists.
class SchemaCapabilities {
  const SchemaCapabilities._();

  /// Postgres: column does not exist.
  static const String _undefinedColumn = '42703';

  /// PostgREST: relation not found in the exposed schema.
  static const String _undefinedTable = 'PGRST205';

  /// Postgres: relation does not exist (older PostgREST versions).
  static const String _undefinedTableLegacy = '42P01';

  /// Postgres: permission denied. Before migration 010 granted the app
  /// `notification_log`, the table existed but was closed to it.
  static const String _permissionDenied = '42501';

  /// PostgREST: function not found in the schema cache.
  static const String _undefinedFunction = 'PGRST202';

  /// Postgres: function does not exist.
  static const String _undefinedFunctionLegacy = '42883';

  static bool _resolved = false;

  static bool _merchant = false;
  static bool _bankAccounts = false;
  static bool _expenseBankLink = false;
  static bool _incomeBankLink = false;
  static bool _transfers = false;
  static bool _creditCards = false;
  static bool _treatments = false;
  static bool _tags = false;
  static bool _statementDetails = false;
  static bool _notifications = false;
  static bool _notificationInbox = false;
  static bool _notificationClear = false;
  static bool _cashAccount = false;
  static bool _reconciliation = false;
  static bool _emi = false;
  static bool _personal = false;
  static bool _emiBank = false;
  static bool _tagDelete = false;
  static bool _balanceAdjustments = false;
  static bool _cardAccounting = false;
  static bool _cardStatementAdjustments = false;
  static bool _repaymentDifferences = false;
  static bool _emiClose = false;
  static bool _expenseGroups = false;
  static bool _savingsAccounts = false;

  static bool get resolved => _resolved;

  /// `expenses.merchant` (Phase 1 optional migration).
  static bool get merchant => _merchant;

  /// `bank_accounts` and `account_transactions` tables (Phase 2).
  static bool get bankAccounts => _bankAccounts;

  static bool get expenseBankLink => _expenseBankLink;

  static bool get incomeBankLink => _incomeBankLink;

  /// `account_transactions.counterparty_account_id` (migration 003).
  ///
  /// Gates self-account transfers. Without the column a transfer leg could
  /// still be written, but the statement would have no structured link to the
  /// other side, so the feature is hidden rather than offered half-working.
  static bool get transfers => _transfers;

  /// `credit_cards`, `credit_card_transactions` and both `credit_card_id`
  /// columns (migration 004, shared with the web app). One migration adds all
  /// four, so the feature is on only when every part is present.
  static bool get creditCards => _creditCards;

  /// `receivables`, `account_transactions.receivable_id` and the treatment
  /// functions (migration 005, shared with the web app). With it, a
  /// transfer to one of the user's accounts is saved through
  /// `record_bank_movement`, which can also link the other account's row
  /// when both statements were imported. 005 builds on 004, so it counts only
  /// with it — exactly as the web app decides.
  static bool get treatments => _treatments;

  /// `tags`, `expense_tags`, `income_tags` (migration 006): an imported row's
  /// tags are written as tags rather than into its notes.
  static bool get tags => _tags;

  /// `account_transactions.reference`, `upi_id`, `txn_time` (migration 007):
  /// what a statement printed about a movement is kept on the movement, so a
  /// re-import is recognised by its reference.
  static bool get statementDetails => _statementDetails;

  /// `notification_preferences` (migration 008) and `mobile_push_tokens`
  /// (migration 009): push notifications on the phone. Both are needed — the
  /// switches are shared with the web app, the device table is the phone's.
  static bool get notifications => _notifications;

  /// `notification_log` readable by the app with its title, body, link and
  /// read time (migration 010): the bell's history, shared with the web app.
  static bool get notificationInbox => _notificationInbox;

  /// `notification_log.cleared_at` (migration 012): read notifications can be
  /// cleared from the list. Builds on the inbox.
  static bool get notificationClear => _notificationClear;

  /// `bank_accounts.kind` (migration 011): one account can be the user's cash
  /// in hand, which cash expenses come out of.
  static bool get cashAccount => _cashAccount;

  /// `reconciliation_decisions` (migration 015): what the user decided while
  /// reconciling a statement — links, "not the same", accepted — kept across
  /// devices. Without it the decisions last as long as the screen.
  static bool get reconciliation => _reconciliation;

  /// `emi_plans`, the EMI columns on expenses, credit_card_transactions and
  /// receivables (migration 016): card statement screenshots imported with
  /// EMI instalments grouped, and EMIs someone else pays back. Builds on 005.
  static bool get emi => _emi;

  /// `expenses.is_personal` and `income.is_personal` (migration 019): an
  /// entry can be someone else's money — kept in the lists, left out of every
  /// personal figure. Until both exist the column is never read or written.
  static bool get personal => _personal;

  /// `emi_plans.bank_account_id`, `pending_amount`, `pending_set_at` and
  /// `emi_plan_balances()` (migration 020): an EMI can belong to a bank
  /// account and carry a pending balance that falls as each month's EMI is
  /// recorded. Builds on 016.
  static bool get emiBank => _emiBank;

  /// `tag_usage()` and `delete_tag()` (migration 020): a hashtag can be
  /// deleted, its transactions moving to "Others". Builds on 006.
  static bool get tagDelete => _tagDelete;

  /// `balance_adjustments` and `account_transactions.balance_adjustment_id`
  /// (migration 021): an account's balance can be corrected to the bank's
  /// figure, which then counts as its reference balance from that date on.
  static bool get balanceAdjustments => _balanceAdjustments;

  /// The card accounting functions of migration 022: bill payments through
  /// `record_card_payment` / `link_card_payment` / `merge_card_payment` (a
  /// card-side copy of the same bill is absorbed only when the user says so),
  /// EMI conversions, and `spending_excluded_expense_ids` — the one list of
  /// expenses that are not the user's spending. Builds on 004, 016 and 021.
  static bool get cardAccounting => _cardAccounting;

  /// `card_statement_adjustments` and
  /// `credit_card_transactions.statement_adjustment_id` (migration 023): a
  /// statement's bill can be set to the figure the bank printed, which then
  /// counts as that statement's balance. Builds on 004.
  static bool get cardStatementAdjustments => _cardStatementAdjustments;

  /// `receivables.accepted_overpayment` / `waived_shortfall` and the
  /// settlement treatment's `accept_difference` (migration 024): a repayment
  /// that differs from what is owed can be saved once the user accepts the
  /// difference. Builds on 005.
  static bool get repaymentDifferences => _repaymentDifferences;

  /// `emi_plans.closed_on` and `close_reason` (migration 025): closing an EMI
  /// records when and why. Without them closing only sets `is_closed`.
  /// Builds on 016.
  static bool get emiClose => _emiClose;

  /// `expense_groups` and `expenses.expense_group_id` (migration 026): trips
  /// and events grouping expenses. Until both exist the link is never read or
  /// written, and the groups screens say the migration is needed.
  static bool get expenseGroups => _expenseGroups;

  /// `bank_accounts.is_savings` (migration 027): savings accounts, tracked but
  /// left out of the total balance. Until it exists the flag is never read or
  /// written and every account counts.
  static bool get savingsAccounts => _savingsAccounts;

  /// True only when everything Phase 2 needs to record a debit is present.
  ///
  /// The expense link is required: without it an expense cannot say which
  /// account it came from, so offering bank payment sources would silently
  /// lose that choice.
  static bool get phase2Ready => _bankAccounts && _expenseBankLink;

  /// One-line summary for the migration prompt shown in the UI.
  static String get missingSummary {
    final List<String> missing = <String>[
      if (!_bankAccounts) 'bank_accounts / account_transactions tables',
      if (!_expenseBankLink) 'expenses.bank_account_id',
      if (!_incomeBankLink) 'income.bank_account_id',
      if (!_merchant) 'expenses.merchant',
      if (!_transfers) 'account_transactions.counterparty_account_id',
      if (!_creditCards) 'credit card tables and columns (004)',
      if (!_treatments) 'transfer linking, paid for someone and repayments (005)',
      if (!_tags) 'tags (006)',
      if (!_statementDetails) 'statement references and UPI details (007)',
      if (!_notifications) 'push notifications (008, 009)',
      if (!_notificationInbox) 'notification history (010)',
      if (!_cashAccount) 'cash balance (011)',
      if (!_notificationClear) 'clearing read notifications (012)',
      if (!_reconciliation) 'statement reconciliation decisions (015)',
      if (!_emi) 'card statement import and EMI plans (016)',
      if (!_personal) 'personal and non-personal entries (019)',
      if (!_emiBank || !_tagDelete) 'bank account EMIs and deleting hashtags (020)',
      if (!_balanceAdjustments) 'balance adjustments (021)',
      if (!_cardAccounting) 'credit card accounting (022)',
      if (!_cardStatementAdjustments) 'card statement adjustments (023)',
      if (!_repaymentDifferences) 'repayments that differ from what is owed (024)',
      if (!_emiClose) 'closing EMI plans (025)',
      if (!_expenseGroups) 'expense groups (026)',
      if (!_savingsAccounts) 'savings accounts (027)',
    ];
    return missing.join(', ');
  }

  /// Probes the database. Safe to call more than once; only the first call
  /// does work unless [force] is set.
  static Future<void> resolve(SupabaseClient client, {bool force = false}) async {
    if (_resolved && !force) return;

    // This is the first database call after signing in, so it absorbs the
    // brief clock-skew window on behalf of everything that follows.
    final List<bool> results =
        await retryOnTransientAuth(() => Future.wait(<Future<bool>>[
              _probe(client, 'expenses', 'merchant'),
              _probe(client, 'bank_accounts', 'id'),
              _probe(client, 'expenses', 'bank_account_id'),
              _probe(client, 'income', 'bank_account_id'),
              _probe(
                  client, 'account_transactions', 'counterparty_account_id'),
              // 5–8: credit cards (004).
              _probe(client, 'credit_cards', 'id'),
              _probe(client, 'credit_card_transactions', 'id'),
              _probe(client, 'expenses', 'credit_card_id'),
              _probe(client, 'account_transactions', 'credit_card_id'),
              // 9–10: treatments (005).
              _probe(client, 'receivables',
                  'id, kind, person, ledger_entry_id, expense_id, due_date, note'),
              _probe(client, 'account_transactions', 'receivable_id'),
              // 11–13: tags (006).
              _probe(client, 'tags', 'id, name'),
              _probe(client, 'expense_tags', 'expense_id, tag_id'),
              _probe(client, 'income_tags', 'income_id, tag_id'),
              // 14: statement details (007).
              _probe(client, 'account_transactions',
                  'reference, upi_id, txn_time'),
              // 15–16: push notifications (008 shared, 009 the phone's).
              _probe(client, 'notification_preferences',
                  'user_id, daily_reminder, spending_summary, low_balance, '
                      'card_due, timezone'),
              _probe(client, 'mobile_push_tokens', 'id, token'),
              // 17–18: notification history (010) and clearing it (012).
              _probe(client, 'notification_log',
                  'event_key, kind, sent_at, title, body, url, read_at',
                  deniedMeansMissing: true),
              _probe(client, 'notification_log', 'cleared_at',
                  deniedMeansMissing: true),
              // 19: the cash account (011).
              _probe(client, 'bank_accounts', 'kind'),
              // 20: statement reconciliation decisions (015).
              _probe(client, 'reconciliation_decisions',
                  'id, scope_type, scope_id, item_key, action, entry_id, note'),
              // 21–24: card statement import and EMI plans (016).
              _probe(client, 'emi_plans',
                  'id, card_id, title, person, include_charges, purchase_amount, '
                      'monthly_amount, tenure_months, start_date, category_id, is_closed'),
              _probe(client, 'expenses', 'emi_plan_id, emi_component, statement_date'),
              _probe(client, 'credit_card_transactions',
                  'emi_plan_id, emi_component, statement_date'),
              _probe(client, 'receivables', 'emi_plan_id'),
              // 25–26: personal and non-personal entries (019).
              _probe(client, 'expenses', 'is_personal'),
              _probe(client, 'income', 'is_personal'),
              // 27–29: EMIs on bank accounts with a pending balance, and deleting
              // hashtags (020).
              _probe(client, 'emi_plans',
                  'bank_account_id, pending_amount, pending_set_at'),
              _probeFunction(client, 'tag_usage'),
              _probeFunction(client, 'emi_plan_balances'),
              // 30–31: balance adjustments (021).
              _probe(client, 'balance_adjustments',
                  'id, account_id, adjusted_on, adjusted_at, target_balance, '
                      'previous_balance, remarks'),
              _probe(client, 'account_transactions', 'balance_adjustment_id'),
              // 32: credit card accounting (022). The nil user owns nothing,
              // so the call reads no rows.
              _probeFunction(client, 'spending_excluded_expense_ids',
                  params: const <String, dynamic>{'p_user': _nilUuid}),
              // 33–34: card statement adjustments (023).
              _probe(client, 'card_statement_adjustments',
                  'id, card_id, statement_date, target_balance, '
                      'calculated_balance, remarks'),
              _probe(client, 'credit_card_transactions', 'statement_adjustment_id'),
              // 35: repayments that differ from what is owed (024).
              _probe(client, 'receivables', 'accepted_overpayment, waived_shortfall'),
              // 36: when and why an EMI plan was closed (025).
              _probe(client, 'emi_plans', 'closed_on, close_reason'),
              // 37–38: expense groups (026).
              _probe(client, 'expense_groups', 'id, name, note, start_date, end_date'),
              _probe(client, 'expenses', 'expense_group_id'),
              // 39: savings accounts (027).
              _probe(client, 'bank_accounts', 'is_savings'),
            ]));

    _merchant = results[0];
    _bankAccounts = results[1];
    _expenseBankLink = results[2];
    _incomeBankLink = results[3];
    _transfers = results[4];
    _creditCards = results.sublist(5, 9).every((bool present) => present);
    _treatments = _creditCards && results[9] && results[10];
    _tags = results.sublist(11, 14).every((bool present) => present);
    _statementDetails = results[14];
    _notifications = results[15] && results[16];
    _notificationInbox = results[17];
    _notificationClear = _notificationInbox && results[18];
    _cashAccount = _bankAccounts && results[19];
    // Decisions name ledger rows and card entries: only useful with accounts.
    _reconciliation = _bankAccounts && results[20];
    // One migration adds every part, and plans paid by someone else are claims.
    _emi = _treatments && results.sublist(21, 25).every((bool present) => present);
    // One migration adds both columns.
    _personal = results[25] && results[26];
    // One migration adds the columns and both functions.
    _emiBank = _emi && results[27] && results[29];
    _tagDelete = _tags && results[28];
    // One migration adds the table and the ledger column.
    _balanceAdjustments = _bankAccounts && results[30] && results[31];
    // One migration adds every function; it needs cards, EMI plans and 021.
    _cardAccounting = _creditCards && _emi && _balanceAdjustments && results[32];
    // One migration adds the table and the card column.
    _cardStatementAdjustments = _creditCards && results[33] && results[34];
    _repaymentDifferences = _treatments && results[35];
    _emiClose = _emi && results[36];
    // One migration adds the table and the link; groups need no other feature.
    _expenseGroups = results[37] && results[38];
    // Savings accounts mark bank accounts (002).
    _savingsAccounts = _bankAccounts && results[39];
    _resolved = true;
  }

  /// Returns whether [table].[column] can be selected.
  ///
  /// Only a missing column or missing table counts as "absent" — and, with
  /// [deniedMeansMissing], a table the app has not been granted yet. Any other
  /// failure (network, auth) is rethrown so a transient outage is never
  /// misread as a permanently missing feature.
  static Future<bool> _probe(
    SupabaseClient client,
    String table,
    String column, {
    bool deniedMeansMissing = false,
  }) async {
    try {
      await client.from(table).select(column).limit(1);
      return true;
    } on PostgrestException catch (error) {
      if (error.code == _undefinedColumn ||
          error.code == _undefinedTable ||
          error.code == _undefinedTableLegacy ||
          (deniedMeansMissing && error.code == _permissionDenied)) {
        return false;
      }
      rethrow;
    }
  }

  /// A uuid no row has, for probing a function that takes a user.
  static const String _nilUuid = '00000000-0000-0000-0000-000000000000';

  /// Returns whether the function [name] (called with [params], none by
  /// default) exists. Only a missing function counts as absent; any other
  /// failure is rethrown, as in [_probe].
  static Future<bool> _probeFunction(
    SupabaseClient client,
    String name, {
    Map<String, dynamic>? params,
  }) async {
    try {
      await client.rpc<Object?>(name, params: params);
      return true;
    } on PostgrestException catch (error) {
      if (error.code == _undefinedFunction ||
          error.code == _undefinedFunctionLegacy) {
        return false;
      }
      rethrow;
    }
  }

  /// Test seam. Lets unit tests exercise capability-dependent logic without a
  /// live database.
  static void debugOverride({
    bool? merchant,
    bool? bankAccounts,
    bool? expenseBankLink,
    bool? incomeBankLink,
    bool? transfers,
    bool? creditCards,
    bool? treatments,
    bool? tags,
    bool? statementDetails,
    bool? notifications,
    bool? notificationInbox,
    bool? notificationClear,
    bool? cashAccount,
    bool? reconciliation,
    bool? emi,
    bool? personal,
    bool? emiBank,
    bool? tagDelete,
    bool? balanceAdjustments,
    bool? cardAccounting,
    bool? cardStatementAdjustments,
    bool? repaymentDifferences,
    bool? emiClose,
    bool? expenseGroups,
    bool? savingsAccounts,
  }) {
    _merchant = merchant ?? _merchant;
    _bankAccounts = bankAccounts ?? _bankAccounts;
    _expenseBankLink = expenseBankLink ?? _expenseBankLink;
    _incomeBankLink = incomeBankLink ?? _incomeBankLink;
    _transfers = transfers ?? _transfers;
    _creditCards = creditCards ?? _creditCards;
    _treatments = treatments ?? _treatments;
    _tags = tags ?? _tags;
    _statementDetails = statementDetails ?? _statementDetails;
    _notifications = notifications ?? _notifications;
    _notificationInbox = notificationInbox ?? _notificationInbox;
    _notificationClear = notificationClear ?? _notificationClear;
    _cashAccount = cashAccount ?? _cashAccount;
    _reconciliation = reconciliation ?? _reconciliation;
    _emi = emi ?? _emi;
    _personal = personal ?? _personal;
    _emiBank = emiBank ?? _emiBank;
    _tagDelete = tagDelete ?? _tagDelete;
    _balanceAdjustments = balanceAdjustments ?? _balanceAdjustments;
    _cardAccounting = cardAccounting ?? _cardAccounting;
    _cardStatementAdjustments = cardStatementAdjustments ?? _cardStatementAdjustments;
    _repaymentDifferences = repaymentDifferences ?? _repaymentDifferences;
    _emiClose = emiClose ?? _emiClose;
    _expenseGroups = expenseGroups ?? _expenseGroups;
    _savingsAccounts = savingsAccounts ?? _savingsAccounts;
    _resolved = true;
  }

  static void debugReset() {
    _resolved = false;
    _merchant = false;
    _bankAccounts = false;
    _expenseBankLink = false;
    _incomeBankLink = false;
    _transfers = false;
    _creditCards = false;
    _treatments = false;
    _tags = false;
    _statementDetails = false;
    _notifications = false;
    _notificationInbox = false;
    _notificationClear = false;
    _cashAccount = false;
    _reconciliation = false;
    _emi = false;
    _personal = false;
    _emiBank = false;
    _tagDelete = false;
    _balanceAdjustments = false;
    _cardAccounting = false;
    _cardStatementAdjustments = false;
    _repaymentDifferences = false;
    _emiClose = false;
    _expenseGroups = false;
    _savingsAccounts = false;
  }
}
