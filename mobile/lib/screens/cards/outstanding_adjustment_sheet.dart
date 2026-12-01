import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/date_utils.dart';
import '../../core/utils/formatters.dart';
import '../../models/balance_adjustment.dart' show signedDifference;
import '../../models/card_statement.dart';
import '../../models/credit_card.dart';
import '../../providers/credit_card_provider.dart';
import '../../providers/dashboard_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/category_avatar.dart';
import '../../widgets/common/app_buttons.dart';
import '../../widgets/common/app_feedback.dart';
import '../../widgets/common/app_fields.dart';
import '../../widgets/common/app_sheet.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/surface_card.dart';
import '../accounts/balance_adjustment_sheets.dart' show parseSignedAmount, signedAmountInputFormatters;
import 'statement_adjustment_sheet.dart' show statementAdjustmentRemarksMax;

/// What the app's own rows put on [card]'s outstanding at the end of [date]:
/// the outstanding then, less any adjustment confirmed for that very day.
double appOutstandingOn(CreditCard card, List<CardEntry> entries, DateTime date) =>
    calculatedStatementBalance(cardOutstandingOn(card, entries, date), entries, date);

/// Opens the Adjust outstanding sheet for [card]. Resolves true when saved.
Future<bool?> showOutstandingAdjustmentSheet(BuildContext context, {required CreditCard card}) => showAppSheet<bool>(
      context: context,
      builder: (_) => OutstandingAdjustmentSheet(card: card),
    );

/// Confirms what the card's own app shows as outstanding on a day. The
/// database keeps the difference as one card row from that day on (the 023
/// statement adjustments, on any day): later purchases, bills and payments
/// count from it, and no expense is added.
class OutstandingAdjustmentSheet extends StatefulWidget {
  const OutstandingAdjustmentSheet({super.key, required this.card});

  final CreditCard card;

  @override
  State<OutstandingAdjustmentSheet> createState() => _OutstandingAdjustmentSheetState();
}

class _OutstandingAdjustmentSheetState extends State<OutstandingAdjustmentSheet> {
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _remarks = TextEditingController();
  DateTime _date = AppDateUtils.today();
  bool _submitted = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _remarks.dispose();
    super.dispose();
  }

  bool get _future => _date.isAfter(AppDateUtils.today());

  /// The app's outstanding on [_date], worked out once per date and card
  /// data — not again on every keystroke in the amount.
  ({DateTime date, int revision, double value})? _inApp;

  double _inAppOn(CreditCardProvider cards) {
    final ({DateTime date, int revision, double value})? cached = _inApp;
    if (cached != null && cached.date == _date && cached.revision == cards.revision) return cached.value;
    final double value = appOutstandingOn(widget.card, cards.entriesFor(widget.card.id), _date);
    _inApp = (date: _date, revision: cards.revision, value: value);
    return value;
  }

  Future<void> _save() async {
    setState(() => _submitted = true);
    final double? target = parseSignedAmount(_amount.text);
    if (target == null || _future) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final CreditCardProvider cards = context.read<CreditCardProvider>();
    final bool ok = await cards.adjustStatement(
      cardId: widget.card.id,
      statementDate: _date,
      balance: target,
      remarks: _remarks.text,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _saving = false;
        _error = cards.errorMessage ?? 'Could not adjust the outstanding.';
      });
      return;
    }
    context.read<DashboardProvider?>()?.invalidate();
    final String currency = context.read<SettingsProvider>().currency;
    AppFeedback.success(context, 'Outstanding set to ${Formatters.currency(target, currencyCode: currency)}');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final CreditCardProvider cards = context.watch<CreditCardProvider>();
    String money(double v) => Formatters.currency(v, currencyCode: settings.currency);
    final double inApp = _inAppOn(cards);
    final double? target = parseSignedAmount(_amount.text);
    final bool today = _date == AppDateUtils.today();
    final String? amountError = _submitted && target == null ? 'Enter the outstanding your card app shows.' : null;
    final String? dateError = _submitted && _future ? 'The date cannot be in the future.' : null;
    final TextStyle? errorStyle = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.error);

    return AppSheet(
      title: 'Adjust outstanding',
      subtitle: widget.card.displayLabel,
      footer: AppButton.submit(
        label: 'Save',
        busy: _saving,
        onPressed: _saving ? null : _save,
      ),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text('Outstanding in the app', style: theme.textTheme.bodySmall)),
            MoneyText(inApp, currency: settings.currency, style: theme.textTheme.titleSmall),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        const FieldLabel('Actual outstanding', isRequired: true),
        TextField(
          key: const ValueKey<String>('adjust-outstanding-amount'),
          controller: _amount,
          enabled: !_saving,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          inputFormatters: signedAmountInputFormatters,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: '0', prefixText: '${settings.currencySymbol} '),
        ),
        const SizedBox(height: AppSpacing.xs),
        // Only for today: an earlier day's figure is worked out by the database.
        if (amountError != null)
          Text(amountError, style: errorStyle)
        else if (target != null && today)
          Text(
            billAdjustmentLine(inApp, target, money, outstanding: true),
            key: const ValueKey<String>('adjust-outstanding-line'),
            style: theme.textTheme.labelSmall,
          ),
        const SizedBox(height: AppSpacing.lg),
        const FieldLabel('Date', isRequired: true),
        DateField(
          date: _date,
          enabled: !_saving,
          onChanged: (DateTime v) => setState(() => _date = v),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          dateError ?? 'The day your card app showed this outstanding',
          style: dateError != null ? errorStyle : theme.textTheme.labelSmall,
        ),
        const SizedBox(height: AppSpacing.lg),
        const FieldLabel('Remarks', hint: 'Optional'),
        TextField(
          controller: _remarks,
          enabled: !_saving,
          maxLength: statementAdjustmentRemarksMax,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. As per the card app'),
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Text(_error!, style: errorStyle),
        ],
        const SizedBox(height: AppSpacing.md),
        const AppNotice(
          message: 'Purchases, bills and payments after this date count from this amount. '
              'No expense is added.',
        ),
      ],
    );
  }
}

