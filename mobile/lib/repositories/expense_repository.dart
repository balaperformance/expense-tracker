import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/constants/app_constants.dart';
import '../core/errors/app_exception.dart';
import '../core/utils/date_utils.dart';
import '../models/expense.dart';
import '../models/expense_filter.dart';
import '../models/ledger_entry.dart';
import '../services/schema_capabilities.dart';
import '../services/sms/sms_expense_draft.dart';
import 'ledger_repository.dart';
import 'paging.dart';
import '../models/savings.dart';

/// Reads and writes `public.expenses`.
///
/// Every query is scoped with an explicit `user_id` filter. RLS already
/// enforces this server-side; the client-side filter keeps result sets small
/// and makes the intent obvious at the call site.
class ExpenseRepository {
  ExpenseRepository(this._client) : _ledger = LedgerRepository(_client);

  final SupabaseClient _client;

  /// Writes the debit that mirrors a bank-funded expense.
  final LedgerRepository _ledger;

  static const String _table = 'expenses';

  /// Optional columns are selected only when the migration that adds them has
  /// run, so the Phase 1 schema keeps working untouched.
  String get _optionalColumns {
    final String merchant = SchemaCapabilities.merchant ? ', merchant' : '';
    final String bank =
        SchemaCapabilities.expenseBankLink ? ', bank_account_id' : '';
    final String card =
        SchemaCapabilities.creditCards ? ', credit_card_id' : '';
    final String emi = SchemaCapabilities.emi
        ? ', emi_plan_id, emi_component, statement_date'
        : '';
    final String personal = SchemaCapabilities.personal ? ', is_personal' : '';
    final String group =
        SchemaCapabilities.expenseGroups ? ', expense_group_id' : '';
    return '$merchant$bank$card$emi$personal$group';
  }

  String get _select => 'id, user_id, amount, category_id, payment_method_id, '
      'expense_date, description, notes, created_at, updated_at'
      '$_optionalColumns, categories(*), payment_methods(*)';

  Future<void> _resolveCapabilities() =>
      SchemaCapabilities.resolve(_client);

