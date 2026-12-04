import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/date_utils.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/validators.dart';
import '../../models/bank_account.dart';
import '../../models/credit_card.dart';
import '../../models/emi_plan.dart';
import '../../models/expense_category.dart';
import '../../models/payment_method.dart';
import '../../models/receivable.dart';
import '../../models/tag.dart';
import '../../providers/category_provider.dart';
import '../../providers/credit_card_provider.dart';
import '../../providers/payment_method_provider.dart';
import '../../providers/receivable_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/statement_import_provider.dart';
import '../../services/schema_capabilities.dart';
import '../../widgets/common/app_buttons.dart';
import '../../widgets/common/app_fields.dart';
import '../../widgets/common/app_sheet.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/state_views.dart';
import '../../widgets/common/surface_card.dart';
import '../../widgets/expense_fields.dart';
import '../../widgets/paid_for_field.dart';
import '../../widgets/tag_field.dart';
import '../../models/savings.dart';

/// The other side of a transfer, as the review item stores it.
class _Target {
  const _Target.account(String this.accountId)
      : type = 'account',
        cardId = null;
  const _Target.card(String this.cardId)
      : type = 'card',
        accountId = null;
  const _Target.cash()
      : type = 'cash',
        accountId = null,
        cardId = null;

  final String type;
  final String? accountId;
  final String? cardId;

  static _Target? of(ImportRow row) => switch (row.transferTargetType) {
        'account' when row.transferAccountId != null =>
          _Target.account(row.transferAccountId!),
        'card' when row.transferCardId != null => _Target.card(row.transferCardId!),
        'cash' => const _Target.cash(),
        _ => null,
      };

  Map<String, Object?> toJson() => <String, Object?>{
        'type': type,
        if (accountId != null) 'accountId': accountId,
        if (cardId != null) 'cardId': cardId,
      };

  @override
  bool operator ==(Object other) =>
      other is _Target &&
      other.type == type &&
      other.accountId == accountId &&
      other.cardId == cardId;

  @override
  int get hashCode => Object.hash(type, accountId, cardId);
}

/// The answer to "is this a possible duplicate?", applied to the review list
/// straight away — the sheet's own edits still wait for Done.
class _DuplicateAnswer extends StatelessWidget {
  const _DuplicateAnswer({required this.row, required this.provider});

  final ImportRow row;
  final StatementImportProvider provider;

  @override
  Widget build(BuildContext context) {
    if (row.duplicateDecision != null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: AppButton(
          label: 'Change answer',
          icon: Icons.refresh_rounded,
          size: AppButtonSize.small,
          variant: AppButtonVariant.ghost,
          onPressed: () => provider.decideDuplicate(row.id, null),
        ),
      );
    }
    // A bill payment already recorded on the card alone (migration 022): the
    // same payment replaces that record when imported, a different one is
    // imported on its own. Never merged on a guess.
    final bool cardPayment = row.cardPaymentDuplicate;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: <Widget>[
        AppButton(
          label: cardPayment ? 'Same payment' : "Yes, it's a duplicate",
          icon: Icons.content_copy_rounded,
          size: AppButtonSize.small,
          variant: AppButtonVariant.secondary,
          onPressed: () => provider.decideDuplicate(row.id, 'duplicate'),
        ),
        AppButton(
          label: cardPayment ? 'Different' : 'No, keep it',
          icon: Icons.check_rounded,
          size: AppButtonSize.small,
          variant: AppButtonVariant.tonal,
          onPressed: () => provider.decideDuplicate(row.id, 'notDuplicate'),
        ),
      ],
    );
  }
}

/// Edits one statement row before import. Nothing is saved from here — only
/// the review list changes. Pops 'saved' or 'removed'.
class ImportRowSheet extends StatefulWidget {
  const ImportRowSheet({super.key, required this.row});

  final ImportRow row;

  @override
  State<ImportRowSheet> createState() => _ImportRowSheetState();
}

class _ImportRowSheetState extends State<ImportRowSheet> {
  static const Map<String, String> _kindLabels = <String, String>{
    'expense': 'Expense',
    'income': 'Income',
    'refund': 'Refund',
    'transfer': 'Transfer',
    'reimbursement': 'Repayment',
  };

  late final TextEditingController _description =
      TextEditingController(text: widget.row.description);
  late final TextEditingController _amount =
      TextEditingController(text: Formatters.amountInput(widget.row.amount));
  late final TextEditingController _payee =
      TextEditingController(text: widget.row.counterparty ?? '');
  late final TextEditingController _source = TextEditingController(
    text: widget.row.kind == 'income' ? (widget.row.category ?? '') : '',
  );
  late final TextEditingController _notes =
      TextEditingController(text: widget.row.notes ?? '');
  final TextEditingController _tagDraft = TextEditingController();

  /// Who it was paid for, or who is paying back; a repayment starts from the
  /// payer the bank printed.
  late final TextEditingController _person = TextEditingController(
    text: widget.row.person.isNotEmpty
        ? widget.row.person
        : (widget.row.kind == 'reimbursement' ? (widget.row.counterparty ?? '') : ''),
  );
  late bool _reimbursable = widget.row.reimbursable;

