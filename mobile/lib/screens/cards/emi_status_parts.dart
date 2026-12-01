import 'package:flutter/material.dart';

import '../../core/theme/app_spacing.dart';
import '../../models/emi_plan.dart';
import '../../widgets/common/app_buttons.dart';
import '../../widgets/common/money_text.dart';
import '../../widgets/common/surface_card.dart';
import 'emi_close_sheet.dart';

/// A plan's status as a badge: "Active", "All instalments paid",
/// "Completed", "Closed · settled early"…
class EmiStatusBadge extends StatelessWidget {
  const EmiStatusBadge({super.key, required this.plan, required this.status});

  final EmiPlan plan;
  final EmiStatus status;

  @override
  Widget build(BuildContext context) {
    final Color tone = switch (status) {
      EmiStatus.active => Theme.of(context).colorScheme.primary,
      EmiStatus.allPaid => ToneColors.warning(context),
      EmiStatus.completed => ToneColors.income(context),
      EmiStatus.closed => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return AppBadge(label: emiStatusLabel(plan, status), tone: tone);
  }
}

/// "Close EMI" for an open plan whose instalments are all in.
class CloseEmiQuickAction extends StatelessWidget {
  const CloseEmiQuickAction({super.key, required this.plan});

  final EmiPlan plan;

  @override
  Widget build(BuildContext context) => AppButton(
        label: 'Close EMI',
        size: AppButtonSize.small,
        variant: AppButtonVariant.secondary,
        onPressed: () => showCloseEmiSheet(context, plan: plan),
      );
}

/// The closed plans of a list, collapsed under "Closed EMIs ({n})".
class ClosedEmisGroup extends StatelessWidget {
  const ClosedEmisGroup({super.key, required this.children});

  /// One row per closed plan.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Theme(
      // No divider lines above and below the expanded tile.
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        childrenPadding: EdgeInsets.zero,
        title: Text('Closed EMIs (${children.length})', style: theme.textTheme.labelLarge),
        children: children,
      ),
    );
  }
}
