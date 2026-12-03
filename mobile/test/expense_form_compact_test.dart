// Add/Edit Expense is compact: the EMI picker, the tag text box and the notes
// box start folded under a row that says what they hold, while the tag chips
// always show; opening a section shows its fields and keeps what they hold.
// The statement import editors are not folded. Every figure is invented.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/models/emi_plan.dart';
import 'package:expense_tracker/models/expense_category.dart';
import 'package:expense_tracker/models/tag.dart';
import 'package:expense_tracker/widgets/common/collapsible_section.dart';
import 'package:expense_tracker/widgets/expense_fields.dart';
import 'package:expense_tracker/widgets/tag_field.dart';

const List<ExpenseCategory> categories = <ExpenseCategory>[
  ExpenseCategory(id: 'cat-food', userId: 'u1', name: 'Food'),
];

const EmiPlan phone = EmiPlan(id: 'plan-phone', userId: 'u1', cardId: 'c1', title: 'Phone EMI');

const List<Tag> known = <Tag>[Tag(id: 't1', name: 'office'), Tag(id: 't2', name: 'family')];

Finder notesBox() => find.widgetWithText(TextField, 'Notes');
Finder tagBox() => find.widgetWithText(TextField, 'Add tags');

void main() {
  late TextEditingController notes;
  late TextEditingController description;
  late TextEditingController draft;
  late List<String> tags;

  setUp(() {
    tags = <String>['office'];
    notes = TextEditingController();
    description = TextEditingController();
    draft = TextEditingController();
  });

  tearDown(() {
    notes.dispose();
    description.dispose();
    draft.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    required bool compact,
    String? emiPlanId,
    double width = 360,
  }) async {
    tester.view.physicalSize = Size(width * 2, 1400 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    String? picked = emiPlanId;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) => SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ExpenseFields(
              compact: compact,
              categories: categories,
              categoryId: 'cat-food',
              onCategory: (_) {},
              emiPlans: const <EmiPlan>[phone],
              emiPlanId: picked,
              onEmiPicked: (EmiPlan plan) =>
                  setState(() => picked = picked == plan.id ? null : plan.id),
              description: description,
              tags: tags,
              tagDraft: draft,
              knownTags: known,
              onTags: (List<String> next) => setState(() => tags = next),
              notes: notes,
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String label) async {
    final Finder row = find.ancestor(
      of: find.textContaining(label, findRichText: true),
      matching: find.byType(InkWell),
    );
    await tester.ensureVisible(row.first);
    await tester.tap(row.first);
    await tester.pumpAndSettle();
  }

  testWidgets('EMI, the tag box and notes start folded; the tag chips stay in view',
      (WidgetTester tester) async {
    await pump(tester, compact: true);
    expect(find.byType(CollapsibleSection), findsNWidgets(3));
    expect(find.textContaining('Phone EMI'), findsNothing);
    expect(notesBox(), findsNothing);
    expect(tagBox(), findsNothing);
    expect(find.byType(TagField), findsOneWidget);
    expect(find.text('#office'), findsOneWidget, reason: "the expense's own tag");
    expect(find.text('family'), findsOneWidget, reason: 'a tag that can be added');
    expect(find.textContaining('Optional', findRichText: true), findsWidgets);
  });

  testWidgets('a tag chip is picked with the box still folded', (WidgetTester tester) async {
    await pump(tester, compact: true);
    await tester.ensureVisible(find.text('family'));
    await tester.tap(find.text('family'));
    await tester.pumpAndSettle();
    expect(tags, <String>['office', 'family']);
    expect(find.text('#family'), findsOneWidget);
    expect(tagBox(), findsNothing);
  });

  testWidgets('opening Tags shows the box with the cursor in it; folding it keeps a typed tag',
      (WidgetTester tester) async {
    await pump(tester, compact: true);
    await open(tester, 'Tags');
    expect(tagBox(), findsOneWidget);
    final EditableText editable = tester.widget(find.descendant(of: tagBox(), matching: find.byType(EditableText)));
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(tagBox(), 'trip');
    await tester.pumpAndSettle();
    await open(tester, 'Tags');
    expect(tagBox(), findsNothing);
    expect(tags, <String>['office', 'trip']);
    expect(draft.text, isEmpty);
  });

  testWidgets('opening Notes shows the box with the cursor in it, and what is typed is kept',
      (WidgetTester tester) async {
    await pump(tester, compact: true);
    await open(tester, 'Notes');
    expect(notesBox(), findsOneWidget);
    final EditableText editable = tester.widget(find.descendant(of: notesBox(), matching: find.byType(EditableText)));
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(notesBox(), 'Team lunch\nsplit later');
    await tester.pumpAndSettle();
    expect(notes.text, 'Team lunch\nsplit later');

    // Folded again: the row shows the first line, and the text is still there.
    await open(tester, 'Notes');
    expect(notesBox(), findsNothing);
    expect(find.textContaining('Team lunch', findRichText: true), findsOneWidget);
    expect(notes.text, 'Team lunch\nsplit later');
  });

  testWidgets('opening EMI shows the plans; the one picked is named while folded',
      (WidgetTester tester) async {
    await pump(tester, compact: true);
    await open(tester, 'EMI');
    expect(find.textContaining('Phone EMI'), findsWidgets);
    await tester.tap(find.textContaining('Phone EMI').last);
    await tester.pumpAndSettle();
    expect(find.text('A month’s payment lowers what is pending.'), findsNothing);

    // Folded again: the chips are gone and the row names the plan picked.
    await open(tester, 'EMI');
    expect(find.text('A month’s payment lowers what is pending.'), findsNothing);
    final Finder row = find.ancestor(of: find.textContaining('Phone EMI', findRichText: true), matching: find.byType(CollapsibleSection));
    expect(row, findsOneWidget);
  });

  testWidgets('an expense already on an EMI names it on the folded row', (WidgetTester tester) async {
    await pump(tester, compact: true, emiPlanId: 'plan-phone');
    expect(find.textContaining('Phone EMI', findRichText: true), findsOneWidget);
  });

  testWidgets('a narrow phone does not overflow', (WidgetTester tester) async {
    notes.text = 'A very long first line of notes that cannot possibly fit beside the label';
    await pump(tester, compact: true, width: 300);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the import editors are not folded', (WidgetTester tester) async {
    await pump(tester, compact: false);
    expect(find.byType(CollapsibleSection), findsNothing);
    expect(find.text('EMI'), findsOneWidget);
    expect(notesBox(), findsOneWidget);
    expect(tagBox(), findsOneWidget);
  });

  test('the folded line is the first line of the notes', () {
    expect(ExpenseFields.notesSummary(''), 'Optional');
    expect(ExpenseFields.notesSummary('  \n '), 'Optional');
    expect(ExpenseFields.notesSummary('  Ref 4821 \nmore'), 'Ref 4821');
  });
}
