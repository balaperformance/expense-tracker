import 'package:flutter/material.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/formatters.dart';
import '../../models/tag_spending.dart';
import '../common/app_buttons.dart';
import '../common/money_text.dart';

/// A month's spending by tag, highest first — the web app's
/// `TagSpendingList`, on the category list's rows: each tag's total, how many
/// expenses carry it and its share of the month's spending. Tags overlap, so
/// each share is of the whole month.
///
/// With [limit], only the top [limit] tags show at first; when there are
/// more, "See all tags (n)" opens the rest and "Show less" folds them again.
/// Give it a key per month so another month opens folded.
class TagSpendingList extends StatefulWidget {
  const TagSpendingList({
    super.key,
    required this.tags,
    required this.currency,
    this.limit,
    this.onTap,
  });

  final List<TagSpend> tags;
  final String currency;
  final int? limit;

  /// A tag tapped: its own expenses (Home → the tag's screen).
  final ValueChanged<TagSpend>? onTap;

  @override
  State<TagSpendingList> createState() => _TagSpendingListState();
}

class _TagSpendingListState extends State<TagSpendingList> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final int? limit = widget.limit;
    final bool folds = limit != null && widget.tags.length > limit;
    final List<TagSpend> shown =
        folds && !_all ? widget.tags.take(limit).toList() : widget.tags;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < shown.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.md),
          _TagRow(
            spend: shown[i],
            currency: widget.currency,
            onTap: widget.onTap == null ? null : () => widget.onTap!(shown[i]),
          ),
        ],
        if (folds) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              label: _all ? 'Show less' : 'See all tags (${widget.tags.length})',
              icon: _all ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: AppButtonSize.small,
              variant: AppButtonVariant.ghost,
              onPressed: () => setState(() => _all = !_all),
            ),
          ),
        ],
      ],
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({required this.spend, required this.currency, this.onTap});

  final TagSpend spend;
  final String currency;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Widget row = _row(context);
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: '#${spend.name}: see its expenses',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: row,
        ),
      ),
    );
  }

  Widget _row(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color tone = theme.colorScheme.primary;
    final int n = spend.count;
    return Row(
      children: <Widget>[
        Container(
          width: AppSpacing.avatarSm,
          height: AppSpacing.avatarSm,
          decoration: BoxDecoration(
            color: tone.withOpacity(
              theme.brightness == Brightness.dark ? 0.24 : 0.14,
            ),
            borderRadius: BorderRadius.circular(AppSpacing.avatarSm * 0.29),
          ),
          child: Icon(Icons.tag_rounded, size: AppSpacing.avatarSm * 0.5, color: tone),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '#${spend.name}',
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  MoneyText(
                    spend.total,
                    currency: currency,
                    compact: true,
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                '$n ${n == 1 ? 'expense' : 'expenses'} · '
                '${Formatters.percent(spend.share)} of spending',
                style: theme.textTheme.labelSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: AppSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                child: LinearProgressIndicator(
                  value: spend.share.clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: ToneColors.wash(context, tone),
                  valueColor: AlwaysStoppedAnimation<Color>(tone),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
