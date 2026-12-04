import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/date_utils.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/validators.dart';
import '../../models/bank_account.dart';
import '../../models/emi_plan.dart';
import '../../models/expense.dart';
import '../../models/expense_group.dart';
import '../../models/expense_prefill.dart';
import '../../models/payment_method.dart';
import '../../models/receivable.dart';
import '../../models/tag.dart';
import '../../providers/auth_provider.dart';
import '../../providers/bank_account_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/credit_card_provider.dart';
import '../../providers/expense_group_provider.dart';
import '../../providers/expense_provider.dart';
import '../../providers/payment_method_provider.dart';
import '../../providers/receivable_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/schema_capabilities.dart';
import '../../widgets/card_widgets.dart';
import '../../widgets/account_choice_chips.dart';
import '../../widgets/common/app_feedback.dart';
import '../../widgets/common/app_fields.dart';
import '../../widgets/common/app_buttons.dart';
import '../../widgets/common/collapsible_section.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/state_views.dart';
import '../../widgets/common/surface_card.dart';
import '../../widgets/expense_fields.dart';
import '../../widgets/group_field.dart';
import '../../widgets/paid_for_field.dart';
import '../../widgets/tag_field.dart';
import '../cards/card_payment_sheet.dart';
import 'paid_for_view.dart';
import 'paste_sms_screen.dart';
import 'receipt_scan_flow.dart';
import 'repayment_sheet.dart';
import '../../models/expense_category.dart';
import '../../core/config/env_config.dart';
import '../../models/rent.dart';
import '../../models/savings.dart';

/// Create or edit an expense.
///
/// Optimised for speed of entry. The amount is autofocused and display-sized;
/// category, date and payment source are all one tap from chips rather than
/// dropdowns; and the save button is pinned to the bottom so it never has to
/// be scrolled to. Everything optional sits below, in one group, out of the
/// way of the three fields that matter.
///
/// Pops `true` when something was written, so the caller knows to invalidate
/// its cached aggregates.
class ExpenseFormScreen extends StatefulWidget {
  const ExpenseFormScreen({
    super.key,
    this.expense,
    this.prefill,
    this.initialCardId,
    this.initialPaidFor = false,
    this.initialGroupId,
  });

  final Expense? expense;

  /// Opens a new expense already in this expense group ("Add expense" on a
  /// group's screen; migration 026).
  final String? initialGroupId;

  /// Opens a new expense with "Paid for someone" already on — Add from the
  /// paid-for view, as on the web.
  final bool initialPaidFor;

  /// Opens a new expense already paid with this card ("Add purchase" on a
  /// card's statement).
  final String? initialCardId;

  /// Values to open with, from a receipt scan. Applied only when creating —
  /// an edit always starts from the stored expense.
  final ExpensePrefill? prefill;

  bool get isEditing => expense != null;

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _amount;
  late final TextEditingController _merchant;
  late final TextEditingController _description;
  late final TextEditingController _notes;

  String? _categoryId;
  String? _paymentMethodId;

  /// The user has picked a payment method (or none), or the expense comes
  /// with one. Until then a new expense opened on a card, and still paid by
  /// card, is on the Credit Card method — read from the methods as they are
  /// now, so it also applies when they load after the form opens.
  late bool _methodChosen;

  String? _methodId(List<PaymentMethod> methods) => _methodChosen
      ? _paymentMethodId
      : (_byCard && widget.initialCardId != null
          ? creditCardMethod(methods)?.id
          : null);

  /// Null means Cash. Any other value is a bank account id, and saving will
  /// record a debit against it.
  String? _bankAccountId;

  /// The user has picked where it was paid from, or is editing a saved
  /// expense. Until then a new expense comes out of the cash balance when the
  /// user keeps one — and the accounts may load after the form opens, so the
  /// default follows them rather than being fixed once.
  late bool _accountChosen;

  String? _sourceAccountId(List<BankAccount> accounts) =>
      _accountChosen ? _bankAccountId : BankAccount.cashOf(accounts)?.id;

  /// Paid with a credit card instead of cash or an account. A card purchase
  /// raises the card's outstanding and never touches a bank balance.
  late bool _byCard;
  String? _creditCardId;

  /// The EMI this is a month's payment of (migration 016/020). Written with
  /// the expense; the plan's pending balance follows from it.
  String? _emiPlanId;

  late DateTime _date;
  bool _saving = false;
  String? _error;

  /// Set once the user has tried to save, so the category requirement is
  /// shown then rather than scolding them before they have filled anything in.
  bool _submitted = false;

  /// Set once a scan has filled the form, so the screen can say where the
  /// values came from instead of the user wondering why fields are populated.
  bool _fromScan = false;

