import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:military_proton/data/policy_adapter.dart';
import 'package:military_proton/domain/contract.dart';
import 'package:military_proton/domain/ratchet.dart';
import 'package:military_proton/domain/rules_export.dart';

import 'test_contract.dart';

void main() {
  group('delay-to-open contract field', () {
    test('defaults to hard block and round-trips JSON', () {
      final DisciplineContract signed = buildContract();
      expect(signed.delaySeconds, 0);
      final DisciplineContract delay = buildContract(delaySeconds: 30);
      final DisciplineContract restored = DisciplineContract.fromJson(
        jsonDecode(jsonEncode(delay.toJson())) as Map<String, Object?>,
      );
      expect(restored.delaySeconds, 30);
      expect(restored, delay);
    });

    test('old JSON without delaySeconds parses as hard block', () {
      final Map<String, Object?> json = buildContract().toJson()
        ..remove('delaySeconds');
      expect(DisciplineContract.fromJson(json).delaySeconds, 0);
    });

    test('only 0/10/30/60 are accepted', () {
      expect(() => buildContract(delaySeconds: 15), throwsArgumentError);
      for (final int option in delaySecondOptions) {
        expect(buildContract(delaySeconds: option).delaySeconds, option);
      }
    });

    test('native projection carries delaySeconds', () {
      final Map<String, Object?> projection = nativePolicyProjection(
        buildContract(delaySeconds: 60),
        signed: true,
      );
      expect(projection['delaySeconds'], 60);
    });
  });

  group('delay ratchet', () {
    test('hard block can never become a delay', () {
      final DisciplineContract signed = buildContract();
      final RatchetResult result = validateTightening(
        signed,
        signed.copyWith(delaySeconds: 10, version: 2),
      );
      expect(result.isRejected, isTrue);
      expect(
        result.violations.map((RatchetViolation v) => v.code),
        contains(RatchetViolationCode.delayWeakened),
      );
    });

    test('signed delay only rises', () {
      final DisciplineContract signed = buildContract(delaySeconds: 10);
      expect(
        isLegalTightening(
          signed,
          signed.copyWith(delaySeconds: 30, version: 2),
        ),
        isTrue,
      );
      expect(
        isLegalTightening(
          signed,
          signed.copyWith(delaySeconds: 10, version: 2),
        ),
        isTrue,
      );
      for (final int weaker in <int>[0]) {
        final RatchetResult result = validateTightening(
          signed,
          signed.copyWith(delaySeconds: weaker, version: 2),
        );
        expect(result.isRejected, isTrue);
      }
      final DisciplineContract sixty = buildContract(delaySeconds: 60);
      expect(
        validateTightening(
          sixty,
          sixty.copyWith(delaySeconds: 30, version: 2),
        ).isRejected,
        isTrue,
      );
    });
  });

  group('export / import rules', () {
    test('export carries rules only, no personal data', () {
      final String text = exportRulesJson(buildContract(delaySeconds: 30));
      expect(text, contains('"kind": "military-proton-rules"'));
      expect(text, contains('"delaySeconds": 30'));
      expect(text, isNot(contains('Pray on time')));
      expect(text, isNot(contains('+8801000000000')));
      expect(text, isNot(contains('23.8103')));
      expect(text, isNot(contains('contract-1')));
    });

    test('export parses back to the same rules', () {
      final DisciplineContract contract = buildContract(
        delaySeconds: 30,
        blockShortVideo: true,
      );
      final ImportedRules rules = parseImportedRules(
        exportRulesJson(contract),
      );
      expect(rules.delaySeconds, 30);
      expect(rules.blockedApps, contract.blockedApps);
      expect(rules.strictness, contract.strictness);
      expect(rules.deepWorkBlocks, contract.deepWorkBlocks);
    });

    test('bad files are rejected with plain messages', () {
      expect(() => parseImportedRules('not json'), throwsFormatException);
      expect(
        () => parseImportedRules('{"kind":"other","formatVersion":1}'),
        throwsFormatException,
      );
      expect(
        () => parseImportedRules(
          '{"kind":"military-proton-rules","formatVersion":99,'
          '"rules":{}}',
        ),
        throwsFormatException,
      );
      expect(
        () => parseImportedRules(
          '{"kind":"military-proton-rules","formatVersion":1,'
          '"rules":{"delaySeconds":15}}',
        ),
        throwsFormatException,
      );
      expect(
        () => parseImportedRules(
          '{"kind":"military-proton-rules","formatVersion":1,'
          '"rules":{"blockedApps":["a.b"],'
          '"whitelistApps":["a.b"]}}',
        ),
        throwsFormatException,
      );
    });

    test('import over signed contract only tightens', () {
      final DisciplineContract signed = buildContract(delaySeconds: 10);
      final ImportedRules weaker = parseImportedRules(
        '{"kind":"military-proton-rules","formatVersion":1,'
        '"rules":{"delaySeconds":0,"strictness":1,'
        '"gamingLimitMinutes":600,"blockedApps":[],'
        '"faithMode":"christian"}}',
      );
      final DisciplineContract merged = mergeImportedRules(signed, weaker);
      expect(merged.delaySeconds, 10);
      expect(merged.strictness, signed.strictness);
      expect(merged.gamingLimitMinutes, signed.gamingLimitMinutes);
      expect(merged.blockedApps, signed.blockedApps);
      expect(merged.faithMode, signed.faithMode);
      expect(validateTightening(signed, merged).isAllowed, isTrue);
    });

    test('import can tighten a signed contract', () {
      final DisciplineContract signed = buildContract(delaySeconds: 10);
      final ImportedRules stronger = parseImportedRules(
        '{"kind":"military-proton-rules","formatVersion":1,'
        '"rules":{"delaySeconds":60,"strictness":5,'
        '"gamingLimitMinutes":10,'
        '"blockedApps":["com.example.social"]}}',
      );
      final DisciplineContract merged = mergeImportedRules(signed, stronger);
      expect(merged.delaySeconds, 60);
      expect(merged.strictness, 5);
      expect(merged.gamingLimitMinutes, 10);
      expect(merged.blockedApps, contains('com.example.social'));
      expect(merged.version, signed.version + 1);
      expect(validateTightening(signed, merged).isAllowed, isTrue);
    });

    test('hard block stays hard block on import', () {
      final DisciplineContract signed = buildContract();
      final ImportedRules rules = parseImportedRules(
        '{"kind":"military-proton-rules","formatVersion":1,'
        '"rules":{"delaySeconds":60}}',
      );
      expect(mergeImportedRules(signed, rules).delaySeconds, 0);
    });
  });
}