  Future<List<Expense>> fetchPage({
    required String userId,
    required ExpenseFilter filter,
    required int page,
    int pageSize = AppConstants.pageSize,
  }) async {
    try {
      await _resolveCapabilities();

      PostgrestFilterBuilder<List<Map<String, dynamic>>> query =
          _client.from(_table).select(_select).eq('user_id', userId);

      query = _applyFilters(query, filter);

      final int from = page * pageSize;
      final List<Map<String, dynamic>> rows = await query
          .order(filter.sort.column, ascending: filter.sort.ascending)
          .order('created_at', ascending: false)
          .range(from, from + pageSize - 1);

      return rows.map(Expense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// All expenses in a month, used for dashboard and report aggregation.
  ///
  /// The date of the user's oldest expense — where the dashboard's month
  /// picker starts. Null when there are none.
  Future<DateTime?> fetchEarliestDate({required String userId}) async {
    try {
      final List<Map<String, dynamic>> rows = await _client
          .from(_table)
          .select('expense_date')
          .eq('user_id', userId)
          .order('expense_date', ascending: true)
          .limit(1);
      if (rows.isEmpty) return null;
      return DateTime.tryParse(rows.first['expense_date'] as String? ?? '');
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Bounded by [AppConstants.monthlyAggregateLimit]; a single month of
  /// personal spending sits far below that, and aggregating client-side
  /// avoids adding database views or RPCs to an existing schema.
  Future<List<Expense>> fetchForMonth({
    required String userId,
    required DateTime month,
  }) async {
    try {
      await _resolveCapabilities();
      final MonthRange range = AppDateUtils.monthRange(month);

      // Paged: one response is capped at the project's max-rows, which is
      // below this limit.
      final List<Map<String, dynamic>> rows = await fetchAllPages(
        postgrestPages(() => _client
            .from(_table)
            .select(_select)
            .eq('user_id', userId)
            .gte('expense_date', AppDateUtils.toDateString(range.start))
            .lt('expense_date',
                AppDateUtils.toDateString(range.endExclusive))
            .order('expense_date', ascending: false)
            .order('id')),
        max: AppConstants.monthlyAggregateLimit,
      );

      return rows.map(Expense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Expense ids per request when reading a tag's expenses: each is a
  /// 36-character uuid in the URL.
  static const int _tagBatch = 100;

  /// Every expense carrying one tag (migration 006), newest first — between
  /// [from] and [to] (inclusive) when given, all time otherwise. The tag's
  /// links are read first, then their expenses in batches. Empty before 006.
  Future<List<Expense>> fetchForTag({
    required String userId,
    required String tagId,
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      await _resolveCapabilities();
      if (!SchemaCapabilities.tags) return const <Expense>[];
      final List<Map<String, dynamic>> links =
          await fetchAllPages(postgrestPages(() => _client
              .from('expense_tags')
              .select('expense_id')
              .eq('user_id', userId)
              .eq('tag_id', tagId)
              .order('expense_id')));
      final List<String> ids = <String>[
        for (final Map<String, dynamic> row in links) row['expense_id'] as String,
      ];
      final List<List<String>> batches = <List<String>>[
        for (int i = 0; i < ids.length; i += _tagBatch)
          ids.sublist(i, i + _tagBatch < ids.length ? i + _tagBatch : ids.length),
      ];
      final List<List<Map<String, dynamic>>> pages = await Future.wait(
        batches.map((List<String> batch) {
          PostgrestFilterBuilder<List<Map<String, dynamic>>> query = _client
              .from(_table)
              .select(_select)
              .eq('user_id', userId)
              .inFilter('id', batch);
          if (from != null) {
            query = query.gte('expense_date', AppDateUtils.toDateString(from));
          }
          if (to != null) {
            query = query.lte('expense_date', AppDateUtils.toDateString(to));
          }
          return query;
        }),
      );
      final List<Expense> expenses = <Expense>[
        for (final List<Map<String, dynamic>> page in pages) ...page.map(Expense.fromMap),
      ];
      expenses.sort((Expense a, Expense b) {
        final int byDate = b.expenseDate.compareTo(a.expenseDate);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
      return expenses;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Every expense in one expense group (migration 026), newest first. Empty
  /// before the migration.
  Future<List<Expense>> fetchForGroup({
    required String userId,
    required String groupId,
  }) async {
    try {
      await _resolveCapabilities();
      if (!SchemaCapabilities.expenseGroups) return const <Expense>[];
      final List<Map<String, dynamic>> rows = await fetchAllPages(
        postgrestPages(() => _client
            .from(_table)
            .select(_select)
            .eq('user_id', userId)
            .eq('expense_group_id', groupId)
            .order('expense_date', ascending: false)
            .order('id')),
      );
      return rows.map(Expense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Every expense in an arbitrary day range, oldest first.
  ///
  /// Exists for export, which is the only caller that needs a window not
  /// aligned to a calendar month. [fetchForMonth] stays as it is so the
  /// dashboard and reports keep their existing, narrower query.
  ///
  /// `toExclusive` is exclusive, matching every other range query here; the
  /// export layer converts the user's inclusive end date once, in
  /// `ExportDateRange`.
  Future<List<Expense>> fetchRange({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
    Set<String> categoryIds = const <String>{},
    int limit = AppConstants.exportRowLimit,
  }) async {
    try {
      await _resolveCapabilities();

      final List<Map<String, dynamic>> rows = await fetchAllPages(
        postgrestPages(() {
          PostgrestFilterBuilder<List<Map<String, dynamic>>> query = _client
              .from(_table)
              .select(_select)
              .eq('user_id', userId)
              .gte('expense_date', AppDateUtils.toDateString(from))
              .lt('expense_date', AppDateUtils.toDateString(toExclusive));
          if (categoryIds.isNotEmpty) {
            query = query.inFilter('category_id', categoryIds.toList());
          }
          return query
              .order('expense_date', ascending: true)
              .order('created_at', ascending: true)
              .order('id');
        }),
        max: limit,
      );

      return rows.map(Expense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// The newest [limit] expenses dated from [from] up to [toExclusive],
  /// newest first — the history behind Quick add, so only what it reads: no
  /// notes, category or payment method rows.
  Future<List<Expense>> fetchRecent({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
    required int limit,
  }) async {
    try {
      await _resolveCapabilities();
      final List<Map<String, dynamic>> rows = await _client
          .from(_table)
          .select('id, user_id, amount, category_id, payment_method_id, '
              'expense_date, description, created_at$_optionalColumns')
          .eq('user_id', userId)
          .gte('expense_date', AppDateUtils.toDateString(from))
          .lt('expense_date', AppDateUtils.toDateString(toExclusive))
          .order('expense_date', ascending: false)
          .order('created_at', ascending: false)
          .limit(limit);
      return rows.map(Expense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// One expense with its category and payment method, for opening it from a
  /// report; null when it has been deleted since.
  Future<Expense?> fetchById({required String userId, required String id}) async {
    try {
      await _resolveCapabilities();
      final Map<String, dynamic>? row = await _client
          .from(_table)
          .select(_select)
          .eq('user_id', userId)
          .eq('id', id)
          .maybeSingle();
      return row == null ? null : Expense.fromMap(row);
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Ids of the expenses that are not the user's own spending: paid on
  /// someone else's behalf (migration 005), every instalment of an EMI
  /// someone else pays back (016), purchases converted to EMI (022), whose
  /// instalments are the spending instead, and money filed under the
  /// "Savings" category — put aside, not spent.
  ///
  /// With migration 022 this is the database's
  /// `spending_excluded_expense_ids` — the same list the web app, the push
  /// notifications and the assistant read (with Savings once 027 is in), so
  /// every total agrees. Savings is added here too, so the rule holds before
  /// 027.
  Future<Set<String>> fetchPaidForExpenseIds({required String userId}) async {
    final List<Object> read = await Future.wait<Object>(<Future<Object>>[
      _claimExcludedIds(userId),
      fetchSavingsExpenseIds(userId: userId),
    ]);
    return <String>{...read[0] as Set<String>, ...read[1] as List<String>};
  }

  /// Every expense filed under the user's "Savings" category (any letter
  /// case) — money put aside, not spent.
  Future<List<String>> fetchSavingsExpenseIds({required String userId}) async {
    try {
      final List<Map<String, dynamic>> categories = await _client
          .from('categories')
          .select('id, name')
          .eq('user_id', userId);
      final List<String> savings = <String>[
        for (final Map<String, dynamic> c in categories)
          if (isSavingsCategoryName(c['name'] as String?)) c['id'] as String,
      ];
      if (savings.isEmpty) return const <String>[];
      final List<Map<String, dynamic>> rows =
          await fetchAllPages(postgrestPages(() => _client
              .from(_table)
              .select('id')
              .eq('user_id', userId)
              .inFilter('category_id', savings)
              .order('id')));
      return <String>[for (final Map<String, dynamic> r in rows) r['id'] as String];
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// The claim and EMI rules of [fetchPaidForExpenseIds], read page by page
  /// when the database's list is as long as one response can hold.
  Future<Set<String>> _claimExcludedIds(String userId) async {
    try {
      await _resolveCapabilities();
      if (!SchemaCapabilities.treatments) return <String>{};
      if (SchemaCapabilities.cardAccounting) {
        final Object? data = await _client.rpc<Object?>(
          'spending_excluded_expense_ids',
          params: <String, dynamic>{'p_user': userId},
        );
        final Set<String> ids = excludedIdsFromRpc(data);
        if (ids.length < _rpcPageCap) return ids;
      }
      final List<Map<String, dynamic>> rows =
          await fetchAllPages(postgrestPages(() => _client
              .from('receivables')
              .select('id, expense_id')
              .eq('user_id', userId)
              .not('expense_id', 'is', null)
              .order('id')));
      final Set<String> ids = rows
          .map((Map<String, dynamic> r) => r['expense_id'] as String?)
          .whereType<String>()
          .toSet();
      if (SchemaCapabilities.emi) ids.addAll(await _emiPlanExpenseIds(userId));
      if (SchemaCapabilities.cardAccounting) {
        ids.addAll(await _convertedPurchaseIds(userId));
      }
      return ids;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// One PostgREST response at most: a list this long may have been cut.
  static const int _rpcPageCap = 1000;

  /// The ids in a `setof uuid` function's response: plain values, or rows
  /// named after the function.
  static Set<String> excludedIdsFromRpc(Object? data) {
    if (data is! List) return <String>{};
    return data
        .map((Object? v) => v is Map ? v.values.first : v)
        .whereType<String>()
        .toSet();
  }

  /// Purchases converted to EMI (migration 022).
  Future<List<String>> _convertedPurchaseIds(String userId) async {
    final List<Map<String, dynamic>> rows =
        await fetchAllPages(postgrestPages(() => _client
            .from(_table)
            .select('id')
            .eq('user_id', userId)
            .eq('emi_component', 'conversion')
            .order('id')));
    return rows.map((Map<String, dynamic> r) => r['id'] as String).toList();
  }

  /// Marks [expenseId] — a purchase on a card — as the original purchase of
  /// the EMI plan [planId] (migration 022): it stays on the card, but the
  /// plan's instalments are the spending instead. With a null [planId] the
  /// mark is taken off again. Only ever done on the user's say.
  Future<void> setEmiConversion({
    required String userId,
    required String expenseId,
    required String? planId,
  }) async {
    if (!SchemaCapabilities.cardAccounting) {
      throw const AppException(
        'Converting a purchase to EMI needs the 022 migration. Run '
        'ui/supabase/022_card_accounting.sql, then try again.',
      );
    }
    try {
      final PostgrestFilterBuilder<dynamic> query = _client
          .from(_table)
          .update(<String, dynamic>{
            'emi_plan_id': planId,
            'emi_component': planId == null ? null : 'conversion',
          })
          .eq('id', expenseId)
          .eq('user_id', userId)
          .not('credit_card_id', 'is', null);
      // Un-marking only ever touches a converted purchase.
      await (planId == null ? query.eq('emi_component', 'conversion') : query);
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Ids of the principal instalments of every plan someone else pays back
  /// (migration 016): never the user's own spending.
  Future<List<String>> _emiPlanExpenseIds(String userId) async {
    final List<Map<String, dynamic>> plans = await _client
        .from('emi_plans')
        .select('id')
        .eq('user_id', userId)
        .not('person', 'is', null);
    final List<String> planIds =
        plans.map((Map<String, dynamic> r) => r['id'] as String).toList();
    if (planIds.isEmpty) return const <String>[];
    final List<Map<String, dynamic>> rows =
        await fetchAllPages(postgrestPages(() => _client
            .from(_table)
            .select('id')
            .eq('user_id', userId)
            .inFilter('emi_plan_id', planIds)
            .order('id')));
    return rows.map((Map<String, dynamic> r) => r['id'] as String).toList();
  }

  /// How many expenses the reports read at most: years of daily spending.
  static const int historyRowLimit = 25000;

  /// The reports' history: lean rows (no joins, no notes), newest first, in
  /// the database's own column names. Thousands of rows are read at once, so
  /// they go straight to the insights engine rather than through [Expense].
  Future<List<Map<String, dynamic>>> fetchHistoryRows({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
  }) async {
    try {
      await _resolveCapabilities();
      return await fetchAllPages(
        postgrestPages(() => _client
            .from(_table)
            .select('id, amount, category_id, payment_method_id, '
                'expense_date, description$_optionalColumns')
            .eq('user_id', userId)
            .gte('expense_date', AppDateUtils.toDateString(from))
            .lt('expense_date', AppDateUtils.toDateString(toExclusive))
            .order('expense_date', ascending: false)
            .order('id')),
        max: historyRowLimit,
      );
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Month totals for a contiguous range, returned as `yyyy-MM` -> total.
  ///
  /// One request covers the whole trend chart instead of one per month.
  /// [exclude]: expenses that are not the user's own spending (paid for
  /// someone else), left out of every total — as are non-personal ones
  /// (migration 019).
  Future<Map<String, double>> fetchMonthlyTotals({
    required String userId,
    required DateTime from,
    required DateTime toExclusive,
    Set<String> exclude = const <String>{},
  }) async {
    try {
      final String personal =
          SchemaCapabilities.personal ? ', is_personal' : '';
      final List<Map<String, dynamic>> rows = await fetchAllPages(
        postgrestPages(() => _client
            .from(_table)
            .select('id, amount, expense_date$personal')
            .eq('user_id', userId)
            .gte('expense_date', AppDateUtils.toDateString(from))
            .lt('expense_date', AppDateUtils.toDateString(toExclusive))
            .order('id')),
        max: AppConstants.monthlyAggregateLimit * 12,
      );

      return monthlyTotals(
        rows
            .where((Map<String, dynamic> r) =>
                r['is_personal'] != false && !exclude.contains(r['id']))
            .toList(),
        'expense_date',
      );
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// [details]: what an imported statement printed about the payment, kept
  /// on its ledger movement (migration 007).
  Future<Expense> create(Expense expense, {MovementDetails? details}) async {
    try {
      await _resolveCapabilities();
      final Map<String, dynamic> row = await _client
          .from(_table)
          .insert(expense.toInsertMap(
            includeMerchant: SchemaCapabilities.merchant,
            includeBankLink: SchemaCapabilities.expenseBankLink,
            includeCardLink: SchemaCapabilities.creditCards,
            includeEmi: SchemaCapabilities.emi,
            includePersonal: SchemaCapabilities.personal,
            includeGroup: SchemaCapabilities.expenseGroups,
          ))
          .select(_select)
          .single();

      final Expense created = Expense.fromMap(row);
      try {
        await _syncLedger(created, details: details);
      } catch (_) {
        // A new expense whose ledger movement could not be written is taken
        // back out, so a failed save never leaves spending recorded with no
        // balance change — and saving again cannot double it. Deleting it
        // also removes a movement that did reach the database. Best effort:
        // the original failure is what is reported.
        try {
          await _client.from(_table).delete().eq('id', created.id).eq('user_id', created.userId);
        } catch (_) {}
        rethrow;
      }
      return created;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// [writeEmiPlan]: also write which EMI plan the expense belongs to (the
  /// expense form); otherwise the link is left as it is. [writeGroup]: also
  /// write its expense group (the expense form; migration 026).
  Future<Expense> update(
    Expense expense, {
    bool writeEmiPlan = false,
    bool writeGroup = false,
  }) async {
    try {
      await _resolveCapabilities();
      final Map<String, dynamic> patch = expense.toUpdateMap(
        includeMerchant: SchemaCapabilities.merchant,
        includeBankLink: SchemaCapabilities.expenseBankLink,
        includeCardLink: SchemaCapabilities.creditCards,
        includePersonal: SchemaCapabilities.personal,
        includeEmiPlan: writeEmiPlan && SchemaCapabilities.emi,
        includeGroup: writeGroup && SchemaCapabilities.expenseGroups,
      )..['updated_at'] = DateTime.now().toUtc().toIso8601String();

      final Map<String, dynamic> row = await _client
          .from(_table)
          .update(patch)
          .eq('id', expense.id)
          .eq('user_id', expense.userId)
          .select(_select)
          .single();

      final Expense updated = Expense.fromMap(row);
      // Re-sync rather than patch: this covers switching between accounts,
      // switching to Cash, and changing amount or date, in one path.
      await _syncLedger(updated);
      return updated;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// The matching ledger row is removed by `ON DELETE CASCADE`, so there is
  /// nothing to clean up here and no window where a movement can be orphaned.
  Future<void> delete({required String userId, required String id}) async {
    try {
      await _client.from(_table).delete().eq('id', id).eq('user_id', userId);
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Every purchase on one card — or on any card when [cardId] is null —
  /// over the whole history, since a card's outstanding is the sum of all of
  /// them. Read page by page.
  Future<List<Expense>> fetchForCreditCard({
    required String userId,
    String? cardId,
  }) async {
    try {
      await _resolveCapabilities();
      if (!SchemaCapabilities.creditCards) return <Expense>[];
      final List<Map<String, dynamic>> rows =
          await fetchAllPages(postgrestPages(() {
        final PostgrestFilterBuilder<List<Map<String, dynamic>>> query =
            _client.from(_table).select(_select).eq('user_id', userId);
        return (cardId != null
                ? query.eq('credit_card_id', cardId)
                : query.not('credit_card_id', 'is', null))
            .order('id');
      }));
      return rows.map(Expense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Mirrors an expense into the ledger.
  ///
  /// A cash expense (no account) produces no movement, which is what keeps
  /// cash spending from touching any bank balance — and so does a card
  /// purchase, which carries no bank account.
  Future<void> _syncLedger(Expense expense, {MovementDetails? details}) async {
    if (!SchemaCapabilities.phase2Ready) return;
    await _ledger.syncForExpense(
      userId: expense.userId,
      expenseId: expense.id,
      accountId: expense.bankAccountId,
      amount: expense.amount,
      date: expense.expenseDate,
      description: expense.title,
      categoryId: expense.categoryId,
      details: details,
    );
  }

  /// Looks for an expense that already records this bank message.
  ///
  /// Two checks, strongest first:
  ///
  ///  * By reference. A transaction id is unique to the transaction, so the
  ///    same SMS pasted twice — or forwarded and pasted weeks later — is
  ///    caught exactly. The id lives in `notes`, in the fixed format
  ///    [SmsReferenceNote] writes, which is why both sides read it from
  ///    there rather than each formatting their own.
  ///  * By shape. Most messages carry no reference at all, so an expense on
  ///    the same day, for the same amount, from the same account is reported
  ///    as a likely repeat.
  ///
  /// The second check can be wrong — buying the same coffee twice in a day is
  /// perfectly ordinary. It is therefore a warning the review screen shows,
  /// never a refusal: the user is told and decides.
  ///
  /// Returns null when nothing looks like a repeat, and also when the lookup
  /// itself fails. A duplicate *warning* is a convenience, and failing to
  /// fetch one must not stop someone recording a real expense.
  Future<Expense?> findPossibleDuplicate({
    required String userId,
    required double amount,
    required DateTime date,
    String? reference,
    String? bankAccountId,
    String? creditCardId,
  }) async {
    try {
      await _resolveCapabilities();

      if (reference != null && reference.trim().isNotEmpty) {
        final String term =
            _sanitiseSearch(SmsReferenceNote.searchTerm(reference));
        if (term.isNotEmpty) {
          final List<Map<String, dynamic>> byReference = await _client
              .from(_table)
              .select(_select)
              .eq('user_id', userId)
              .ilike('notes', '%$term%')
              .limit(1);

          if (byReference.isNotEmpty) {
            return Expense.fromMap(byReference.first);
          }
        }
      }

      PostgrestFilterBuilder<List<Map<String, dynamic>>> query = _client
          .from(_table)
          .select(_select)
          .eq('user_id', userId)
          .eq('amount', amount)
          .eq('expense_date', AppDateUtils.toDateString(date));

      if (SchemaCapabilities.expenseBankLink) {
        query = bankAccountId == null || creditCardId != null
            ? query.isFilter('bank_account_id', null)
            : query.eq('bank_account_id', bankAccountId);
      }
      if (SchemaCapabilities.creditCards) {
        query = creditCardId == null
            ? query.isFilter('credit_card_id', null)
            : query.eq('credit_card_id', creditCardId);
      }

      final List<Map<String, dynamic>> byShape = await query.limit(1);
      return byShape.isEmpty ? null : Expense.fromMap(byShape.first);
    } catch (_) {
      return null;
    }
  }

  PostgrestFilterBuilder<List<Map<String, dynamic>>> _applyFilters(
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query,
    ExpenseFilter filter,
  ) {
    PostgrestFilterBuilder<List<Map<String, dynamic>>> result = query;

    if (filter.categoryIds.isNotEmpty) {
      result = result.inFilter('category_id', filter.categoryIds.toList());
    }
    if (filter.paymentMethodIds.isNotEmpty) {
      result = result.inFilter(
        'payment_method_id',
        filter.paymentMethodIds.toList(),
      );
    }
    if (filter.from != null) {
      result = result.gte(
        'expense_date',
        AppDateUtils.toDateString(filter.from!),
      );
    }
    if (filter.to != null) {
      result = result.lte('expense_date', AppDateUtils.toDateString(filter.to!));
    }

    final String term = _sanitiseSearch(filter.search);
    if (term.isNotEmpty) {
      final List<String> clauses = <String>[
        'description.ilike.%$term%',
        'notes.ilike.%$term%',
        if (SchemaCapabilities.merchant) 'merchant.ilike.%$term%',
      ];
      result = result.or(clauses.join(','));
    }

    return result;
  }

  /// Strips characters that would break PostgREST `or=` clause parsing.
  static String _sanitiseSearch(String raw) =>
      raw.trim().replaceAll(RegExp(r'[,()*%\\]'), '');
}