  /// Paid on someone else's behalf (migration 005): owed back, so not the
  /// user's own spending.
  late bool _paidFor = widget.expense == null && widget.initialPaidFor;
  final TextEditingController _paidForPerson = TextEditingController();

  /// Bought with the user's own money, or someone else's (migration 019):
  /// mine by default, an edit's own value otherwise.
  late bool _isPersonal = widget.expense?.isPersonal ?? true;

  /// The expense group (migration 026): an edit starts on its own group, a
  /// new expense on the group it was opened from. Null: none.
  late String? _groupId = widget.expense != null
      ? widget.expense!.expenseGroupId
      : widget.initialGroupId;

  /// The purchase's claim when it is already marked, for its progress.
  ClaimSummary? _claim;

  /// Whether the toggle shows the truth: always for a new expense; for an
  /// edit once its claim has been read. Until then — or if the read fails —
  /// the toggle is not offered and saving leaves the claim as it is.
  late _ClaimRead _claimRead;

  /// Everyone the user already has a claim with, offered as names.
  List<String> _people = const <String>[];

  /// The expense's tags (migration 006) and the one still being typed.
  List<String> _tags = <String>[];
  final TextEditingController _tagDraft = TextEditingController();

  /// The user's tags, offered as suggestions.
  List<Tag> _knownTags = const <Tag>[];

  /// An edit's tags have been read. Until then they are neither shown nor
  /// changed, so a failed read can never clear them.
  bool _tagsRead = false;

