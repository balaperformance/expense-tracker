import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/date_utils.dart';
import '../../models/emi_plan.dart';
import '../../providers/credit_card_provider.dart';
import '../../providers/receivable_provider.dart';
import '../../widgets/common/app_buttons.dart';
import '../../widgets/common/app_feedback.dart';
import '../../widgets/common/app_fields.dart';
import '../../widgets/common/app_sheet.dart';
import '../../widgets/common/state_views.dart';
import '../../widgets/common/surface_card.dart';

/// Opens the Close EMI sheet for [plan]. Pops true once it is closed.
Future<bool?> showCloseEmiSheet(BuildContext context, {required EmiPlan plan}) =>
    showAppSheet<bool>(
      context: context,
      builder: (BuildContext _) => CloseEmiSheet(plan: plan),
    );

/// Asks, then reopens a closed [plan]. Resolves to whether it was reopened.
Future<bool> reopenEmi(BuildContext context, EmiPlan plan) async {
  final bool ok = await AppFeedback.confirm(
    context,
    title: 'Reopen this EMI?',
    message: 'It is offered for new expenses and card statement imports again.',
    confirmLabel: 'Reopen',
    destructive: false,
  );
  if (!ok || !context.mounted) return false;
  final CreditCardProvider provider = context.read<CreditCardProvider>();
  final bool done = await provider.reopenPlan(plan);
  if (!context.mounted) return done;
  if (done) {
    context.read<ReceivableProvider?>()?.invalidate();
    AppFeedback.success(context, 'EMI reopened');
  } else {
    AppFeedback.error(context, provider.errorMessage ?? 'Could not reopen the EMI.');
  }
  return done;
}

/// Closes an EMI plan: why (completed, settled early, cancelled) and when.
/// Only the plan's closing fields change — every instalment, payment, claim
/// and repayment stays as it is.
class CloseEmiSheet extends StatefulWidget {
  const CloseEmiSheet({super.key, required this.plan});

  final EmiPlan plan;

  @override
  State<CloseEmiSheet> createState() => _CloseEmiSheetState();
}

class _CloseEmiSheetState extends State<CloseEmiSheet> {
  late String _reason = context.read<CreditCardProvider>().statusOf(widget.plan) == EmiStatus.allPaid
      ? 'completed'
      : 'settled';
  DateTime _date = AppDateUtils.today();
  bool _saving = false;
  String? _error;

  bool get _future => _date.isAfter(AppDateUtils.today());

  Future<void> _submit() async {
    if (_future) {
      setState(() => _error = 'The date cannot be in the future.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final CreditCardProvider provider = context.read<CreditCardProvider>();
    final bool done = await provider.closePlan(widget.plan, on: _date, reason: _reason);
    if (!mounted) return;
    if (done) {
      context.read<ReceivableProvider?>()?.invalidate();
      AppFeedback.success(context, 'EMI closed');
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = provider.errorMessage ?? 'Could not close the EMI.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? person = widget.plan.person;
    return AppSheet(
      title: 'Close EMI',
      subtitle: widget.plan.title,
      footer: AppButton.submit(
        label: 'Close EMI',
        busy: _saving,
        onPressed: _saving ? null : _submit,
      ),
      children: <Widget>[
        const FieldLabel('Why'),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final String reason in emiCloseReasons)
              AppChoiceChip(
                label: emiCloseReasonLabels[reason]!,
                selected: _reason == reason,
                enabled: !_saving,
                onSelected: () => setState(() => _reason = reason),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        FieldLabel('Date', isRequired: true, hint: _future ? 'The date cannot be in the future.' : null),
        DateField(
          date: _date,
          enabled: !_saving,
          onChanged: (DateTime v) => setState(() {
            _date = v;
            _error = null;
          }),
        ),
        const SizedBox(height: AppSpacing.lg),
        AppNotice(
          message: 'It is no longer offered for new expenses or matched by card '
              'statement imports, and stops counting down what is pending. Every '
              'instalment and payment stays as it is.'
              '${person == null ? '' : ' What $person still owes stays on their list.'}',
        ),
        if (_error != null && !_future) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          InlineError(message: _error!),
        ],
      ],
    );
  }
}
