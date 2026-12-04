/**
 * The whole of what the assistant may do to the database.
 *
 * This interface is the security boundary between the AI and the data. There
 * is no method that takes a table name, a column name, a filter expression or
 * SQL. Every method takes the authenticated `userId` from the verified JWT
 * and every implementation must scope by it — on top of the RLS that the
 * user-scoped client already enforces. A tool that needs something not on
 * this list has to add a method here, in review, rather than reach around it.
 */

export type CategoryRow = { id: string; name: string };

export type PaymentMethodRow = { id: string; name: string };

export type AccountRow = {
  id: string;
  bank_name: string;
  nickname: string;
  last4: string | null;
  opening_balance: number;
  is_active: boolean;
  /** A savings account (migration 027): tracked, but left out of the total balance. */
  is_savings?: boolean;
};

export type LedgerTotalRow = {
  account_id: string;
  direction: "debit" | "credit";
  amount: number;
};

export type ExpenseRow = {
  id: string;
  amount: number;
  expense_date: string;
  category_id: string | null;
  payment_method_id: string | null;
  bank_account_id: string | null;
  description: string | null;
  merchant: string | null;
};

export type IncomeRow = {
  id: string;
  amount: number;
  income_date: string;
  source: string | null;
  description: string | null;
  bank_account_id: string | null;
};

export type LedgerRow = {
  id: string;
  account_id: string;
  direction: "debit" | "credit";
  amount: number;
  txn_date: string;
  description: string | null;
  transfer_group_id: string | null;
  counterparty_account_id: string | null;
  created_at: string | null;
};

export type BudgetRow = {
  id: string;
  amount: number;
  category_id: string | null;
};

/** A row of `credit_cards` (migration 004). */
export type CardRow = {
  id: string;
  card_name: string;
  issuer: string;
  last4: string | null;
  is_active: boolean;
};

/**
 * A bill payment already on record for a card: a bank debit with
 * credit_card_id (`source: "bank"`), or a card-side payment in cash / not
 * tracked (`source: "card"`, credit_card_transactions kind 'payment').
 */
export type CardPaymentRow = {
  id: string;
  source: "bank" | "card";
  account_id: string | null;
  amount: number;
  txn_date: string;
};

export type NewCardPayment = {
  account_id: string;
  card_id: string;
  amount: number;
  txn_date: string;
  description: string | null;
  /** The card-side payment of the same bill, confirmed by the user: deleted with this write. */
  replaces: string | null;
};

/** A row of `tags` (migration 006): a label shared by both apps. */
export type TagRow = { id: string; name: string };

/** Which tagged rows a tag link joins: `expense_tags` or `income_tags`. */
export type TagKind = "expense" | "income";

/** One link: the expense or income row `row_id` carries tag `tag_id`. */
export type TagLinkRow = { tag_id: string; row_id: string };

/** Which optional migrations the database has. Mirrors SchemaCapabilities. */
export type Capabilities = {
  merchant: boolean;
  bankAccounts: boolean;
  expenseBankLink: boolean;
  incomeBankLink: boolean;
  transfers: boolean;
  /**
   * `expenses.is_personal` and `income.is_personal` (migration 019): rows kept
   * for someone else are left out of every read, as the apps leave them out
   * of every figure. Absent or false before it.
   */
  personal?: boolean;
  /** `credit_cards` and `expenses.credit_card_id` (migration 004). */
  creditCards?: boolean;
  /** `bank_accounts.is_savings` (migration 027): savings accounts left out of the total balance. */
  savingsAccounts?: boolean;
};

export type NewExpense = {
  amount: number;
  expense_date: string;
  category_id: string | null;
  payment_method_id: string | null;
  bank_account_id: string | null;
  /** A purchase on a credit card: an expense, never a bank movement (migration 004). */
  credit_card_id?: string | null;
  merchant: string | null;
  description: string | null;
};

export type NewIncome = {
  amount: number;
  income_date: string;
  source: string | null;
  description: string | null;
  bank_account_id: string | null;
};

