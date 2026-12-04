import '../core/utils/text.dart';

/// What an account is: a bank account, or the user's cash in hand
/// (`bank_accounts.kind`, migration 011 — one per user). The cash balance is
/// an ordinary account in the ledger, so a withdrawal is a transfer into it
/// and a cash expense comes out of it, never income or spending twice.
enum AccountKind {
  bank('bank'),
  cash('cash');

  const AccountKind(this.wire);

  final String wire;

  static AccountKind fromWire(String? value) =>
      value == 'cash' ? AccountKind.cash : AccountKind.bank;
}

/// Row of `public.bank_accounts`.
///
/// [openingBalance] is the only stored money figure. The live balance is
/// always derived from the ledger, never written back here, so the ledger
/// stays the single source of truth for movement.
class BankAccount {
  const BankAccount({
    required this.id,
    required this.userId,
    required this.bankName,
    required this.nickname,
    this.last4,
    this.openingBalance = 0,
    this.isActive = true,
    this.createdAt,
    this.kind = AccountKind.bank,
    this.isSavings = false,
  });

  /// The cash account's name — also what web and older phone builds show.
  static const String cashName = 'Cash';

  final String id;
  final String userId;
  final String bankName;
  final String nickname;
  final String? last4;
  final double openingBalance;
  final bool isActive;
  final DateTime? createdAt;
  final AccountKind kind;

  /// A savings account (migration 027): tracked — balance, statement,
  /// transfers — but left out of the total balance. False before 027.
  final bool isSavings;

  bool get isCash => kind == AccountKind.cash;

  /// The line under the name: the bank and last digits, or "Cash in hand".
  String get bankLine {
    if (isCash) return 'Cash in hand';
    final String? digits = last4?.trim();
    return digits == null || digits.isEmpty ? bankName : '$bankName •••• $digits';
  }

  /// The user's open cash account, if they keep one.
  static BankAccount? cashOf(Iterable<BankAccount> accounts) {
    for (final BankAccount account in accounts) {
      if (account.isCash && account.isActive) return account;
    }
    return null;
  }

  /// "HDFC •••• 4821" — what the picker and statement header show.
  String get displayLabel {
    final String? digits = last4?.trim();
    if (isCash || digits == null || digits.isEmpty) return nickname;
    return '$nickname •••• $digits';
  }

  String get initial =>
      bankName.trim().isEmpty ? '?' : bankName.trim()[0].toUpperCase();

  factory BankAccount.fromMap(Map<String, dynamic> map) {
    return BankAccount(
      id: map['id'] as String,
      userId: map['user_id'] as String,
      bankName: (map['bank_name'] as String?) ?? 'Bank',
      nickname: (map['nickname'] as String?) ?? 'Account',
      last4: map['last4'] as String?,
      openingBalance: (map['opening_balance'] as num?)?.toDouble() ?? 0,
      isActive: (map['is_active'] as bool?) ?? true,
      createdAt: map['created_at'] == null
          ? null
          : DateTime.parse(map['created_at'] as String),
      // Absent before migration 011: every account is then a bank account.
      kind: AccountKind.fromWire(map['kind'] as String?),
      isSavings: map['is_savings'] == true,
    );
  }

  /// [includeSavings]: migration 027 is in, so the savings flag is written.
  /// Cash is never a savings account.
  Map<String, dynamic> toInsertMap({bool includeSavings = false}) => <String, dynamic>{
        'user_id': userId,
        'bank_name': bankName.trim(),
        'nickname': nickname.trim(),
        'last4': blankToNull(last4),
        'opening_balance': openingBalance,
        'is_active': isActive,
        // Only a cash account names its kind: the column defaults to 'bank',
        // and a database without it (before 011) can still take bank accounts.
        if (isCash) 'kind': kind.wire,
        if (includeSavings) 'is_savings': isSavings && !isCash,
      };

  Map<String, dynamic> toUpdateMap({bool includeSavings = false}) => <String, dynamic>{
        'bank_name': bankName.trim(),
        'nickname': nickname.trim(),
        'last4': blankToNull(last4),
        'opening_balance': openingBalance,
        if (includeSavings) 'is_savings': isSavings && !isCash,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

  BankAccount copyWith({
    String? bankName,
    String? nickname,
    String? last4,
    double? openingBalance,
    bool? isSavings,
  }) {
    return BankAccount(
      id: id,
      userId: userId,
      bankName: bankName ?? this.bankName,
      nickname: nickname ?? this.nickname,
      last4: last4 ?? this.last4,
      openingBalance: openingBalance ?? this.openingBalance,
      isActive: isActive,
      createdAt: createdAt,
      kind: kind,
      isSavings: isSavings ?? this.isSavings,
    );
  }
}

/// An account plus its derived balance.
class BankAccountBalance {
  const BankAccountBalance({
    required this.account,
    required this.totalCredits,
    required this.totalDebits,
  });

  final BankAccount account;
  final double totalCredits;
  final double totalDebits;

  /// Opening balance plus every movement ever recorded.
  double get currentBalance =>
      account.openingBalance + totalCredits - totalDebits;

  bool get isOverdrawn => currentBalance < 0;
}
