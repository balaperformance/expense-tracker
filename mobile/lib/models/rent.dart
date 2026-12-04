import 'tag.dart';
import 'tag_rules.dart';

/// Monthly rent — the web app's `domain/rent.ts`; both are held to
/// `rent.fixture.json`.
///
/// A payment to one of the user's rent payees defaults to the Rent category
/// with the `famspendings` tag — in the statement import and on Add Expense —
/// and the user can still change either before or after saving.
///
/// Who the rent payees are is personal, so it is never in the code: they come
/// from `RENT_PAYEES` in the git-ignored `.env` ([EnvConfig.rentPayees]) and
/// are handed to the statement engine. Without any, nothing is rent. The
/// fixture's names are invented.

/// The category rent payments default to.
const String rentCategoryName = 'Rent';

/// Icon and colour of the Rent category when the app has to make it (as on
/// the web).
const String rentCategoryIcon = 'home';
const String rentCategoryColor = '#8D6E63';

/// The tags a rent payment gets automatically; the user can still remove them.
const List<String> rentAutoTags = <String>['famspendings'];

/// The payees in a setting: separated by commas, semicolons or new lines;
/// blanks dropped.
List<String> parseRentPayees(String? raw) => <String>[
      for (final String p in (raw ?? '').split(RegExp('[,;\\n]')))
        if (p.trim().isNotEmpty) p.trim(),
    ];

String _squash(String? text) =>
    (text ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Whether any of [texts] — a payee, a description, a statement's narration —
/// names one of [payees]. Matched anywhere, ignoring case, spaces and
/// punctuation, so "ABC0491OKAXI" and "abc0491@okaxis" both match "ABC0491".
/// A payee shorter than three letters or digits never matches.
bool isRentPayee(List<String> payees, Iterable<String?> texts) {
  final List<String> keys = <String>[
    for (final String p in payees)
      if (_squash(p).length >= 3) _squash(p),
  ];
  if (keys.isEmpty) return false;
  return texts
      .map(_squash)
      .any((String text) => text.isNotEmpty && keys.any(text.contains));
}

/// [tags] with the rent tags added: none twice, an existing tag's spelling
/// kept, the per-transaction limit respected.
List<String> withRentTags(List<String> tags, [List<Tag> known = const <Tag>[]]) =>
    rentAutoTags.fold<List<String>>(
      List<String>.of(tags),
      (List<String> list, String name) => TagRules.add(list, name, known),
    );