export type NewLedgerRow = {
  account_id: string;
  direction: "debit" | "credit";
  amount: number;
  txn_date: string;
  description: string | null;
  category_id?: string | null;
  expense_id?: string;
  income_id?: string;
  transfer_group_id?: string;
  counterparty_account_id?: string;
};

export interface DbPort {
  capabilities(): Promise<Capabilities>;

  profileCurrency(userId: string): Promise<string | null>;
  listCategories(userId: string): Promise<CategoryRow[]>;
  listPaymentMethods(userId: string): Promise<PaymentMethodRow[]>;
  listAccounts(userId: string): Promise<AccountRow[]>;

  /** Every movement's account, direction and amount — for balances. */
  ledgerTotals(userId: string): Promise<LedgerTotalRow[]>;

  expensesInRange(
    userId: string,
    fromInclusive: string,
    toExclusive: string,
    limit: number,
  ): Promise<ExpenseRow[]>;

  incomeInRange(
    userId: string,
    fromInclusive: string,
    toExclusive: string,
    limit: number,
  ): Promise<IncomeRow[]>;

  recentExpenses(userId: string, limit: number): Promise<ExpenseRow[]>;
  recentIncome(userId: string, limit: number): Promise<IncomeRow[]>;

  ledgerForAccount(
    userId: string,
    accountId: string,
    fromInclusive: string | null,
    toExclusive: string | null,
    limit: number,
  ): Promise<LedgerRow[]>;

  /** Credits minus debits, optionally only before a date. */
  ledgerNet(userId: string, accountId: string, before: string | null): Promise<number>;

  budgetsForMonth(userId: string, monthFirstDay: string): Promise<BudgetRow[]>;

  /** The user's tags by name; empty before migration 006. */
  listTags(userId: string): Promise<TagRow[]>;

  /**
   * Tag links of one kind, for the given tags or — with null — every tag.
   * Empty before migration 006.
   */
  tagLinks(userId: string, kind: TagKind, tagIds: string[] | null): Promise<TagLinkRow[]>;

  /** Those of the given expenses dated in the range; either bound may be null. */
  expensesByIds(
    userId: string,
    ids: string[],
    fromInclusive: string | null,
    toExclusive: string | null,
  ): Promise<ExpenseRow[]>;

  /** Those of the given income rows dated in the range; either bound may be null. */
  incomeByIds(
    userId: string,
    ids: string[],
    fromInclusive: string | null,
    toExclusive: string | null,
  ): Promise<IncomeRow[]>;

  /**
   * The expenses that are not the user's spending — paid for someone else,
   * every expense of an EMI someone else pays back, purchases converted to
   * EMI (spending_excluded_expense_ids, migration 022, with the pre-022 rule
   * as a fallback). The apps leave out exactly these.
   */
  spendingExcludedExpenseIds(userId: string): Promise<string[]>;

  /** The user's credit cards; empty before migration 004. */
  listCards(userId: string): Promise<CardRow[]>;

  /** Bill payments of one card dated in the range, both kinds (inclusive bounds). */
  cardPaymentsBetween(
    userId: string,
    cardId: string,
    fromInclusive: string,
    toInclusive: string,
  ): Promise<CardPaymentRow[]>;

  /**
   * One bill payment from an account (record_card_payment, migration 022):
   * a single debit with credit_card_id — never an expense — which absorbs the
   * card-side copy in `replaces` in the same transaction.
   */
  recordCardPayment(userId: string, payment: NewCardPayment): Promise<{ id: string }>;

  insertExpense(userId: string, row: NewExpense): Promise<{ id: string }>;
  insertIncome(userId: string, row: NewIncome): Promise<{ id: string }>;

  /** One statement. Two rows for a transfer commit together or not at all. */
  insertLedgerRows(userId: string, rows: NewLedgerRow[]): Promise<void>;
}

/** Thrown by an adapter when the database refuses; carries no raw message. */
export class DbError extends Error {
  readonly code: string | null;

  constructor(code: string | null) {
    super(`database error ${code ?? "unknown"}`);
    this.name = "DbError";
    this.code = code;
  }
}