  @override
  void initState() {
    super.initState();
    final Expense? existing = widget.expense;
    // An edit is always seeded from the stored row; a prefill only ever
    // applies to a new entry.
    final ExpensePrefill? prefill =
        existing == null ? widget.prefill : null;

    _amount = TextEditingController(
      text: existing != null
          ? Formatters.amountInput(existing.amount)
          : (prefill?.amount == null
              ? ''
              : Formatters.amountInput(prefill!.amount!)),
    );
    _merchant = TextEditingController(
      text: existing?.merchant ?? prefill?.merchant ?? '',
    );
    _description = TextEditingController(
      text: existing?.description ?? prefill?.description ?? '',
    );
    _notes = TextEditingController(text: existing?.notes ?? prefill?.notes ?? '');
    _categoryId = existing?.categoryId ?? prefill?.categoryId;
    // An edit keeps the method it was saved with; a new expense opened on a
    // card (its "Add purchase") is on the Credit Card method until one is
    // picked (see [_methodId]).
    _paymentMethodId = existing?.paymentMethodId ?? prefill?.paymentMethodId;
    _methodChosen = existing != null || _paymentMethodId != null;
    _bankAccountId = existing?.bankAccountId;
    _accountChosen = existing != null;
    _creditCardId =
        existing != null ? existing.creditCardId : widget.initialCardId;
    _byCard = _creditCardId != null;
    _emiPlanId = existing?.emiPlanId;
    _date = existing?.expenseDate ?? prefill?.date ?? AppDateUtils.today();
    _fromScan = prefill?.source == ExpensePrefillSource.receiptScan;
    final ExpenseProvider expenses = context.read<ExpenseProvider>();
    _paidForOffered = expenses.paidForAvailable;
    _tagsOffered = expenses.tagsAvailable;
    _claimRead = existing == null ? _ClaimRead.known : _ClaimRead.reading;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCards());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadClaim());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTags());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadGroups());
    // A new expense opened as Groceries (a scan, an SMS) starts with its tags.
    if (existing == null && _categoryId != null) {
      final String? initial = _categoryId;
      _categoryId = null;
      _setCategory(initial);
    }
    // Rent to one of the rent payees: filed under Rent and tagged, once.
    if (existing == null) {
      _description.addListener(_maybeRent);
      _merchant.addListener(_maybeRent);
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeRent());
    }
  }

  /// Set once a rent payee was recognised, so the user's own changes stick.
  bool _rentApplied = false;

  /// A new expense paid to one of the rent payees: filed under Rent (made
  /// when the user has none) and tagged famspendings — only while no other
  /// category is picked, and only once. Both can still be changed.
  Future<void> _maybeRent() async {
    if (_rentApplied || widget.isEditing || !mounted) return;
    if (!isRentPayee(EnvConfig.rentPayees, <String?>[_description.text, _merchant.text])) return;
    final CategoryProvider categories = context.read<CategoryProvider>();
    final String? picked = categories.byId(_categoryId)?.name;
    if (_categoryId != null &&
        picked?.trim().toLowerCase() != rentCategoryName.toLowerCase()) {
      return;
    }
    _rentApplied = true;
    final ExpenseCategory? rent = await categories.ensureNamed(
      name: rentCategoryName,
      icon: rentCategoryIcon,
      color: rentCategoryColor,
    );
    if (!mounted) return;
    setState(() {
      if (rent != null && _categoryId == null) _setCategory(rent.id);
      if (_tagsOffered) _tags = withRentTags(_tags, _knownTags);
    });
  }

  /// Files the expense under Savings, making the category when there is none.
  Future<void> _pickSavingsCategory() async {
    final ExpenseCategory? savings = await context.read<CategoryProvider>().ensureNamed(
          name: savingsCategoryName,
          icon: savingsCategoryIcon,
          color: savingsCategoryColor,
          matches: isSavingsCategoryName,
        );
    if (!mounted) return;
    if (savings == null) {
      setState(() => _error = 'The Savings category could not be made. Add it in Categories.');
      return;
    }
    setState(() {
      _setCategory(savings.id);
      _submitted = false;
    });
  }

  /// "Paid for someone else" can be saved (migration 005).
  late final bool _paidForOffered;

  /// The user's expense groups, for the picker (migration 026).
  Future<void> _loadGroups() async {
    if (!mounted || !SchemaCapabilities.expenseGroups) return;
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    await context.read<ExpenseGroupProvider>().load(userId: userId);
  }

  /// The groups to offer; read only once migration 026 is there.
  List<ExpenseGroup> _watchGroups() => SchemaCapabilities.expenseGroups
      ? context.watch<ExpenseGroupProvider>().groups
      : const <ExpenseGroup>[];

  /// Makes a group right from the form ("Ooty Trip").
  Future<({ExpenseGroup? group, String? error})> _createGroup(String name) async {
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return (group: null, error: 'You are signed out.');
    final ExpenseGroupProvider groups = context.read<ExpenseGroupProvider>();
    final ExpenseGroup? group = await groups.save(userId: userId, name: name);
    return (group: group, error: groups.errorMessage);
  }

  /// Tags can be read and saved (migration 006).
  late final bool _tagsOffered;

  /// Picks the EMI (or, tapped again, none). On a new expense it fills only
  /// what is still empty: the monthly amount, the plan's category and
  /// account, and its name as the description.
  void _pickEmiPlan(EmiPlan plan) {
    if (_emiPlanId == plan.id) {
      setState(() => _emiPlanId = null);
      return;
    }
    setState(() {
      _emiPlanId = plan.id;
      if (widget.isEditing) return;
      final double? monthly = plan.monthlyAmount;
      if (_amount.text.trim().isEmpty && monthly != null) {
        _amount.text = Formatters.amountInput(monthly);
      }
      if (_categoryId == null) _setCategory(plan.categoryId);
      final String? account = plan.bankAccountId;
      if (!_accountChosen && !_byCard && account != null) {
        _bankAccountId = account;
        _accountChosen = true;
      }
      if (_description.text.trim().isEmpty) _description.text = plan.title;
    });
  }

  /// For an edit already deducted from the chosen plan's pending amount
  /// (recorded after it was set): its own amount, so the "Pending after
  /// this" line does not deduct it twice.
  double _emiAlreadyCounted(List<EmiPlan> plans) {
    final Expense? existing = widget.expense;
    EmiPlan? plan;
    for (final EmiPlan p in plans) {
      if (p.id == _emiPlanId) plan = p;
    }
    final DateTime? since = plan?.pendingSetAt;
    final bool counted = existing != null &&
        plan != null &&
        existing.emiPlanId == plan.id &&
        (existing.emiComponent == null || existing.emiComponent == 'principal') &&
        since != null &&
        existing.createdAt != null &&
        !existing.createdAt!.isBefore(since);
    return counted ? existing.amount : 0;
  }

  /// Sets the category from anywhere but the chips (an EMI, Quick add, a
  /// scan); moving into Groceries adds its tags, as picking it does. Call
  /// inside setState.
  void _setCategory(String? id) {
    final List<String>? withAuto = ExpenseFields.tagsAfterCategoryChange(
      categories: context.read<CategoryProvider>().categories,
      tags: _tags,
      fromId: _categoryId,
      toId: id,
      known: _knownTags,
    );
    _categoryId = id;
    if (withAuto != null) _tags = withAuto;
  }

  /// Money put aside rather than spent: a quick way to the Savings category
  /// while the user has none, and — once it is picked — what it means.
  List<Widget> _savingsChoice(
    ThemeData theme,
    CategoryProvider categories,
    BankAccountProvider accounts,
  ) {
    final bool exists = categories.categories
        .any((ExpenseCategory c) => isSavingsCategoryName(c.name));
    final bool picked = isSavingsCategoryName(categories.byId(_categoryId)?.name);
    final bool hasSavingsAccounts =
        accounts.accounts.any((BankAccount a) => a.isSavings && a.isActive);
    if (exists && !picked) return const <Widget>[];
    return <Widget>[
      if (!exists)
        Align(
          alignment: Alignment.centerLeft,
          child: AppChoiceChip(
            label: 'Put into savings',
            icon: Icons.savings_outlined,
            selected: false,
            enabled: !_saving,
            onSelected: _pickSavingsCategory,
          ),
        ),
      if (picked)
        Text(
          hasSavingsAccounts
              ? 'Savings: not counted as spending; shown on the Savings screen. '
                  'Moving money into your savings account? Use Transfer on Accounts, '
                  'so both balances change.'
              : 'Savings: not counted as spending; shown on the Savings screen.',
          style: theme.textTheme.labelSmall,
        ),
      const SizedBox(height: AppSpacing.lg),
    ];
  }

  /// Records money paid back for [claim], then shows the claim as it is now.
  Future<void> _repay(ClaimSummary claim) async {
    final bool saved = await recordRepayment(context, claim);
    final Expense? existing = widget.expense;
    if (!saved || !mounted || existing == null) return;
    setState(() => _claim = context.read<ReceivableProvider>().claimForExpense(existing.id) ?? _claim);
  }

  /// Who this expense was paid for, and the people already used. An edit
  /// always reads afresh: saving decides from it whether to unmark.
  Future<void> _loadClaim() async {
    if (!mounted) return;
    final String? userId = context.read<AuthProvider>().userId;
    final ReceivableProvider? receivables =
        context.read<ReceivableProvider?>();
    if (!_paidForOffered || userId == null || receivables == null) {
      if (_claimRead == _ClaimRead.reading) {
        setState(() => _claimRead = _ClaimRead.failed);
      }
      return;
    }
    final Expense? existing = widget.expense;
    await receivables.load(userId: userId, force: existing != null);
    if (!mounted) return;
    final bool failed = receivables.hasError;
    setState(() {
      _people = receivables.people;
      if (existing == null) return;
      if (failed) {
        _claimRead = _ClaimRead.failed;
        return;
      }
      final ClaimSummary? claim = receivables.claimForExpense(existing.id);
      _claim = claim;
      _paidFor = claim != null;
      _paidForPerson.text = claim?.receivable.person ?? '';
      _claimRead = _ClaimRead.known;
    });
  }

  /// A new expense shows tags at once (the suggestions follow); an edit once
  /// its own tags are known.
  bool get _showTags => _tagsOffered && (!widget.isEditing || _tagsRead);

  /// The user's tags and, for an edit, the expense's own.
  Future<void> _loadTags() async {
    if (!mounted || !_tagsOffered) return;
    final ExpenseProvider provider = context.read<ExpenseProvider>();
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    final ({List<Tag> known, List<String> names})? read =
        await provider.tagsFor(userId: userId, expenseId: widget.expense?.id);
    if (!mounted || read == null) return;
    setState(() {
      _knownTags = read.known;
      // A new expense keeps whatever was added while the list loaded.
      if (widget.isEditing) _tags = List<String>.of(read.names);
      _tagsRead = true;
    });
  }

  /// The card choices, with their headroom. Cheap when already loaded.
  Future<void> _loadCards() async {
    if (!mounted || !SchemaCapabilities.creditCards) return;
    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    await context.read<CreditCardProvider>().load(userId: userId);
  }

  /// Runs the scan flow and folds the result into the form.
  ///
  /// The values land in the live controllers rather than rebuilding the
  /// screen, so anything the user had already typed and the scan did not read
  /// — the payment source, for instance — survives.
  Future<void> _scanReceipt() async {
    final ExpensePrefill? scanned = await startReceiptScan(context);
    if (scanned == null || !mounted) return;

    setState(() {
      if (scanned.amount != null) {
        _amount.text = Formatters.amountInput(scanned.amount!);
      }
      if (scanned.merchant != null) _merchant.text = scanned.merchant!;
      if (scanned.description != null) {
        _description.text = scanned.description!;
      }
      if (scanned.date != null) _date = scanned.date!;
      if (scanned.categoryId != null) _setCategory(scanned.categoryId);
      if (scanned.paymentMethodId != null) {
        _paymentMethodId = scanned.paymentMethodId;
        _methodChosen = true;
      }
      _fromScan = true;
      _submitted = false;
      _error = null;
    });
  }

  /// Runs the bank-SMS flow, which reviews and saves on its own.
  ///
  /// Unlike a receipt scan, this does not fold values back into the form: the
  /// SMS flow has its own review step and creates the expense there, so by
  /// the time it returns true the work this form was opened to do is done.
  /// Closing is what the user expects after seeing "Expense added".
  Future<void> _importSms() async {
    final bool saved = await startSmsImport(context);
    if (saved && mounted) Navigator.of(context).pop(true);
  }

  @override
  void dispose() {
    _amount.dispose();
    _merchant.dispose();
    _description.removeListener(_maybeRent);
    _merchant.removeListener(_maybeRent);
    _description.dispose();
    _notes.dispose();
    _paidForPerson.dispose();
    _tagDraft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final CategoryProvider categories = context.watch<CategoryProvider>();
    final PaymentMethodProvider payments =
        context.watch<PaymentMethodProvider>();
    final BankAccountProvider accounts = context.watch<BankAccountProvider>();
    final CreditCardProvider cards = context.watch<CreditCardProvider>();

    final bool categoryMissing = _submitted && _categoryId == null;
    // Inactive cards are offered only to the purchase already on them.
    final List<CardOverview> cardOptions = SchemaCapabilities.creditCards
        ? cards.selectable(keepId: widget.expense?.creditCardId)
        : const <CardOverview>[];
    final bool payByCard = SchemaCapabilities.creditCards && _byCard;
    final List<EmiPlan> emiPlans = SchemaCapabilities.emi
        ? cards.plansForExpense(keepId: widget.expense?.emiPlanId)
        : const <EmiPlan>[];
    CardOverview? selectedCard;
    for (final CardOverview o in cardOptions) {
      if (o.card.id == _creditCardId) selectedCard = o;
    }
    final bool cardMissing = _submitted && payByCard && selectedCard == null;
    final ClaimSummary? claim = _claim;
    final bool showTags = _showTags;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'Edit expense' : 'Add expense'),
        actions: <Widget>[
          if (widget.isEditing)
            IconButton(
              tooltip: 'Delete',
              onPressed: _saving ? null : _confirmDelete,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      // Pinned so the primary action is always visible and thumb-reachable,
      // however long the form gets.
      bottomNavigationBar: _SaveBar(
        label: widget.isEditing ? 'Save changes' : 'Add expense',
        busy: _saving,
        onPressed: _save,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.md,
            AppSpacing.page,
            AppSpacing.xl,
          ),
          children: <Widget>[
            // ---------------------------------------------------------
            // Scan a receipt — above the amount, because it fills it in
            // ---------------------------------------------------------
            // Folded by default: most expenses are typed in.
            if (!widget.isEditing) ...<Widget>[
              CollapsibleSection(
                label: 'Scan receipt or paste bank SMS',
                icon: Icons.document_scanner_outlined,
                summary: 'Optional',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    ScanReceiptCard(onTap: _scanReceipt, busy: _saving),
                    const SizedBox(height: AppSpacing.sm),
                    PasteSmsCard(onTap: _importSms, busy: _saving),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],

            if (_fromScan) ...<Widget>[
              AppNotice(
                icon: Icons.auto_awesome_outlined,
                tone: theme.colorScheme.primary,
                message: 'Filled in from your receipt. Change anything that '
                    'is not right before saving.',
              ),
              const SizedBox(height: AppSpacing.lg),
            ],

            // ---------------------------------------------------------
            // Amount — the reason the screen exists
            // ---------------------------------------------------------
            AmountField(
              controller: _amount,
              symbol: settings.currencySymbol,
              enabled: !_saving,
              autofocus: !widget.isEditing,
              tone: ToneColors.expense(context),
            ),
            const SizedBox(height: AppSpacing.xl),

            // ---------------------------------------------------------
            // The expense's fields — shared with the statement imports
            // ---------------------------------------------------------
            ExpenseFields(
              compact: true,
              categories: categories.categories,
              categoryId: _categoryId,
              categoryHint: categoryMissing ? 'Pick one' : null,
              categoryError: categoryMissing,
              enabled: !_saving,
              onCategory: (String? id) => setState(() {
                _categoryId = id;
                _submitted = false;
              }),
              afterCategory: <Widget>[
                ..._savingsChoice(theme, categories, accounts),
                const FieldLabel('Date', isRequired: true),
                DateField(
                  date: _date,
                  enabled: !_saving,
                  onChanged: (DateTime value) => setState(() => _date = value),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              funding: <Widget>[
                if (SchemaCapabilities.phase2Ready ||
                    cardOptions.isNotEmpty ||
                    payByCard) ...<Widget>[
                  FieldLabel(
                    'Paid from',
                    isRequired: true,
                    hint: payByCard
                        ? (cardMissing ? 'Pick a card' : null)
                        : (_sourceAccountId(accounts.accounts) == null
                            ? 'No balance affected'
                            : null),
                  ),
                  if (cardOptions.isNotEmpty || payByCard) ...<Widget>[
                    FundingToggle(
                      byCard: payByCard,
                      enabled: !_saving,
                      onChanged: (bool value) => _setFunding(value, payments.methods),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  if (payByCard && cardOptions.isEmpty)
                    cards.isLoading || cards.isIdle
                        ? const Skeleton(height: 40, radius: AppSpacing.radiusMd)
                        : cards.hasError
                            ? AppNotice(
                                icon: Icons.error_outline_rounded,
                                tone: theme.colorScheme.error,
                                message: 'Could not load your cards. '
                                    '${cards.errorMessage ?? ''}',
                              )
                            : const AppNotice(
                                message: 'No active credit cards. Add one from '
                                    'Credit cards, or switch to cash or account.',
                              )
                  else if (payByCard) ...<Widget>[
                    CardChoiceChips(
                      cards: cardOptions.map((CardOverview o) => o.card).toList(),
                      selectedId: _creditCardId,
                      enabled: !_saving,
                      onSelected: (String id) => setState(() {
                        _creditCardId = id;
                        _error = null;
                      }),
                    ),
                    if (selectedCard != null) ...<Widget>[
                      const SizedBox(height: AppSpacing.sm),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _amount,
                        builder: (BuildContext context, TextEditingValue value, _) =>
                            AvailableCreditLine(
                          card: selectedCard!.card,
                          summary: selectedCard.summary,
                          amount: Validators.parseAmount(value.text),
                          currency: settings.currency,
                          alreadyCounted:
                              widget.expense?.creditCardId == selectedCard.card.id
                                  ? widget.expense!.amount
                                  : 0,
                        ),
                      ),
                    ],
                  ] else if (SchemaCapabilities.phase2Ready)
                    _SourcePicker(
                      accounts: accounts.accounts,
                      selectedAccountId: _sourceAccountId(accounts.accounts),
                      enabled: !_saving,
                      onSelected: (String? id) => setState(() {
                        _bankAccountId = id;
                        _accountChosen = true;
                      }),
                    )
                  else
                    const AppNotice(message: 'Recorded as cash: no balance changes.'),
                  const SizedBox(height: AppSpacing.lg),
                ],
              ],
              emiPlans: emiPlans,
              emiPlanId: _emiPlanId,
              onEmiPicked: _pickEmiPlan,
              emiPendingLeft: cards.pendingLeftFor,
              amount: _amount,
              emiAlreadyCounted: _emiAlreadyCounted(emiPlans),
              currency: settings.currency,
              paidFor: <Widget>[
                if (_paidForOffered && _claimRead != _ClaimRead.failed) ...<Widget>[
                  if (_claimRead == _ClaimRead.reading)
                    // Chip-shaped: a list skeleton cannot sit inside this list.
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Skeleton(
                        height: 34,
                        width: 190,
                        radius: AppSpacing.radiusPill,
                      ),
                    )
                  else
                    PaidForField(
                      value: _paidFor,
                      onChanged: (bool value) => setState(() {
                        _paidFor = value;
                        _error = null;
                      }),
                      person: _paidForPerson,
                      people: _people,
                      submitted: _submitted,
                      enabled: !_saving,
                      progress: claim == null
                          ? null
                          : '${Formatters.currency(claim.received, currencyCode: settings.currency)} '
                              'of ${Formatters.currency(claim.principal, currencyCode: settings.currency)} '
                              'paid back · ${claim.status.label}',
                    ),
                  if (claim != null && _paidFor) ...<Widget>[
                    const SizedBox(height: AppSpacing.md),
                    PaidForCard(
                      claim: claim,
                      currency: settings.currency,
                      today: AppDateUtils.today(),
                      onRepay: _saving ? null : () => _repay(claim),
                    ),
                  ],
                  if (claim != null && !_paidFor && claim.received > 0) ...<Widget>[
                    const SizedBox(height: AppSpacing.sm),
                    AppNotice(
                      message: '${Formatters.currency(claim.received, currencyCode: settings.currency)} '
                          'already paid back stays as plain money in on its '
                          'account, and this becomes your own spending again.',
                    ),
                  ],
                ],
              ],
              isPersonal: SchemaCapabilities.personal ? _isPersonal : null,
              onPersonal: (bool value) => setState(() => _isPersonal = value),
              groupField: SchemaCapabilities.expenseGroups
                  ? GroupField(
                      groups: _watchGroups(),
                      value: _groupId,
                      enabled: !_saving,
                      onChanged: (String? id) => setState(() => _groupId = id),
                      onCreate: _createGroup,
                    )
                  : null,
              groupSummary: SchemaCapabilities.expenseGroups
                  ? groupSummary(_watchGroups(), _groupId)
                  : null,
              merchant: SchemaCapabilities.merchant ? _merchant : null,
              description: _description,
              tags: showTags ? _tags : null,
              tagDraft: _tagDraft,
              knownTags: _knownTags,
              onTags: (List<String> next) => setState(() => _tags = next),
              notes: _notes,
              methods: payments.methods,
              methodId: _methodId(payments.methods),
              onMethod: (String? id) => setState(() {
                _paymentMethodId = id;
                _methodChosen = true;
              }),
              // A new one only: an expense already saved is turned into the
              // bill payment from its account's statement instead.
              onRecordBillPayment: widget.isEditing || _saving ? null : _recordAsBillPayment,
            ),

            if (!SchemaCapabilities.merchant &&
                SchemaCapabilities.resolved) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              const AppNotice(
                message: 'Merchant is hidden because the expenses table has '
                    'no "merchant" column yet. Run the migration from the '
                    'setup notes to enable it.',
              ),
            ],

            if (_error != null) ...<Widget>[
              const SizedBox(height: AppSpacing.lg),
              InlineError(message: _error!),
            ],
          ],
        ),
      ),
    );
  }

  /// Switches between cash or account and credit card. Moving an expense
  /// saved as paid from an account onto a card removes its bank debit, so
  /// that is confirmed first.
  Future<void> _setFunding(bool byCard, List<PaymentMethod> methods) async {
    final Expense? existing = widget.expense;
    final String? fromAccount = existing?.bankAccountId;
    if (byCard && existing != null && fromAccount != null && !_byCard) {
      final String name =
          context.read<BankAccountProvider>().byId(fromAccount)?.nickname ?? 'an account';
      final bool move = await AppFeedback.confirm(
        context,
        title: 'Move this expense to the card?',
        message: 'It is recorded as paid from $name. Paying it by card removes that '
            "bank debit and adds it to the card's outstanding.",
        confirmLabel: 'Move to card',
        destructive: false,
      );
      if (!move || !mounted) return;
    }
    setState(() {
      _byCard = byCard;
      _error = null;
      // Paid by credit card means the Credit Card method, which the user can
      // still change below.
      final String? cardMethod = creditCardMethod(methods)?.id;
      if (byCard && cardMethod != null) {
        _paymentMethodId = cardMethod;
        _methodChosen = true;
      }
    });
  }

  /// What was typed is a card bill payment, not an expense: it is recorded
  /// as one — the card's Pay bill, prefilled — and this form closes.
  Future<void> _recordAsBillPayment() async {
    FocusScope.of(context).unfocus();
    final String note = _description.text.trim().isNotEmpty
        ? _description.text.trim()
        : _merchant.text.trim();
    final bool? recorded = await openCardBillPayment(
      context,
      amount: Validators.parseAmount(_amount.text),
      accountId: _byCard ? null : _sourceAccountId(context.read<BankAccountProvider>().accounts),
      date: _date,
      note: note.isEmpty ? null : note,
    );
    if (recorded == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _submitted = true;
    });

    final bool formValid = _formKey.currentState!.validate();

    if (_categoryId == null) {
      setState(() => _error = 'Choose a category for this expense.');
      return;
    }
    // Never save while the card list is still loading or failed: that would
    // silently drop the card from a purchase.
    final CreditCardProvider cards = context.read<CreditCardProvider>();
    final bool payByCard = SchemaCapabilities.creditCards && _byCard;
    final bool cardKnown = cards
        .selectable(keepId: widget.expense?.creditCardId)
        .any((CardOverview o) => o.card.id == _creditCardId);
    if (payByCard && !cardKnown) {
      setState(() => _error = cards.isLoading || cards.hasError
          ? 'Your cards could not be loaded yet, so this cannot be saved '
              'against a card. Try again in a moment.'
          : 'Choose the credit card this was paid with.');
      return;
    }
    final bool paidForKnown =
        _paidForOffered && _claimRead == _ClaimRead.known;
    if (paidForKnown && _paidFor && _paidForPerson.text.trim().isEmpty) {
      setState(() => _error = 'Add who you paid for.');
      return;
    }
    // What has been paid back already can never be more than what was paid
    // for them.
    final ClaimSummary? claim = _claim;
    final double? amount = Validators.parseAmount(_amount.text);
    if (_paidFor && claim != null && amount != null &&
        (amount * 100).round() < (claim.received * 100).round()) {
      setState(() => _error = '${Formatters.currency(claim.received, currencyCode: context.read<SettingsProvider>().currency)} '
          'has already been paid back, so the amount cannot be less than that.');
      return;
    }
    if (!formValid) return;

    final String? userId = context.read<AuthProvider>().userId;
    if (userId == null) {
      setState(() => _error = 'You are signed out. Please sign in again.');
      return;
    }

    setState(() => _saving = true);

    final ExpenseProvider provider = context.read<ExpenseProvider>();
    final Expense draft = Expense(
      id: widget.expense?.id ?? '',
      userId: userId,
      amount: Validators.parseAmount(_amount.text)!,
      expenseDate: _date,
      categoryId: _categoryId,
      paymentMethodId: _methodId(context.read<PaymentMethodProvider>().methods),
      // One funding source: a card purchase never touches a bank balance.
      bankAccountId: payByCard
          ? null
          : _sourceAccountId(context.read<BankAccountProvider>().accounts),
      creditCardId: payByCard ? _creditCardId : null,
      merchant: _merchant.text,
      description: _description.text,
      notes: _notes.text,
      // Written only once migration 019 is in place.
      isPersonal: _isPersonal,
      // Written only once migration 026 is in place; null: no group.
      expenseGroupId: SchemaCapabilities.expenseGroups ? _groupId : null,
      emiPlanId: SchemaCapabilities.emi ? _emiPlanId : null,
      emiComponent: widget.expense?.emiComponent,
    );

    final bool ok = await provider.save(
      draft,
      // An edit writes the plan only when the pick changed.
      writeEmiPlan:
          SchemaCapabilities.emi && _emiPlanId != widget.expense?.emiPlanId,
      // The form shows the group, so what it holds is written (null clears it).
      writeGroup: SchemaCapabilities.expenseGroups,
      // Marked, unmarked, or — when it never was and still is not, or its
      // claim could not be read — left alone.
      paidFor: _paidForOffered
          ? paidForChange(
              known: paidForKnown,
              paidFor: _paidFor,
              person: _paidForPerson.text,
              claim: _claim?.receivable,
            )
          : const PaidForChange.keep(),
      // A tag typed but not confirmed counts too. Left alone when the tags
      // are unavailable.
      tags: _showTags
          ? TagField.withDraft(_tags, _tagDraft.text, _knownTags)
          : null,
    );

    if (!mounted) return;

    if (ok) {
      // The purchase's amount, date or claim may have changed what is owed.
      context.read<ReceivableProvider?>()?.invalidate();
      // ... and what is left pending on its EMI.
      unawaited(context.read<CreditCardProvider>().refreshBalances());
      final String? warning = provider.saveWarning;
      if (warning != null) {
        AppFeedback.error(context, warning);
      } else {
        AppFeedback.success(
          context,
          widget.isEditing ? 'Expense updated' : 'Expense added',
        );
      }
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = provider.errorMessage ?? 'Could not save the expense.';
      });
    }
  }

  Future<void> _confirmDelete() async {
    final Expense? existing = widget.expense;
    if (existing == null) return;

    final bool confirmed = await AppFeedback.confirm(
      context,
      title: 'Delete expense?',
      message: 'This removes '
          '${Formatters.currency(existing.amount, currencyCode: context.read<SettingsProvider>().currency)} '
          'from ${Formatters.dayMonthYear(existing.expenseDate)}. '
          'This cannot be undone.',
    );

    if (!confirmed || !mounted) return;

    setState(() => _saving = true);
    final ExpenseProvider provider = context.read<ExpenseProvider>();
    final bool ok = await provider.delete(existing);

    if (!mounted) return;

    if (ok) {
      // A purchase paid for someone else takes its claim with it.
      context.read<ReceivableProvider?>()?.invalidate();
      unawaited(context.read<CreditCardProvider>().refreshBalances());
      AppFeedback.success(context, 'Expense deleted');
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = provider.errorMessage ?? 'Could not delete the expense.';
      });
    }
  }
}