  /// An expense or income of the user's own money, or someone else's
  /// (migration 019).
  late bool _isPersonal = widget.row.isPersonal;

  /// An expense's payment method: the user's choice, else what the
  /// statement's channel (UPI, card, net banking) suggests.
  late final String? _suggestedMethod = widget.row.hasPaymentMethodChoice
      ? widget.row.paymentMethodId
      : widget.row.suggestedPaymentMethod(
          context.read<PaymentMethodProvider?>()?.methods ?? const <PaymentMethod>[]);
  late String? _paymentMethodId = _suggestedMethod;
  late Map<String, Object?>? _settles = widget.row.settles;

  /// The user accepted that this repayment differs from what it pays back:
  /// more is kept as an accepted difference, a little less is waived
  /// (migration 024).
  late bool _acceptDifference = widget.row.acceptDifference;
  bool _submitted = false;
  late DateTime _date = widget.row.date;
  late bool _debit = widget.row.isDebit;
  late String _kind = widget.row.kind;
  late String? _categoryId = widget.row.categoryId;
  late String _bankAccountId = widget.row.bankAccountId;
  late String? _time = _hhmm(widget.row.transactionTime);
  late List<String> _tags = List<String>.of(widget.row.tags);

  /// The EMI an expense is a month's payment of (migration 016/020).
  late String? _emiPlanId = widget.row.emiPlanId;

  /// The user's tags, offered as suggestions and reused with their own
  /// spelling.
  List<Tag> _knownTags = const <Tag>[];
  late _Target? _target = _Target.of(widget.row);
  /// "Savings" picked in Record as (money out only): a transfer into one of
  /// the user's savings accounts, or — when it went somewhere not tracked
  /// here — an expense in the Savings category. Either way it is not
  /// spending, and it counts on the Savings screen.
  bool _savings = false;

  /// Making the Savings category, when the user has none yet.
  bool _makingSavingsCategory = false;
  List<String> _debitKinds = const <String>['expense', 'transfer'];
  List<String> _creditKinds = const <String>['income', 'refund', 'transfer'];
  String? _error;

  /// "13:05:00" or "13:05" → "13:05"; anything else → null.
  static String? _hhmm(String? value) {
    final RegExpMatch? match =
        RegExp(r'^(\d{2}):(\d{2})').firstMatch(value?.trim() ?? '');
    return match == null ? null : '${match.group(1)}:${match.group(2)}';
  }

