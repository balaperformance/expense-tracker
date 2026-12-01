import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors/app_exception.dart';
import '../core/utils/date_utils.dart';
import '../models/receivable.dart';
import '../services/schema_capabilities.dart';
import 'paging.dart';
import '../core/utils/money.dart';

/// `public.receivables` (migrations 005 and 014, shared with the web app):
/// everything paid for someone — a purchase or money lent — and its repayments.
///
/// What is owed is never read from a stored column: each claim's source (the
/// lent debit or the purchase) and its repayments (ledger credits naming it)
/// are read from their own rows and summarised by [summariseClaims] — the
/// same reads the web app's `services/receivables.ts` makes.
class ReceivableRepository {
  const ReceivableRepository(this._client);

  final SupabaseClient _client;

  static const String _table = 'receivables';
  String get _select => 'id, user_id, kind, person, ledger_entry_id, '
      'expense_id, due_date, note, created_at'
      '${SchemaCapabilities.emi ? ', emi_plan_id' : ''}'
      '${SchemaCapabilities.repaymentDifferences ? ', accepted_overpayment, waived_shortfall' : ''}';

  /// `in (…)` lists are sent in chunks so a long one never overflows the URL.
  static const int _chunk = 100;

  /// Every claim the user has, without figures. Small: one row per expense
  /// paid for someone.
  Future<List<Receivable>> fetchClaimLinks(String userId) async {
    await SchemaCapabilities.resolve(_client);
    if (!SchemaCapabilities.treatments) return const <Receivable>[];
    try {
      final List<Map<String, dynamic>> rows =
          await fetchAllPages(postgrestPages(() => _client
              .from(_table)
              .select(_select)
              .eq('user_id', userId)
              .order('id')));
      return rows.map(Receivable.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  Future<List<Map<String, dynamic>>> _rowsWhereIn(
    String table,
    String columns,
    String userId,
    String column,
    List<String> ids,
  ) async {
    final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
    for (int i = 0; i < ids.length; i += _chunk) {
      final List<String> chunk =
          ids.sublist(i, i + _chunk > ids.length ? ids.length : i + _chunk);
      rows.addAll(await _client
          .from(table)
          .select(columns)
          .eq('user_id', userId)
          .inFilter(column, chunk));
    }
    return rows;
  }

  static String? _clean(Object? value) {
    final String? text = (value as String?)?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  static double _amount(Object? value) => (value as num?)?.toDouble() ?? 0;

  /// Every claim with what went out, what came back and what is left.
  Future<List<ClaimSummary>> fetchClaims(String userId) async {
    final List<Receivable> receivables = await fetchClaimLinks(userId);
    if (receivables.isEmpty) return const <ClaimSummary>[];
    try {
      final List<String> ledgerIds =
          receivables.map((Receivable r) => r.ledgerEntryId).whereType<String>().toList();
      final List<String> expenseIds =
          receivables.map((Receivable r) => r.expenseId).whereType<String>().toList();
      final List<String> planIds =
          receivables.map((Receivable r) => r.emiPlanId).whereType<String>().toList();
      final String purchaseColumns = 'id, amount, expense_date, description'
          '${SchemaCapabilities.merchant ? ', merchant' : ''}'
          '${SchemaCapabilities.expenseBankLink ? ', bank_account_id' : ''}'
          '${SchemaCapabilities.creditCards ? ', credit_card_id' : ''}'
          ', categories(name)';

      final List<List<Map<String, dynamic>>> read =
          await Future.wait(<Future<List<Map<String, dynamic>>>>[
        _rowsWhereIn('account_transactions',
            'id, account_id, amount, txn_date, description', userId, 'id', ledgerIds),
        _rowsWhereIn('expenses', purchaseColumns, userId, 'id', expenseIds),
        // A bank-funded purchase's own debit, so the claim can link to its
        // statement.
        _rowsWhereIn('account_transactions', 'id, expense_id', userId,
            'expense_id', expenseIds),
        fetchAllPages(postgrestPages(() => _client
            .from('account_transactions')
            .select('id, account_id, amount, txn_date, description, receivable_id')
            .eq('user_id', userId)
            .not('receivable_id', 'is', null)
            .order('id'))),
      ]);
      final Map<String, ClaimSource> emiSources =
          planIds.isEmpty ? <String, ClaimSource>{} : await _emiClaimSources(userId, planIds);

      final Map<String, Map<String, dynamic>> lentById =
          <String, Map<String, dynamic>>{
        for (final Map<String, dynamic> r in read[0]) r['id'] as String: r,
      };
      final Map<String, Map<String, dynamic>> purchaseById =
          <String, Map<String, dynamic>>{
        for (final Map<String, dynamic> r in read[1]) r['id'] as String: r,
      };
      final Map<String, String> debitByExpense = <String, String>{
        for (final Map<String, dynamic> r in read[2])
          if (r['expense_id'] != null) r['expense_id'] as String: r['id'] as String,
      };

      final Map<String, ClaimSource> sources = <String, ClaimSource>{};
      for (final Receivable receivable in receivables) {
        final String? ledgerId = receivable.ledgerEntryId;
        final String? expenseId = receivable.expenseId;
        if (ledgerId != null) {
          final Map<String, dynamic>? row = lentById[ledgerId];
          if (row == null) continue;
          sources[receivable.id] = ClaimSource(
            date: AppDateUtils.parseDate(row['txn_date'] as String),
            amount: _amount(row['amount']),
            title: _clean(row['description']) ?? 'Money lent',
            accountId: row['account_id'] as String?,
            ledgerEntryId: ledgerId,
          );
        } else if (expenseId != null) {
          final Map<String, dynamic>? row = purchaseById[expenseId];
          if (row == null) continue;
          final Object? category = row['categories'];
          sources[receivable.id] = ClaimSource(
            date: AppDateUtils.parseDate(row['expense_date'] as String),
            amount: _amount(row['amount']),
            title: _clean(row['merchant']) ??
                _clean(row['description']) ??
                (category is Map ? _clean(category['name']) : null) ??
                'Purchase',
            accountId: row['bank_account_id'] as String?,
            cardId: row['credit_card_id'] as String?,
            ledgerEntryId: debitByExpense[expenseId],
            expenseId: expenseId,
          );
        } else if (receivable.emiPlanId != null) {
          final ClaimSource? source = emiSources[receivable.emiPlanId];
          if (source != null) sources[receivable.id] = source;
        }
      }

      final List<ClaimRepayment> repayments = read[3]
          .map((Map<String, dynamic> r) => ClaimRepayment(
                entryId: r['id'] as String,
                receivableId: r['receivable_id'] as String,
                accountId: r['account_id'] as String,
                amount: _amount(r['amount']),
                date: AppDateUtils.parseDate(r['txn_date'] as String),
                description: r['description'] as String?,
              ))
          .toList();

      return summariseClaims(
        receivables: receivables,
        sources: sources,
        repayments: repayments,
        today: AppDateUtils.today(),
      );
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Whether an expense of an EMI plan someone else pays back is owed back:
  /// its principal always (no component reads as principal), its interest,
  /// GST and fees only when the plan includes charges, the converted
  /// purchase never — the rule of the database's claim_principal().
  static bool emiExpenseOwed(String? component, bool includeCharges) =>
      switch (component) {
        null || 'principal' => true,
        'interest' || 'tax' || 'fee' => includeCharges,
        _ => false,
      };

  /// What an EMI claim is owed, by plan: every principal instalment billed
  /// so far, plus the interest, GST and fees when the plan includes them —
  /// the same sum the database's claim_principal() guards repayments with.
  /// Dated at the first instalment (else the plan's start) so a repayment is
  /// never "before" it was paid.
  Future<Map<String, ClaimSource>> _emiClaimSources(
    String userId,
    List<String> planIds,
  ) async {
    final List<List<Map<String, dynamic>>> read =
        await Future.wait(<Future<List<Map<String, dynamic>>>>[
      _rowsWhereIn('emi_plans',
          'id, card_id, title, include_charges, start_date, created_at', userId, 'id', planIds),
      fetchAllPages(postgrestPages(() => _client
          .from('expenses')
          .select('id, emi_plan_id, emi_component, amount, expense_date, statement_date')
          .eq('user_id', userId)
          .inFilter('emi_plan_id', planIds)
          .order('id'))),
      fetchAllPages(postgrestPages(() => _client
          .from('credit_card_transactions')
          .select('id, emi_plan_id, emi_component, amount, direction, txn_date, statement_date')
          .eq('user_id', userId)
          .inFilter('emi_plan_id', planIds)
          .order('id'))),
    ]);
    final Map<String, ClaimSource> sources = <String, ClaimSource>{};
    for (final Map<String, dynamic> plan in read[0]) {
      final String id = plan['id'] as String;
      final bool includeCharges = plan['include_charges'] != false;
      int total = 0;
      String? first;
      // One instalment per statement a component was billed on (its own date
      // when no statement is known).
      final Map<String, ({String date, int cents})> byStatement =
          <String, ({String date, int cents})>{};
      void add(Map<String, dynamic> row, String date, int amount) {
        final String key =
            (row['statement_date'] as String?)?.substring(0, 10) ?? date;
        final ({String date, int cents}) known =
            byStatement[key] ?? (date: date, cents: 0);
        byStatement[key] = (
          date: date.compareTo(known.date) > 0 ? date : known.date,
          cents: known.cents + amount,
        );
      }

      for (final Map<String, dynamic> row in read[1]) {
        if (row['emi_plan_id'] != id) continue;
        // As claim_principal (migration 022): the principal always, the
        // interest, GST and fees only when the plan includes charges, the
        // converted purchase never.
        if (!emiExpenseOwed(row['emi_component'] as String?, includeCharges)) continue;
        total += toCents(_amount(row['amount']));
        final String date = (row['expense_date'] as String).substring(0, 10);
        if (first == null || date.compareTo(first) < 0) first = date;
        add(row, date, toCents(_amount(row['amount'])));
      }
      for (final Map<String, dynamic> row in read[2]) {
        if (row['emi_plan_id'] != id) continue;
        if (row['emi_component'] == 'conversion') continue;
        final String date = (row['txn_date'] as String).substring(0, 10);
        if (first == null || date.compareTo(first) < 0) first = date;
        if (!includeCharges) continue;
        final int amount = row['direction'] == 'debit'
            ? toCents(_amount(row['amount']))
            : -toCents(_amount(row['amount']));
        total += amount;
        add(row, date, amount);
      }
      final List<({String date, int cents})> owed = byStatement.values
          .where((({String date, int cents}) i) => i.cents > 0)
          .toList()
        ..sort((({String date, int cents}) a, ({String date, int cents}) b) =>
            a.date.compareTo(b.date));
      final String dated = first ??
          (plan['start_date'] as String?)?.substring(0, 10) ??
          ((plan['created_at'] as String?) ?? AppDateUtils.toDateString(AppDateUtils.today()))
              .substring(0, 10);
      sources[id] = ClaimSource(
        date: AppDateUtils.parseDate(dated),
        amount: total / 100,
        title: 'EMI · ${_clean(plan['title']) ?? 'EMI'}',
        cardId: plan['card_id'] as String?,
        emiPlanId: id,
        installments: owed
            .map((({String date, int cents}) i) => EmiClaimInstallment(
                  date: AppDateUtils.parseDate(i.date),
                  amount: i.cents / 100,
                ))
            .toList(),
      );
    }
    return sources;
  }

  /// The row [setExpensePaidFor] writes to mark a purchase — what the web app
  /// writes, so both apps read the claim the same way.
  static Map<String, dynamic> paidForRow({
    required String userId,
    required String expenseId,
    required PaidForDraft draft,
    required DateTime now,
  }) {
    final String? note = draft.note?.trim();
    final DateTime? due = draft.dueDate;
    return <String, dynamic>{
      'user_id': userId,
      'kind': 'reimbursable',
      'person': draft.person.trim(),
      'expense_id': expenseId,
      'due_date': due == null ? null : AppDateUtils.toDateString(due),
      'note': note == null || note.isEmpty ? null : note,
      'updated_at': now.toUtc().toIso8601String(),
    };
  }

  /// Marks an expense as paid on someone's behalf, or (with null) clears
  /// that. One statement either way. Clearing keeps any money already
  /// received, as plain money in on its account.
  Future<void> setExpensePaidFor({
    required String userId,
    required String expenseId,
    required PaidForDraft? paidFor,
  }) async {
    try {
      if (paidFor == null) {
        await _client
            .from(_table)
            .delete()
            .eq('user_id', userId)
            .eq('expense_id', expenseId);
        return;
      }
      await _client.from(_table).upsert(
            paidForRow(
              userId: userId,
              expenseId: expenseId,
              draft: paidFor,
              now: DateTime.now(),
            ),
            onConflict: 'expense_id',
          );
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }
}
