import '../core/utils/date_utils.dart';
import 'expense_category.dart';
import 'payment_method.dart';
import '../core/utils/text.dart';

/// Row of `public.expenses`, optionally with its joined category and
/// payment method.
///
/// `merchant` requires the additive migration documented in the setup notes
/// (`alter table public.expenses add column if not exists merchant text`).
class Expense {
  const Expense({
    required this.id,
    required this.userId,
    required this.amount,
    required this.expenseDate,
    this.categoryId,
    this.paymentMethodId,
    this.bankAccountId,
    this.creditCardId,
    this.merchant,
    this.description,
    this.notes,
    this.emiPlanId,
    this.emiComponent,
    this.statementDate,
    this.isPersonal = true,
    this.expenseGroupId,
    this.createdAt,
    this.updatedAt,
    this.category,
    this.paymentMethod,
  });

  final String id;
  final String userId;
  final double amount;
  final DateTime expenseDate;
  final String? categoryId;
  final String? paymentMethodId;

  /// Bank account the money left. Null means Cash: no ledger movement is
  /// created, so cash spending can never change a bank balance.
  final String? bankAccountId;

  /// Set for a credit-card purchase (migration 004): it raises that card's
  /// outstanding and never touches a bank balance, so an expense is paid from
  /// an account or a card, never both.
  final String? creditCardId;

  final String? merchant;
  final String? description;
  final String? notes;

  /// The EMI plan this is an instalment of (migration 016), and which part
  /// ('principal', 'interest', 'tax' or 'fee'; 'conversion' for the original
  /// purchase a plan converted to EMI, migration 022).
  final String? emiPlanId;
  final String? emiComponent;

  /// The original purchase of an EMI plan (migration 022): it stays on the
  /// card, but the plan's monthly instalments are the spending instead.
  bool get isConvertedToEmi => emiComponent == 'conversion';

  /// The card statement it was billed on, when an import knew it: it is
  /// filed under that cycle, not the date's.
  final DateTime? statementDate;

  /// False: spent on someone else's behalf, with their money (migration
  /// 019). Listed, but never counted as the user's spending. True before 019.
  final bool isPersonal;

  /// The expense group — a trip, an event — it belongs to (migration 026);
  /// null: none. See `models/expense_group.dart`.
  final String? expenseGroupId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Populated when the query selects the embedded relations.
  final ExpenseCategory? category;
  final PaymentMethod? paymentMethod;

  String get categoryName => category?.name ?? 'Uncategorised';

  /// Primary line in a transaction row: merchant, else description,
  /// else category.
  String get title {
    final String? m = merchant?.trim();
    if (m != null && m.isNotEmpty) return m;
    final String? d = description?.trim();
    if (d != null && d.isNotEmpty) return d;
    return categoryName;
  }

  /// Secondary line, suppressed when it would repeat [title].
  String? get subtitle {
    final String? d = description?.trim();
    if (d != null && d.isNotEmpty && d != title) return d;
    return null;
  }

  factory Expense.fromMap(Map<String, dynamic> map) {
    final Object? categoryJoin = map['categories'];
    final Object? paymentJoin = map['payment_methods'];

    return Expense(
      id: map['id'] as String,
      userId: map['user_id'] as String,
      amount: (map['amount'] as num?)?.toDouble() ?? 0,
      expenseDate: AppDateUtils.parseDate(map['expense_date'] as String),
      categoryId: map['category_id'] as String?,
      paymentMethodId: map['payment_method_id'] as String?,
      bankAccountId: map['bank_account_id'] as String?,
      creditCardId: map['credit_card_id'] as String?,
      merchant: map['merchant'] as String?,
      description: map['description'] as String?,
      notes: map['notes'] as String?,
      emiPlanId: map['emi_plan_id'] as String?,
      emiComponent: map['emi_component'] as String?,
      statementDate: map['statement_date'] == null
          ? null
          : AppDateUtils.parseDate(map['statement_date'] as String),
      // Only an explicit false is non-personal: rows read before migration
      // 019 have no such column.
      isPersonal: map['is_personal'] != false,
      expenseGroupId: map['expense_group_id'] as String?,
      createdAt: map['created_at'] == null
          ? null
          : DateTime.parse(map['created_at'] as String),
      updatedAt: map['updated_at'] == null
          ? null
          : DateTime.parse(map['updated_at'] as String),
      category: categoryJoin is Map<String, dynamic>
          ? ExpenseCategory.fromMap(categoryJoin)
          : null,
      paymentMethod: paymentJoin is Map<String, dynamic>
          ? PaymentMethod.fromMap(paymentJoin)
          : null,
    );
  }