  @override
  void initState() {
    super.initState();
    // A row that already is savings — a transfer into a savings account, or
    // an expense in the Savings category — opens with Savings picked.
    final List<BankAccount> accounts = context.read<StatementImportProvider>().accounts;
    final List<ExpenseCategory> categories = context.read<CategoryProvider>().categories;
    _savings = _debit &&
        ((_kind == 'transfer' &&
                _target?.type == 'account' &&
                accounts.any((BankAccount a) => a.id == _target!.accountId && a.isSavings)) ||
            (_kind == 'expense' &&
                categories.any((ExpenseCategory c) =>
                    c.id == _categoryId && isSavingsCategoryName(c.name))));
    // The valid kinds per direction are the engine's rule, not a copy.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final StatementImportProvider provider =
          context.read<StatementImportProvider>();
      if (SchemaCapabilities.tags) {
        unawaited(provider.knownTags().then((List<Tag> known) {
          if (mounted) setState(() => _knownTags = known);
        }));
      }
      try {
        final List<String> debit = await provider.kindsFor(true);
        final List<String> credit = await provider.kindsFor(false);
        if (!mounted) return;
        setState(() {
          if (debit.isNotEmpty) _debitKinds = debit;
          if (credit.isNotEmpty) _creditKinds = credit;
        });
      } catch (_) {
        // Keep the defaults, which match the engine today.
      }
    });
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _payee.dispose();
    _source.dispose();
    _notes.dispose();
    _tagDraft.dispose();
    _person.dispose();
    super.dispose();
  }

  List<String> get _kinds => _debit ? _debitKinds : _creditKinds;

  /// The statement's own account, shown as the shared fields show where an
  /// expense was paid from — fixed here. A multi-account statement's row
  /// chooses it at the top instead.
  List<Widget> _fixedAccount(List<BankAccount> accounts, ImportRow row, String label) {
    if (row.movable) return const <Widget>[];
    BankAccount? account;
    for (final BankAccount a in accounts) {
      if (a.id == _bankAccountId) account = a;
    }
    if (account == null) return const <Widget>[];
    return <Widget>[
      FieldLabel(label, hint: 'From the statement'),
      Align(
        alignment: Alignment.centerLeft,
        child: AppChoiceChip(
          label: account.displayLabel,
          icon: Icons.account_balance_outlined,
          selected: true,
          onSelected: () {},
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
    ];
  }

  /// Picks the EMI (or, tapped again, none). The statement's amount, date and
  /// account stay; an empty category is filled from the plan (Groceries adds
  /// its tags, as picking it does).
  void _pickEmiPlan(EmiPlan plan) {
    setState(() {
      if (_emiPlanId == plan.id) {
        _emiPlanId = null;
        return;
      }
      _emiPlanId = plan.id;
      if (_categoryId == null && plan.categoryId != null) {
        final List<String>? withAuto = ExpenseFields.tagsAfterCategoryChange(
          categories: context.read<CategoryProvider>().categories,
          tags: _tags,
          fromId: _categoryId,
          toId: plan.categoryId,
          known: _knownTags,
        );
        _categoryId = plan.categoryId;
        if (withAuto != null && _taggable) _tags = withAuto;
      }
      if (_description.text.trim().isEmpty) _description.text = plan.title;
    });
  }

  bool get _taggable =>
      SchemaCapabilities.tags && (_kind == 'expense' || _kind == 'income');

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final StatementImportProvider provider =
        context.watch<StatementImportProvider>();
    final List<ExpenseCategory> categories =
        context.watch<CategoryProvider>().categories;
    final CreditCardProvider cardProvider = context.watch<CreditCardProvider>();
    final List<CreditCard> cards = cardProvider.cards;
    final List<PaymentMethod> methods =
        context.watch<PaymentMethodProvider?>()?.methods ?? const <PaymentMethod>[];
    final List<ClaimSummary> claims = SchemaCapabilities.treatments
        ? context.watch<ReceivableProvider?>()?.claims ?? const <ClaimSummary>[]
        : const <ClaimSummary>[];
    // The row as it is now: a duplicate answered from here changes it while
    // the sheet is open.
    final ImportRow row = provider.rows.firstWhere(
      (ImportRow r) => r.id == widget.row.id,
      orElse: () => widget.row,
    );
    // What must be fixed before the row can be imported: said at the top, and
    // its field marked; fields the database requires say so.
    final ImportIssue? issue = provider.issueOf(row);
    final Set<String> required = ImportRequiredFields.fields.toSet();
    String? hintFor(String field) => issue?.field == field
        ? 'Needed'
        : required.contains(field)
            ? 'Required'
            : 'Optional';
    // A multi-account statement's row can move to another account; any other
    // row stays on the statement's.
    final List<BankAccount> accounts = provider.accounts
        .where((BankAccount a) => a.isActive || a.id == _bankAccountId)
        .toList();

    return AppSheet(
      title: 'Edit transaction',
      subtitle: 'Changes apply to this import only.',
      action: IconButton(
        tooltip: 'Remove from import',
        onPressed: () => Navigator.of(context).pop('removed'),
        icon: const Icon(Icons.delete_outline_rounded),
        color: theme.colorScheme.error,
      ),
      footer: AppButton.submit(label: 'Done', onPressed: _save),
      children: <Widget>[
        if (issue != null) ...<Widget>[
          AppNotice(
            icon: Icons.error_outline_rounded,
            tone: theme.colorScheme.error,
            message: '${issue.reason.replaceAll(RegExp(r'\.$'), '')}.',
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (row.duplicateText != null) ...<Widget>[
          AppNotice(
            icon: Icons.content_copy_rounded,
            tone: ToneColors.warning(context),
            message: row.duplicateText!,
          ),
          if (row.possibleDuplicate) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            _DuplicateAnswer(row: row, provider: provider),
          ],
          const SizedBox(height: AppSpacing.md),
        ],
        if (row.issues.isNotEmpty) ...<Widget>[
          AppNotice(
            icon: Icons.fact_check_outlined,
            tone: ToneColors.warning(context),
            message: '${row.issues.join('. ')}.',
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (row.movable) ...<Widget>[
          FieldLabel(
            _debit ? 'Paid from' : 'Received in',
            isRequired: true,
            hint: _bankAccountId.isEmpty
                ? 'Choose one'
                : (row.accountStatus == 'matched' &&
                        _bankAccountId == row.bankAccountId
                    ? 'Matched'
                    : null),
          ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: accounts
                .map((BankAccount a) => AppChoiceChip(
                      label: a.displayLabel,
                      icon: Icons.account_balance_outlined,
                      selected: a.id == _bankAccountId,
                      onSelected: () => setState(() {
                        _bankAccountId = a.id;
                        // A transfer cannot go to the account it is on.
                        if (_target?.accountId == a.id) _target = null;
                      }),
                    ))
                .toList(),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text('The statement says: ${row.sourceAccount?.isNotEmpty == true ? row.sourceAccount : 'no account'}',
              style: theme.textTheme.labelSmall),
          const SizedBox(height: AppSpacing.lg),
        ],
        const FieldLabel('Direction'),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            segments: const <ButtonSegment<bool>>[
              ButtonSegment<bool>(value: true, label: Text('Money out')),
              ButtonSegment<bool>(value: false, label: Text('Money in')),
            ],
            selected: <bool>{_debit},
            showSelectedIcon: false,
            onSelectionChanged: (Set<bool> v) => setState(() {
              _debit = v.first;
              // Only money out is put into savings.
              if (!_debit) _savings = false;
              if (!_kinds.contains(_kind)) _kind = _debit ? 'expense' : 'income';
              // Only money out can pay a card bill.
              if (!_debit && _target?.type == 'card') _target = null;
            }),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        const FieldLabel('Record as'),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            ..._kinds.map((String k) => AppChoiceChip(
                  label: _kindLabels[k] ?? k,
                  selected: k == _kind && !_savings,
                  onSelected: () => setState(() {
                    _kind = k;
                    _savings = false;
                    _error = null;
                  }),
                )),
            if (_debit)
              AppChoiceChip(
                label: 'Savings',
                icon: Icons.savings_outlined,
                selected: _savings,
                onSelected: () => _pickSavings(provider, accounts, categories),
              ),
          ],
        ),
        // On its own line: beside the label it does not fit a phone's width.
        if (_savings) ...<Widget>[
          const SizedBox(height: AppSpacing.xs),
          Text('Put aside — not spending; shown on the Savings screen',
              style: theme.textTheme.labelSmall),
        ] else if (_kind == 'refund' || _kind == 'transfer') ...<Widget>[
          const SizedBox(height: AppSpacing.xs),
          Text('Balance only — not income or spending',
              style: theme.textTheme.labelSmall),
        ],
        if (_kind == 'reimbursement') ...<Widget>[
          const SizedBox(height: AppSpacing.xs),
          Text('Pays back something you paid for someone — not income',
              style: theme.textTheme.labelSmall),
        ],
        if (_savings) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ..._savingsTarget(theme, provider, accounts),
        ] else if (_kind == 'transfer') ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ..._transferTarget(theme, accounts, cards),
        ],
        if (_kind == 'reimbursement') ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ..._repayment(theme, provider, claims, settings.currency),
        ],
        const SizedBox(height: AppSpacing.lg),
        AmountField(
          controller: _amount,
          symbol: settings.currencySymbol,
          autofocus: false,
          tone: _kind == 'transfer' || _kind == 'reimbursement'
              ? ToneColors.transfer(context)
              : (_debit ? ToneColors.expense(context) : ToneColors.income(context)),
        ),
        if (_kind == 'expense' || _kind == 'income') ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          FieldLabel(_kind == 'expense' ? 'Paid to' : 'Received from',
              hint: hintFor('payee')),
          TextField(
            controller: _payee,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(hintText: 'Payee or payer'),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        FieldLabel('Description', isRequired: true, hint: issue?.field == 'description' ? 'Needed' : null),
        TextField(controller: _description),
        const SizedBox(height: AppSpacing.lg),
        FieldLabel(row.hasTime ? 'Date & time' : 'Date',
            isRequired: true, hint: issue?.field == 'date' ? 'Needed' : null),
        DateField(
          date: _date,
          onChanged: (DateTime value) => setState(() => _date = value),
        ),
        if (row.hasTime) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          SelectField(
            value: _time == null ? null : Formatters.clockTime(_time!),
            placeholder: 'No time on the statement',
            icon: Icons.schedule_rounded,
            onTap: _pickTime,
            trailing: _time == null
                ? null
                : IconButton(
                    tooltip: 'Clear time',
                    icon: const Icon(Icons.close_rounded, size: AppSpacing.iconSm),
                    onPressed: () => setState(() => _time = null),
                  ),
          ),
        ],
        if (_kind == 'expense') ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          // The same fields as Add Expense; the account, amount and date are
          // the statement's, above.
          ExpenseFields(
            categories: categories,
            categoryId: _categoryId,
            categoryHint: issue?.field == 'category' ? 'Needed' : null,
            onCategory: (String? id) => setState(() {
              _categoryId = id;
              if (_savings &&
                  !categories.any((ExpenseCategory c) =>
                      c.id == id && isSavingsCategoryName(c.name))) {
                _savings = false;
              }
            }),
            funding: _fixedAccount(accounts, row, 'Paid from'),
            emiPlans: SchemaCapabilities.emi && !_reimbursable
                ? cardProvider.plansForExpense(keepId: row.emiPlanId)
                : const <EmiPlan>[],
            emiPlanId: _emiPlanId,
            onEmiPicked: _pickEmiPlan,
            emiPendingLeft: cardProvider.pendingLeftFor,
            amount: _amount,
            currency: settings.currency,
            paidFor: <Widget>[
              if (SchemaCapabilities.treatments)
                PaidForField(
                  value: _reimbursable,
                  onChanged: (bool value) => setState(() {
                    _reimbursable = value;
                    _error = null;
                    // A name to start from: the payee the bank printed.
                    if (value && _person.text.trim().isEmpty) _person.text = _payee.text.trim();
                  }),
                  person: _person,
                  people: knownPeople(claims),
                  submitted: _submitted,
                ),
            ],
            isPersonal: SchemaCapabilities.personal ? _isPersonal : null,
            onPersonal: (bool value) => setState(() => _isPersonal = value),
            tags: _taggable ? _tags : null,
            tagDraft: _tagDraft,
            knownTags: _knownTags,
            onTags: (List<String> next) => setState(() => _tags = next),
            notes: row.hasNotes ? _notes : null,
            methods: methods,
            methodId: _paymentMethodId,
            onMethod: (String? id) => setState(() => _paymentMethodId = id),
            methodHint: hintFor('paymentMethod'),
          ),
        ],
        if (_kind == 'income') ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          // The same fields as Add Income.
          IncomeFields(
            source: _source,
            sourceHint: hintFor('source'),
            sourcePlaceholder: 'Salary, Interest…',
            funding: _fixedAccount(accounts, row, 'Received in'),
            isPersonal: SchemaCapabilities.personal ? _isPersonal : null,
            onPersonal: (bool value) => setState(() => _isPersonal = value),
            tags: _taggable ? _tags : null,
            tagDraft: _tagDraft,
            knownTags: _knownTags,
            onTags: (List<String> next) => setState(() => _tags = next),
            notes: row.hasNotes ? _notes : null,
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        _asPrinted(theme, row),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          InlineError(message: _error!),
        ],
      ],
    );
  }

  /// The user's savings accounts this row can be moved into (both legs of a
  /// transfer need migration 003).
  List<BankAccount> _savingsAccounts(List<BankAccount> accounts) => SchemaCapabilities.transfers
      ? accounts
          .where((BankAccount a) => a.isSavings && a.isActive && a.id != _bankAccountId)
          .toList()
      : const <BankAccount>[];

  /// Savings picked: into the one savings account there is (a transfer), a
  /// choice when there are several, or the Savings category when there are
  /// none — made when the user has no Savings category yet.
  Future<void> _pickSavings(
    StatementImportProvider provider,
    List<BankAccount> accounts,
    List<ExpenseCategory> categories,
  ) async {
    final List<BankAccount> savings = _savingsAccounts(accounts);
    setState(() {
      _savings = true;
      _error = null;
      if (savings.isNotEmpty) {
        _kind = 'transfer';
        final bool already = _target?.type == 'account' &&
            savings.any((BankAccount a) => a.id == _target!.accountId);
        if (!already) _target = savings.length == 1 ? _Target.account(savings.first.id) : null;
      } else {
        _kind = 'expense';
      }
    });
    if (_kind == 'expense') await _useSavingsCategory(provider, categories);
  }

  /// Files the row under the Savings category, making it when there is none.
  Future<void> _useSavingsCategory(
    StatementImportProvider provider,
    List<ExpenseCategory> categories,
  ) async {
    for (final ExpenseCategory c in categories) {
      if (isSavingsCategoryName(c.name)) {
        setState(() => _categoryId = c.id);
        return;
      }
    }
    setState(() => _makingSavingsCategory = true);
    ExpenseCategory? made;
    try {
      made = await provider.categoryNamed(savingsCategoryName);
    } catch (_) {
      made = null;
    }
    if (!mounted) return;
    setState(() {
      _makingSavingsCategory = false;
      if (made != null) {
        _categoryId = made.id;
      } else {
        _error = 'The Savings category could not be made. Add it in Categories, then try again.';
      }
    });
  }

  /// Where money put into savings went: one of the user's savings accounts
  /// (a transfer — both balances change), or somewhere not tracked here (an
  /// expense in the Savings category).
  List<Widget> _savingsTarget(
    ThemeData theme,
    StatementImportProvider provider,
    List<BankAccount> accounts,
  ) {
    final List<BankAccount> savings = _savingsAccounts(accounts);
    final List<ExpenseCategory> categories = context.read<CategoryProvider>().categories;
    return <Widget>[
      const FieldLabel('Put into', isRequired: true),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: <Widget>[
          for (final BankAccount a in savings)
            AppChoiceChip(
              label: a.displayLabel,
              icon: Icons.savings_outlined,
              selected: _kind == 'transfer' && _target == _Target.account(a.id),
              onSelected: () => setState(() {
                _kind = 'transfer';
                _target = _Target.account(a.id);
                _error = null;
              }),
            ),
          AppChoiceChip(
            label: savings.isEmpty ? 'Savings category' : 'Savings not tracked here',
            icon: Icons.savings_outlined,
            selected: _kind == 'expense',
            enabled: !_makingSavingsCategory,
            onSelected: () {
              setState(() {
                _kind = 'expense';
                _error = null;
              });
              _useSavingsCategory(provider, categories);
            },
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        _kind == 'transfer'
            ? 'Moved into your savings account: both balances change. Not spending.'
            : 'Recorded in the Savings category: not counted as spending.',
        style: theme.textTheme.labelSmall,
      ),
    ];
  }

  /// Where a transfer went (money out) or came from (money in): another of
  /// the user's accounts, a credit card (its bill), or cash.
  List<Widget> _transferTarget(
    ThemeData theme,
    List<BankAccount> accounts,
    List<CreditCard> cards,
  ) {
    // Both legs of a transfer to an account need migration 003.
    final List<BankAccount> others = SchemaCapabilities.transfers
        ? accounts
            .where((BankAccount a) => a.isActive && a.id != _bankAccountId)
            .toList()
        : const <BankAccount>[];
    final List<CreditCard> payable = _debit && SchemaCapabilities.creditCards
        ? cards.where((CreditCard c) => c.isActive).toList()
        : const <CreditCard>[];
    return <Widget>[
      if (widget.row.cardBill && payable.isNotEmpty && _target?.type != 'card') ...<Widget>[
        AppNotice(
          icon: Icons.credit_card_rounded,
          tone: ToneColors.warning(context),
          message: 'This pays a credit card bill. Choose the card, so its outstanding drops — '
              'a bill payment is never spending.',
        ),
        const SizedBox(height: AppSpacing.sm),
      ],
      FieldLabel(_debit ? 'Transfer to' : 'Transfer from', isRequired: true),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: <Widget>[
          for (final BankAccount a in others)
            AppChoiceChip(
              label: a.displayLabel,
              icon: a.isCash
                  ? Icons.payments_outlined
                  : Icons.account_balance_outlined,
              selected: _target == _Target.account(a.id),
              onSelected: () => setState(() {
                _target = _Target.account(a.id);
                _error = null;
              }),
            ),
          for (final CreditCard c in payable)
            AppChoiceChip(
              label: '${c.cardName} bill',
              icon: Icons.credit_card_rounded,
              selected: _target == _Target.card(c.id),
              onSelected: () => setState(() {
                _target = _Target.card(c.id);
                _error = null;
              }),
            ),
          AppChoiceChip(
            // With a cash balance kept, cash is one of the accounts above.
            label: BankAccount.cashOf(accounts) != null
                ? 'An account not tracked here'
                : 'Cash or other',
            icon: BankAccount.cashOf(accounts) != null
                ? Icons.account_balance_wallet_outlined
                : Icons.payments_outlined,
            selected: _target == const _Target.cash(),
            onSelected: () => setState(() {
              _target = const _Target.cash();
              _error = null;
            }),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        _target?.type == 'account'
            ? 'Both accounts are updated; neither side counts as income or spending.'
            : _target?.type == 'card'
                ? "Recorded as this card's bill payment — never an expense."
                : 'Only this balance changes.',
        style: theme.textTheme.labelSmall,
      ),
    ];
  }

  /// What a repayment can pay back: anything paid for someone still owed,
  /// and rows of this import paid for someone — theirs first. [left] is what
  /// is still owed once the other repayments in this import are counted.
  List<_SettleChoice> _settleChoices(
    StatementImportProvider provider,
    List<ClaimSummary> claims,
    String currency,
  ) {
    final List<ImportRow> rows = provider.rows;
    double taken(String key) => rows
            .where((ImportRow r) =>
                r.id != widget.row.id &&
                r.selected &&
                r.kind == 'reimbursement' &&
                (r.settles?['receivableId'] ?? r.settles?['itemId']) == key)
            .fold<int>(0, (int sum, ImportRow r) => sum + (r.amount * 100).round()) /
        100;
    final List<_SettleChoice> choices = <_SettleChoice>[
      for (final ClaimSummary c in claims)
        if (c.source != null &&
            (c.status.isOpen || _settles?['receivableId'] == c.receivable.id))
          _SettleChoice(
            target: <String, Object?>{
              'type': 'claim',
              'receivableId': c.receivable.id,
              'left': amountLeft(c),
              if (c.allowance > 0) 'allowance': c.allowance,
            },
            person: c.receivable.person,
            left: ((amountLeft(c) * 100).round() - (taken(c.receivable.id) * 100).round()) / 100,
            allowance: c.allowance,
            label: '${c.source!.title} · ${Formatters.dayMonth(c.source!.date)}',
          ),
      for (final ImportRow r in rows)
        if (r.id != widget.row.id &&
            r.selected &&
            r.isDebit &&
            r.kind == 'expense' &&
            r.reimbursable &&
            r.person.trim().isNotEmpty)
          _SettleChoice(
            target: <String, Object?>{'type': 'pending', 'itemId': r.id},
            person: r.person.trim(),
            left: ((r.amount * 100).round() - (taken(r.id) * 100).round()) / 100,
            label: '${r.description} · ${Formatters.dayMonth(r.date)} · in this statement',
          ),
    ];
    final String key = personKey(_person.text);
    return <_SettleChoice>[
      ...choices.where((_SettleChoice c) => key.isNotEmpty && personKey(c.person) == key),
      ...choices.where((_SettleChoice c) => key.isEmpty || personKey(c.person) != key),
    ];
  }

  _SettleChoice? _chosen(List<_SettleChoice> choices) {
    for (final _SettleChoice c in choices) {
      if (c.key == _SettleChoice.keyOf(_settles)) return c;
    }
    return null;
  }

  /// From [person], paying back [what was paid for them].
  List<Widget> _repayment(
    ThemeData theme,
    StatementImportProvider provider,
    List<ClaimSummary> claims,
    String currency,
  ) {
    final List<_SettleChoice> choices = _settleChoices(provider, claims, currency);
    final _SettleChoice? chosen = _chosen(choices);
    final double? value = Validators.parseAmount(_amount.text);
    final double? after = chosen != null && value != null && value > 0
        ? ((chosen.left * 100).round() - (value * 100).round()) / 100
        : null;
    // Past what is left but within an EMI's rounding allowance: it still settles it.
    final bool rounding = after != null &&
        after < 0 &&
        (-after * 100).round() <= ((chosen?.allowance ?? 0) * 100).round();
    String money(double amount) => Formatters.currency(amount, currencyCode: currency);
    // Since 024 a difference from what is owed can be accepted, on the user's say.
    final bool canAccept = SchemaCapabilities.repaymentDifferences &&
        chosen != null &&
        chosen.target['type'] == 'claim' &&
        value != null &&
        value > 0;
    final RepaymentDifference? difference = canAccept
        ? repaymentDifference(value, chosen.left < 0 ? 0 : chosen.left, chosen.allowance)
        : null;
    final bool over = difference?.kind == RepaymentDifferenceKind.over;
    final bool shortClose = canAccept && waivableShortfall(value, chosen.left) != null;
    return <Widget>[
      const FieldLabel('From', isRequired: true),
      TextField(
        controller: _person,
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          hintText: 'Name',
          prefixIcon: Icon(Icons.person_outline_rounded, size: AppSpacing.iconMd),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      FieldLabel('Pays back',
          isRequired: true, hint: _submitted && _settles == null ? 'Choose one' : null),
      if (choices.isEmpty)
        Text(
          'Nothing paid for anyone is still owed. Mark the expense as paid for '
          'someone first — on its own row here, or in Expenses.',
          style: theme.textTheme.bodySmall,
        )
      else
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: choices
              .map((_SettleChoice c) => AppChoiceChip(
                    label: '${c.person} · ${money(c.left < 0 ? 0 : c.left)} left · ${c.label}',
                    icon: Icons.handshake_outlined,
                    selected: c.key == _SettleChoice.keyOf(_settles),
                    onSelected: () => setState(() {
                      _settles = c.target;
                      if (_person.text.trim().isEmpty) _person.text = c.person;
                      _error = null;
                    }),
                  ))
              .toList(),
        ),
      if (after != null) ...<Widget>[
        const SizedBox(height: AppSpacing.xs),
        Text(
          after == 0
              ? 'This settles it.'
              : rounding
                  ? 'This settles it — ${money(-after)} over, within the rounding allowed on an EMI.'
                  : after > 0
                  ? '${money(after)} still owed after this.'
                  : over
                      ? 'Repays ${money(difference!.difference)} more than ${chosen!.person} owes '
                          '(${money(chosen.left < 0 ? 0 : chosen.left)}). Accept the difference?'
                      : '${money(-after)} more than is still owed. It may already be recorded — '
                          'choose something else, or record it as a refund.',
          style: theme.textTheme.labelSmall?.copyWith(
            color: after < 0 && !rounding ? ToneColors.warning(context) : null,
          ),
        ),
      ],
      if (over || shortClose) ...<Widget>[
        const SizedBox(height: AppSpacing.xs),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _acceptDifference,
          onChanged: (bool v) => setState(() {
            _acceptDifference = v;
            _error = null;
          }),
          title: Text(
            over ? 'Accept difference' : 'Settle it — waive ${money(difference!.difference)}',
            style: theme.textTheme.bodySmall,
          ),
          subtitle: over
              ? Text('The full amount is the repayment; the extra is not income.',
                  style: theme.textTheme.labelSmall)
              : null,
        ),
      ],
    ];
  }

  /// What the statement printed, unchanged, to check the row against.
  Widget _asPrinted(ThemeData theme, ImportRow row) {
    final List<String> lines = <String>[
      row.rawDescription.isNotEmpty ? row.rawDescription : '—',
      if (row.upiId != null) 'UPI ID: ${row.upiId}',
      if (row.upiId != null && row.reference != null)
        'UPI Ref No: ${row.reference}',
    ];
    return SurfaceCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('As printed on the statement', style: theme.textTheme.labelSmall),
          const SizedBox(height: AppSpacing.xs),
          for (final String line in lines)
            Text(line, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  Future<void> _pickTime() async {
    final List<String> parts = (_time ?? '12:00').split(':');
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(parts.first) ?? 12,
        minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _time =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
  }

  Future<void> _save() async {
    final ImportRow row = widget.row;
    setState(() => _submitted = true);
    final double? value = Validators.parseAmount(_amount.text);
    if (value == null || value <= 0 || value > 999999999) {
      setState(() => _error = 'Enter the amount shown on the statement.');
      return;
    }
    if (_description.text.trim().isEmpty) {
      setState(() => _error = 'Add a description.');
      return;
    }
    if (row.movable && _bankAccountId.isEmpty) {
      setState(() => _error = _debit
          ? 'Choose the account it was paid from.'
          : 'Choose the account it was received in.');
      return;
    }
    if (_kind == 'expense' && _categoryId == null) {
      setState(() => _error = 'Choose a category for this expense.');
      return;
    }
    if (_kind == 'transfer' && _target == null) {
      setState(() => _error = _debit
          ? 'Choose where the money went.'
          : 'Choose where the money came from.');
      return;
    }
    final bool paidFor = _kind == 'expense' && _reimbursable;
    if (paidFor && _person.text.trim().isEmpty) {
      setState(() => _error = 'Add who you paid for.');
      return;
    }
    if (_kind == 'reimbursement') {
      if (_settles == null) {
        setState(() => _error = 'Choose what this pays back.');
        return;
      }
      final List<ClaimSummary> claims =
          context.read<ReceivableProvider?>()?.claims ?? const <ClaimSummary>[];
      final _SettleChoice? chosen = _chosen(_settleChoices(
          context.read<StatementImportProvider>(), claims, context.read<SettingsProvider>().currency));
      if (chosen != null &&
          repaymentDifference(value, chosen.left < 0 ? 0 : chosen.left, chosen.allowance).kind ==
              RepaymentDifferenceKind.over &&
          !(_acceptDifference &&
              SchemaCapabilities.repaymentDifferences &&
              chosen.target['type'] == 'claim')) {
        setState(() => _error = SchemaCapabilities.repaymentDifferences && chosen.target['type'] == 'claim'
            ? 'This is more than is still owed on what it pays back. Accept the difference to '
                'record it, or choose something else.'
            : 'This is more than is still owed on what it pays back. '
                'It may already be recorded — choose something else, or record it as a refund.');
        return;
      }
    }
    final String person = _person.text.trim();
    final String description = _description.text.trim();
    final String payee = _payee.text.trim();
    final String source = _source.text.trim();
    final String notes = _notes.text.trim();
    // A tag typed but not confirmed counts too, cleaned as the database
    // cleans it.
    final List<String> tags =
        TagField.withDraft(_tags, _tagDraft.text, _knownTags);
    final _Target? before = _Target.of(row);
    // Only an expense or income can be someone else's money; any other kind
    // is the user's again.
    final bool personal =
        (_kind == 'expense' || _kind == 'income') ? _isPersonal : true;
    final Map<String, Object?> patch = <String, Object?>{
      if (description != row.description) 'description': description,
      if ((value * 100).round() != (row.amount * 100).round()) 'amount': value,
      if (!AppDateUtils.toDateString(_date).startsWith(row.isoDate))
        'transactionDate': AppDateUtils.toDateString(_date),
      if (_debit != row.isDebit) 'transactionType': _debit ? 'debit' : 'credit',
      if (_kind != row.kind) 'kind': _kind,
      if (_kind == 'expense' && _categoryId != row.categoryId)
        'categoryId': _categoryId,
      if (_kind == 'income' && source != (row.category ?? ''))
        'category': source.isEmpty ? null : source,
      if (payee != (row.counterparty ?? ''))
        'counterparty': payee.isEmpty ? null : payee,
      if (row.movable && _bankAccountId != row.bankAccountId)
        'bankAccountId': _bankAccountId,
      if (_kind == 'transfer' && _target != before)
        'transferTarget': _target?.toJson(),
      if (row.hasTime && _time != _hhmm(row.transactionTime))
        'transactionTime': _time,
      if (row.hasNotes &&
          (_kind == 'expense' || _kind == 'income') &&
          (notes.isEmpty ? null : notes) != row.notes)
        'notes': notes.isEmpty ? null : notes,
      if (_taggable && tags.join('\n') != row.tags.join('\n')) 'tags': tags,
      if (_kind == 'expense' && paidFor != row.reimbursable) 'reimbursable': paidFor,
      if ((paidFor || _kind == 'reimbursement') && person != row.person) 'person': person,
      // An accepted difference (024) rides on what the row pays back, as the
      // engine expects: a new amount then asks again.
      if (_kind == 'reimbursement' &&
          (_SettleChoice.keyOf(_settles) != _SettleChoice.keyOf(row.settles) ||
              _acceptDifference != row.acceptDifference))
        'settles': _withAcceptDifference(_settles, _acceptDifference),
      if (personal != row.isPersonal) 'isPersonal': personal,
      if (_kind == 'expense' && (paidFor ? null : _emiPlanId) != row.emiPlanId)
        'emiPlanId': paidFor ? null : _emiPlanId,
      if (_kind == 'expense' && _paymentMethodId != _suggestedMethod)
        'paymentMethodId': _paymentMethodId,
    };
    if (patch.isNotEmpty) {
      await context.read<StatementImportProvider>().edit(row.id, patch);
    }
    if (mounted) Navigator.of(context).pop('saved');
  }
}

/// [settles] with the accepted-difference flag set or cleared (024).
Map<String, Object?>? _withAcceptDifference(Map<String, Object?>? settles, bool accept) {
  if (settles == null) return null;
  final Map<String, Object?> next = Map<String, Object?>.of(settles);
  if (accept) {
    next['acceptDifference'] = true;
  } else {
    next.remove('acceptDifference');
  }
  return next;
}

/// One thing a repayment in the review can pay back: something paid for
/// someone already recorded, or a row of this import paid for someone.
class _SettleChoice {
  const _SettleChoice({
    required this.target,
    required this.person,
    required this.left,
    required this.label,
    this.allowance = 0,
  });

  /// The engine's settlement target, sent back unchanged.
  final Map<String, Object?> target;
  final String person;

  /// Still owed once the other repayments in this import are counted.
  final double left;
  final String label;

  /// How far past [left] a repayment may go: an EMI's rounding allowance.
  final double allowance;

  String get key => keyOf(target);

  static String keyOf(Map<String, Object?>? target) =>
      target == null ? '' : '${target['type']}:${target['receivableId'] ?? target['itemId'] ?? target['expenseId']}';
}
