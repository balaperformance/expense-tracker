import 'package:flutter/material.dart';

import '../../core/theme/app_glass.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_spacing.dart';

/// A form section that folds away — the web app's `Collapsible`, and
/// [SettingsGroup] at the scale of a field label.
///
/// The label row is the toggle: an optional icon, the label, one quiet line
/// saying what is inside or what was chosen ([summary]), and a chevron that
/// turns over as it opens. The whole row is the tap target, never less than
/// 40px tall.
///
/// A folded section's content is not built at all (its values live in the
/// screen's controllers and state, so nothing is lost); it is built again,
/// fresh, each time it opens — which is what lets a notes box use
/// `autofocus` to take the cursor when the user opens it. Under the
/// platform's reduce-motion setting it opens and closes in one step.
class CollapsibleSection extends StatefulWidget {
  const CollapsibleSection({
    super.key,
    required this.label,
    required this.child,
    this.summary,
    this.icon,
    this.initiallyOpen = false,
    this.onOpenChanged,
  });

  /// Told each time the user opens or closes it.
  final ValueChanged<bool>? onOpenChanged;

  final String label;

  /// The line beside the label: what is inside, or its current value.
  final String? summary;

  final IconData? icon;
  final Widget child;

  /// Read once, when the section is first built.
  final bool initiallyOpen;

  /// Drawn size of the chevron's disc.
  static const double _chevron = 26;

  @override
  State<CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<CollapsibleSection>
    with SingleTickerProviderStateMixin {
  late bool _open = widget.initiallyOpen;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.normal,
    value: _open ? 1 : 0,
  );

  late final Animation<double> _reveal = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.standard,
  );

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _open = !_open);
    if (_reduced) {
      _controller.value = _open ? 1 : 0;
    } else if (_open) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
    widget.onOpenChanged?.call(_open);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String? summary = widget.summary;
    final IconData? icon = widget.icon;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: _toggle,
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(minHeight: AppSpacing.buttonHeight),
              child: Padding(
                // FieldLabel's inset, so a folded section lines up with the
                // plain labels above and below it.
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
                child: Row(
                  children: <Widget>[
                    if (icon != null) ...<Widget>[
                      Icon(icon, size: AppSpacing.iconSm, color: scheme.onSurfaceVariant),
                      const SizedBox(width: AppSpacing.xs + AppSpacing.xxs),
                    ],
                    // One line: the label first, then the summary, cut short
                    // at the end — so on a narrow phone the summary gives way
                    // before the label does, and nothing overflows.
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          text: widget.label,
                          style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurface),
                          children: <InlineSpan>[
                            if (summary != null)
                              TextSpan(text: '   $summary', style: theme.textTheme.labelSmall),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: _reduced ? Duration.zero : AppMotion.normal,
                      curve: AppMotion.standard,
                      child: Container(
                        width: CollapsibleSection._chevron,
                        height: CollapsibleSection._chevron,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppGlass.of(context).fill,
                          border: Border.all(color: scheme.outline, width: 0.75),
                        ),
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: AppSpacing.iconSm,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _reveal,
          builder: (BuildContext context, Widget? child) {
            if (_controller.isDismissed) return const SizedBox.shrink();
            return ClipRect(
              // Clipped only while it moves: once open, shadows and focus
              // outlines must be free to fall outside the panel.
              clipBehavior:
                  _controller.isCompleted ? Clip.none : Clip.hardEdge,
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: _reveal.value,
                child: child,
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
