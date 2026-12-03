import '../models/expense.dart';
import '../models/expense_group.dart';
import '../repositories/expense_group_repository.dart';
import 'async_state.dart';

/// One group's page: the group, its expenses (newest first), its figures.
typedef GroupDetail = ({
  ExpenseGroup group,
  List<Expense> expenses,
  GroupSummary summary,
});

/// The user's expense groups — trips, events — with what each cost
/// (migration 026). Totals follow the spending rules: an expense paid for
/// someone is listed in its group, not counted.
///
/// Deleting a group deletes the group row only: the database ungroups its
/// expenses and keeps every one of them.
class ExpenseGroupProvider extends AsyncProvider {
  ExpenseGroupProvider(this._repository);

  final ExpenseGroupRepository _repository;

  List<ExpenseGroup> _groups = <ExpenseGroup>[];
  List<GroupSummary> _summaries = <GroupSummary>[];
  String? _userId;
  bool _stale = true;

  /// By name — the order the expense form offers them in.
  List<ExpenseGroup> get groups => List<ExpenseGroup>.unmodifiable(_groups);

  /// The most recent first, with totals.
  List<GroupSummary> get summaries =>
      List<GroupSummary>.unmodifiable(_summaries);

  ExpenseGroup? byId(String? id) {
    if (id == null) return null;
    for (final ExpenseGroup g in _groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  @override
  bool get isEmptyData => _summaries.isEmpty;

  /// Marks the totals out of date after an expense was written elsewhere.
  void invalidate() => _stale = true;

  Future<void> load({required String userId, bool force = false}) async {
    if (_userId != userId) {
      _userId = userId;
      _groups = <ExpenseGroup>[];
      _summaries = <GroupSummary>[];
      _stale = true;
    }
    if (!_stale && !force && isReady) return;
    if (_summaries.isEmpty) setLoading();
    try {
      final List<Object> read = await Future.wait<Object>(<Future<Object>>[
        _repository.fetchGroups(userId),
        _repository.fetchGroupedExpenses(userId),
        _repository.fetchExcludedIds(userId),
      ]);
      _groups = read[0] as List<ExpenseGroup>;
      _summaries = summariseGroups(
        _groups,
        read[1] as List<GroupedExpense>,
        read[2] as Set<String>,
      );
      _stale = false;
      setReady();
    } catch (error) {
      setError(error);
    }
  }

  /// One group's expenses and figures, read afresh; null when the group no
  /// longer exists.
  Future<GroupDetail?> detail({
    required String userId,
    required String groupId,
  }) async {
    final List<Object> read = await Future.wait<Object>(<Future<Object>>[
      _repository.fetchGroups(userId),
      _repository.fetchExpenses(userId: userId, groupId: groupId),
      _repository.fetchExcludedIds(userId),
    ]);
    ExpenseGroup? group;
    for (final ExpenseGroup g in read[0] as List<ExpenseGroup>) {
      if (g.id == groupId) group = g;
    }
    if (group == null) return null;
    final List<Expense> expenses = read[1] as List<Expense>;
    return (
      group: group,
      expenses: expenses,
      summary: summariseGroup(
        group,
        <GroupedExpense>[
          for (final Expense e in expenses)
            GroupedExpense(
              id: e.id,
              amount: e.amount,
              expenseDate: e.expenseDate,
              isPersonal: e.isPersonal,
              expenseGroupId: e.expenseGroupId,
            ),
        ],
        read[2] as Set<String>,
      ),
    );
  }

  /// Creates a group, or renames / re-dates one ([id] set). Returns it, so
  /// the expense form can pick a group it just made; null on failure
  /// ([errorMessage] says why).
  Future<ExpenseGroup?> save({
    required String userId,
    String? id,
    required String name,
    String? note,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    ExpenseGroup? saved;
    final bool ok = await guard(() async {
      saved = id == null
          ? await _repository.create(
              userId: userId,
              name: name,
              note: note,
              startDate: startDate,
              endDate: endDate,
            )
          : await _repository.update(
              userId: userId,
              id: id,
              name: name,
              note: note,
              startDate: startDate,
              endDate: endDate,
            );
    });
    if (!ok) return null;
    await load(userId: userId, force: true);
    return saved;
  }

  /// Deletes the group only; its expenses stay, ungrouped. Whether it worked.
  Future<bool> delete({required String userId, required String id}) async {
    final bool ok =
        await guard(() => _repository.delete(userId: userId, id: id));
    if (ok) await load(userId: userId, force: true);
    return ok;
  }

  /// Takes one expense out of its group (or puts it in [groupId]); the
  /// expense itself is kept as it is. Whether it worked.
  Future<bool> setExpenseGroup({
    required String userId,
    required String expenseId,
    required String? groupId,
  }) async {
    final bool ok = await guard(() => _repository.setExpenseGroup(
          userId: userId,
          expenseId: expenseId,
          groupId: groupId,
        ));
    if (ok) await load(userId: userId, force: true);
    return ok;
  }

  void reset() {
    _groups = <ExpenseGroup>[];
    _summaries = <GroupSummary>[];
    _userId = null;
    _stale = true;
    safeNotify();
  }
}