  /// Optional columns are included only when the migration that adds them has
  /// been applied, so the same code works before and after.
  /// [includeEmi]: migration 016 is in place and the instalment columns
  /// should be written (a new row); an edit leaves them as they are.
  /// [includePersonal]: migration 019 is in place, so [isPersonal] is written.
  /// [includeEmiPlan] (update only): write which EMI plan the row belongs to
  /// — the expense form does; every other edit leaves it as it is.
  Map<String, dynamic> toInsertMap({
    required bool includeMerchant,
    required bool includeBankLink,
    bool includeCardLink = false,
    bool includeEmi = false,
    bool includePersonal = false,
    bool includeGroup = false,
  }) {
    final Map<String, dynamic> map = <String, dynamic>{
      'user_id': userId,
      'amount': amount,
      'expense_date': AppDateUtils.toDateString(expenseDate),
      'category_id': categoryId,
      'payment_method_id': paymentMethodId,
      'description': blankToNull(description),
      'notes': blankToNull(notes),
    };
    if (includeMerchant) map['merchant'] = blankToNull(merchant);
    _writeFunding(map, includeBankLink, includeCardLink);
    if (includeEmi) _writeEmi(map);
    if (includePersonal) map['is_personal'] = isPersonal;
    if (includeGroup) map['expense_group_id'] = expenseGroupId;
    return map;
  }

  Map<String, dynamic> toUpdateMap({
    required bool includeMerchant,
    required bool includeBankLink,
    bool includeCardLink = false,
    bool includePersonal = false,
    bool includeEmiPlan = false,
    bool includeGroup = false,
  }) {
    final Map<String, dynamic> map = <String, dynamic>{
      'amount': amount,
      'expense_date': AppDateUtils.toDateString(expenseDate),
      'category_id': categoryId,
      'payment_method_id': paymentMethodId,
      'description': blankToNull(description),
      'notes': blankToNull(notes),
    };
    if (includeMerchant) map['merchant'] = blankToNull(merchant);
    _writeFunding(map, includeBankLink, includeCardLink);
    if (includePersonal) map['is_personal'] = isPersonal;
    if (includeEmiPlan) {
      map['emi_plan_id'] = emiPlanId;
      // A part of a plan means nothing without the plan.
      if (emiPlanId == null) map['emi_component'] = null;
    }
    // Null takes the expense out of its group; only the expense form writes it.
    if (includeGroup) map['expense_group_id'] = expenseGroupId;
    return map;
  }

  void _writeEmi(Map<String, dynamic> map) {
    map['emi_plan_id'] = emiPlanId;
    map['emi_component'] = emiComponent;
    map['statement_date'] =
        statementDate == null ? null : AppDateUtils.toDateString(statementDate!);
  }

  /// One funding source: a card purchase must not also debit a bank account.
  /// Without the card column (no migration 004) the card is never written,
  /// so the row keeps behaving exactly as before.
  void _writeFunding(
    Map<String, dynamic> map,
    bool includeBankLink,
    bool includeCardLink,
  ) {
    final String? card = includeCardLink ? creditCardId : null;
    if (includeBankLink) map['bank_account_id'] = card != null ? null : bankAccountId;
    if (includeCardLink) map['credit_card_id'] = card;
  }

  Expense copyWith({
    double? amount,
    DateTime? expenseDate,
    String? categoryId,
    String? paymentMethodId,
    String? bankAccountId,
    String? merchant,
    String? description,
    String? notes,
    bool? isPersonal,
  }) {
    return Expense(
      id: id,
      userId: userId,
      amount: amount ?? this.amount,
      expenseDate: expenseDate ?? this.expenseDate,
      categoryId: categoryId ?? this.categoryId,
      paymentMethodId: paymentMethodId ?? this.paymentMethodId,
      bankAccountId: bankAccountId ?? this.bankAccountId,
      creditCardId: creditCardId,
      merchant: merchant ?? this.merchant,
      description: description ?? this.description,
      notes: notes ?? this.notes,
      emiPlanId: emiPlanId,
      emiComponent: emiComponent,
      statementDate: statementDate,
      isPersonal: isPersonal ?? this.isPersonal,
      expenseGroupId: expenseGroupId,
      createdAt: createdAt,
      updatedAt: updatedAt,
      category: category,
      paymentMethod: paymentMethod,
    );
  }
}