/// Where the form is with the purchase's claim (migration 005).
enum _ClaimRead {
  /// An edit's claim is being read; the toggle waits for it.
  reading,

  /// The toggle shows the truth: a new expense, or an edit's claim was read.
  known,

  /// The claim could not be read; nothing about it is shown or changed.
  failed,
}

/// Pinned primary action.
///
/// Sits on the scaffold's surface with a top hairline so it reads as a bar
/// rather than as a button floating over the content, and clears the gesture
/// inset itself.
class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.colorScheme.outline)),
      ),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.page,
        AppSpacing.md,
        AppSpacing.page,
        AppSpacing.md + MediaQuery.paddingOf(context).bottom,
      ),
      child: AppButton.submit(
        label: label,
        busy: busy,
        busyLabel: 'Saving…',
        onPressed: busy ? null : onPressed,
      ),
    );
  }
}

/// Payment source: Cash, or one of the user's bank accounts.
///
/// Cash leads and is the default: untracked cash leaves every bank balance
/// untouched, and a kept cash balance (migration 011) is where cash spending
/// belongs — the safe choice either way if the user taps past this field.
class _SourcePicker extends StatelessWidget {
  const _SourcePicker({
    required this.accounts,
    required this.selectedAccountId,
    required this.onSelected,
    required this.enabled,
  });

  final List<BankAccount> accounts;

  /// Null means Cash.
  final String? selectedAccountId;

  final ValueChanged<String?> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (accounts.isEmpty) {
      return const AppNotice(
        message: 'Add a bank account to track expenses against a balance. '
            'Until then everything is recorded as cash.',
      );
    }

    return AccountChoiceChips(
      accounts: accounts,
      selectedId: selectedAccountId,
      enabled: enabled,
      onSelected: onSelected,
    );
  }
}
