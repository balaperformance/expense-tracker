// Rent payees: held to the same fixture as the web app. A payment to one of
// them defaults to Rent with the famspendings tag; the user can still change
// either. Every figure is invented.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:expense_tracker/models/rent.dart';
import 'package:expense_tracker/models/tag.dart';

final File fixtureFile = File('../ui/src/domain/rent.fixture.json');

Map<String, dynamic> readFixture() {
  if (!fixtureFile.existsSync()) {
    fail('The shared rent fixture is missing: ${fixtureFile.path}');
  }
  return jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  final Map<String, dynamic> fixture = readFixture();

  final List<String> payees =
      (fixture['payees'] as List<dynamic>).cast<String>();

  test('rent payees are read from a setting', () {
    expect(parseRentPayees(fixture['setting'] as String), payees);
    expect(parseRentPayees(null), isEmpty);
  });

  test('rent payees are recognised in a payee or a narration', () {
    for (final dynamic c in fixture['texts'] as List<dynamic>) {
      expect(
        isRentPayee(payees, <String?>[c['text'] as String?]),
        c['rent'] as bool,
        reason: '"${c['text']}"',
      );
    }
  });

  test('any of the texts given can name the payee', () {
    expect(isRentPayee(payees, <String?>[null, 'UPI-OTHER', 'RAVI KUMAR']), isTrue);
    expect(isRentPayee(payees, <String?>[null, '']), isFalse);
  });

  test('nothing is rent when no payees are set', () {
    expect(isRentPayee(const <String>[], <String?>['ANITA RAO']), isFalse);
    expect(isRentPayee(const <String>['', ' a '], <String?>['ANITA RAO']), isFalse);
  });

  test('rent comes tagged famspendings, never twice', () {
    for (final dynamic c in fixture['tags'] as List<dynamic>) {
      expect(
        withRentTags((c['before'] as List<dynamic>).cast<String>()),
        (c['after'] as List<dynamic>).cast<String>(),
      );
    }
  });

  test("an existing tag's spelling is kept", () {
    expect(
      withRentTags(<String>[], const <Tag>[Tag(id: 't1', name: 'FamSpendings')]),
      <String>['FamSpendings'],
    );
  });
}
