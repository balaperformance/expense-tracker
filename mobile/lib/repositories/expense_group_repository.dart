import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors/app_exception.dart';
import '../core/utils/date_utils.dart';
import '../models/expense.dart';
import '../models/expense_group.dart';
import '../services/schema_capabilities.dart';
import 'expense_repository.dart';
import 'paging.dart';

/// Reads and writes expense groups (migration 026, shared with the web app).
///
/// Deleting a group is one delete of the group row: the database's
/// ON DELETE SET NULL ungroups its expenses in the same statement, so no
/// expense is ever deleted, moved or changed in any other way.
class ExpenseGroupRepository {
  const ExpenseGroupRepository(this._client, {required ExpenseRepository expenses})
      : _expenses = expenses;

  final SupabaseClient _client;
  final ExpenseRepository _expenses;

  static const String _table = 'expense_groups';
  static const String _columns =
      'id, user_id, name, note, start_date, end_date, created_at';

  /// Every group the user has, by name; empty before migration 026.
  Future<List<ExpenseGroup>> fetchGroups(String userId) async {
    await SchemaCapabilities.resolve(_client);
    if (!SchemaCapabilities.expenseGroups) return const <ExpenseGroup>[];
    try {
      final List<Map<String, dynamic>> rows = await _client
          .from(_table)
          .select(_columns)
          .eq('user_id', userId)
          .order('name');
      return rows.map(ExpenseGroup.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  Map<String, dynamic> _writable({
    required String name,
    String? note,
    DateTime? startDate,
    DateTime? endDate,
  }) =>
      <String, dynamic>{
        'name': ExpenseGroup.normaliseName(name),
        'note': note == null || note.trim().isEmpty ? null : note.trim(),
        'start_date':
            startDate == null ? null : AppDateUtils.toDateString(startDate),
        'end_date': endDate == null ? null : AppDateUtils.toDateString(endDate),
      };

  /// A name already taken reads as such, not as the database's generic
  /// "already exists".
  Never _mapped(Object error) {
    if (error is PostgrestException && error.code == '23505') {
      throw const AppException('There is already a group with that name.');
    }
    throw ErrorMapper.map(error);
  }

  Future<ExpenseGroup> create({
    required String userId,
    required String name,
    String? note,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final Map<String, dynamic> row = await _client
          .from(_table)
          .insert(<String, dynamic>{
            'user_id': userId,
            ..._writable(name: name, note: note, startDate: startDate, endDate: endDate),
          })
          .select(_columns)
          .single();
      return ExpenseGroup.fromMap(row);
    } catch (error) {
      _mapped(error);
    }
  }

  Future<ExpenseGroup> update({
    required String userId,
    required String id,
    required String name,
    String? note,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    try {
      final Map<String, dynamic> row = await _client
          .from(_table)
          .update(<String, dynamic>{
            ..._writable(name: name, note: note, startDate: startDate, endDate: endDate),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', id)
          .eq('user_id', userId)
          .select(_columns)
          .single();
      return ExpenseGroup.fromMap(row);
    } catch (error) {
      _mapped(error);
    }
  }

  /// Removes the group only. Its expenses are ungrouped by the database
  /// (ON DELETE SET NULL) and kept.
  Future<void> delete({required String userId, required String id}) async {
    try {
      await _client.from(_table).delete().eq('id', id).eq('user_id', userId);
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Puts one expense in [groupId], or in none (null) — "Remove from group".
  /// Only the link changes: the amount, date, account, ledger and tags are
  /// not touched.
  Future<void> setExpenseGroup({
    required String userId,
    required String expenseId,
    required String? groupId,
  }) async {
    try {
      await _client.from('expenses').update(<String, dynamic>{
        'expense_group_id': groupId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', expenseId).eq('user_id', userId);
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// Every grouped expense, lean — what the groups list needs for its totals.
  Future<List<GroupedExpense>> fetchGroupedExpenses(String userId) async {
    await SchemaCapabilities.resolve(_client);
    if (!SchemaCapabilities.expenseGroups) return const <GroupedExpense>[];
    final String personal = SchemaCapabilities.personal ? ', is_personal' : '';
    try {
      final List<Map<String, dynamic>> rows =
          await fetchAllPages(postgrestPages(() => _client
              .from('expenses')
              .select('id, amount, expense_date, expense_group_id$personal')
              .eq('user_id', userId)
              .not('expense_group_id', 'is', null)
              .order('id')));
      return rows.map(GroupedExpense.fromMap).toList();
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  /// One group's expenses, newest first.
  Future<List<Expense>> fetchExpenses({
    required String userId,
    required String groupId,
  }) =>
      _expenses.fetchForGroup(userId: userId, groupId: groupId);

  /// The expenses that are not spending (paid for someone, EMI conversions),
  /// for the groups' totals.
  Future<Set<String>> fetchExcludedIds(String userId) =>
      _expenses.fetchPaidForExpenseIds(userId: userId);
}
