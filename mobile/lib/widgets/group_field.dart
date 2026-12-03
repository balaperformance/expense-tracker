import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/app_spacing.dart';
import '../models/expense_group.dart';
import 'common/app_buttons.dart';
import 'common/app_fields.dart';
import 'common/state_views.dart';

/// Which expense group an expense belongs to (migration 026) — the web app's
/// `GroupField`: one chip per group (the chosen one tapped again, or
/// "No group", takes it out) and a box to make a new group on the spot. A
/// name that is already a group picks that group instead of making a second.
class GroupField extends StatefulWidget {
  const GroupField({
    super.key,
    required this.groups,
    required this.value,
    required this.onChanged,
    required this.onCreate,
    this.enabled = true,
  });

  final List<ExpenseGroup> groups;

  /// The chosen group; null: none.
  final String? value;
  final ValueChanged<String?> onChanged;

  /// Creates a group right here ("Ooty Trip") and returns it — or no group
  /// and an error saying why — and the field then picks it.
  final Future<({ExpenseGroup? group, String? error})> Function(String name)
      onCreate;
  final bool enabled;

  @override
  State<GroupField> createState() => _GroupFieldState();
}

class _GroupFieldState extends State<GroupField> {
  final TextEditingController _name = TextEditingController();
  bool _creating = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final ExpenseGroup? existing =
        ExpenseGroup.findByName(widget.groups, _name.text);
    if (existing != null) {
      widget.onChanged(existing.id);
      setState(() {
        _name.clear();
        _error = null;
      });
      return;
    }
    final String? problem = ExpenseGroup.nameProblem(_name.text, widget.groups);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _creating = true;
      _error = null;
    });
    final ({ExpenseGroup? group, String? error}) result =
        await widget.onCreate(ExpenseGroup.normaliseName(_name.text));
    if (!mounted) return;
    final ExpenseGroup? group = result.group;
    setState(() {
      _creating = false;
      if (group == null) {
        _error = result.error ?? 'Could not create the group.';
      } else {
        _name.clear();
      }
    });
    if (group != null) widget.onChanged(group.id);
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.enabled && !_creating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.groups.isNotEmpty) ...<Widget>[
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              AppChoiceChip(
                label: 'No group',
                icon: Icons.close_rounded,
                selected: widget.value == null,
                enabled: enabled,
                onSelected: () => widget.onChanged(null),
              ),
              for (final ExpenseGroup group in widget.groups)
                AppChoiceChip(
                  label: group.name,
                  icon: Icons.folder_outlined,
                  selected: group.id == widget.value,
                  enabled: enabled,
                  onSelected: () => widget
                      .onChanged(group.id == widget.value ? null : group.id),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _name,
                enabled: enabled,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                inputFormatters: <TextInputFormatter>[
                  LengthLimitingTextInputFormatter(ExpenseGroup.maxNameLength),
                ],
                decoration: InputDecoration(
                  hintText: widget.groups.isEmpty
                      ? 'Name a group, e.g. Ooty Trip'
                      : 'New group, e.g. Ooty Trip',
                  prefixIcon:
                      const Icon(Icons.folder_outlined, size: AppSpacing.iconMd),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (String text) {
                  if (text.trim().isNotEmpty) _create();
                },
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _name,
              builder: (BuildContext context, TextEditingValue value, _) =>
                  AppButton(
                label: 'Create',
                icon: Icons.add_rounded,
                size: AppButtonSize.small,
                variant: AppButtonVariant.tonal,
                busy: _creating,
                onPressed: enabled && value.text.trim().isNotEmpty ? _create : null,
              ),
            ),
          ],
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          InlineError(message: _error!),
        ],
      ],
    );
  }
}

/// The folded group row's line: the group chosen, or that it is optional.
String groupSummary(List<ExpenseGroup> groups, String? value) {
  for (final ExpenseGroup g in groups) {
    if (g.id == value) return g.name;
  }
  return 'Optional · a trip or an event';
}