/// The card's bill and outstanding adjustments, newest first; tapping one
/// shows it and lets it be removed. Nothing when there are none.
class CardAdjustmentsCard extends StatelessWidget {
  const CardAdjustmentsCard({super.key, required this.card, required this.onChanged});

  final CreditCard card;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final CreditCardProvider cards = context.watch<CreditCardProvider>();
    if (!cards.canAdjustStatements) return const SizedBox.shrink();
    final List<CardStatementAdjustment> adjustments = cards.adjustmentsFor(card.id);
    if (adjustments.isEmpty) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final String currency = context.watch<SettingsProvider>().currency;
    String money(double v) => Formatters.currency(v, currencyCode: currency);
    // Its own spacing above: the screen adds this card unconditionally.
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
              child: Text('Bill & outstanding adjustments', style: theme.textTheme.titleMedium),
            ),
            for (int i = 0; i < adjustments.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 1, indent: AppSpacing.rowDividerIndent),
              AppListRow(
                leading: const AdjustmentAvatar(size: 30),
                title: cardAdjustmentTitle(adjustments[i], card,
                    statementDate: Formatters.dayMonthYear, day: Formatters.dayDate),
                subtitle: cardAdjustmentSubtitle(adjustments[i], money),
                showChevron: true,
                onTap: () async {
                  final bool? changed = await showAppSheet<bool>(
                    context: context,
                    builder: (_) => CardAdjustmentSheet(card: card, adjustment: adjustments[i]),
                  );
                  if (changed == true) onChanged();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One bill or outstanding adjustment: what was set, against what, and
/// removing it.
class CardAdjustmentSheet extends StatefulWidget {
  const CardAdjustmentSheet({super.key, required this.card, required this.adjustment});

  final CreditCard card;
  final CardStatementAdjustment adjustment;

  @override
  State<CardAdjustmentSheet> createState() => _CardAdjustmentSheetState();
}

class _CardAdjustmentSheetState extends State<CardAdjustmentSheet> {
  bool _removing = false;

  Future<void> _remove() async {
    final bool confirmed = await AppFeedback.confirm(
      context,
      title: 'Remove adjustment?',
      message: 'The card goes back to what its recorded rows add up to. No transaction is changed.',
      confirmLabel: 'Remove',
    );
    if (!confirmed || !mounted) return;
    setState(() => _removing = true);
    final CreditCardProvider cards = context.read<CreditCardProvider>();
    final bool ok = await cards.resetStatement(widget.adjustment);
    if (!mounted) return;
    if (!ok) {
      setState(() => _removing = false);
      AppFeedback.error(context, cards.errorMessage ?? 'Could not remove the adjustment.');
      return;
    }
    context.read<DashboardProvider?>()?.invalidate();
    AppFeedback.success(context, 'Adjustment removed');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String currency = context.watch<SettingsProvider>().currency;
    String money(double v) => Formatters.currency(v, currencyCode: currency);
    final CardStatementAdjustment a = widget.adjustment;
    final bool bill = isBillAdjustment(a, widget.card);
    Widget fact(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
              const SizedBox(width: AppSpacing.md),
              Flexible(child: Text(value, style: theme.textTheme.titleSmall, textAlign: TextAlign.end)),
            ],
          ),
        );
    return AppSheet(
      title: bill ? 'Bill adjustment' : 'Outstanding adjustment',
      subtitle: widget.card.displayLabel,
      footer: AppButton.submit(
        label: 'Remove',
        variant: AppButtonVariant.danger,
        busy: _removing,
        onPressed: _removing ? null : _remove,
      ),
      children: <Widget>[
        fact(bill ? 'Statement' : 'Date',
            bill ? Formatters.dayMonthYear(a.statementDate) : Formatters.dayDate(a.statementDate)),
        fact('Set to', money(a.targetBalance)),
        fact('App had', money(a.calculatedBalance)),
        fact('Difference', signedDifference(a.targetBalance - a.calculatedBalance, money)),
        if (a.remarks != null) fact('Remarks', a.remarks!),
      ],
    );
  }
}
