@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:loam/src/loader/project_loader.dart';
import 'package:loam/src/model/finding.dart';
import 'package:loam/src/rules/insecure_random_rule.dart';
import 'package:loam/src/rules/rule_profile.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_runner.dart';
import '../support/fixture_packages.dart';
import '../support/shared_store.dart';

void main() {
  useSharedAnalyzerStore();

  final fixturePath = p.normalize(
    p.join(
      Directory.current.path,
      'test',
      'fixtures',
      'insecure_random_fixture',
    ),
  );

  late ProjectLoadResult loadResult;

  setUpAll(() async {
    await ensureFixtureResolved(fixturePath);
    loadResult = await const ProjectLoader().load(fixturePath);
    expect(
      loadResult.errors,
      isEmpty,
      reason: loadResult.errors.map((e) => '${e.path}: ${e.reason}').join('; '),
    );
  });

  final rule = InsecureRandomRule(projectRoot: fixturePath);

  test('blocks only in the strict profile', () {
    expect(kRuleProfiles['insecure-random'], RuleProfile.strict);
    expect(RuleProfile.core.blocks('insecure-random'), isFalse);
  });

  test('reports Random() whose value reaches a secret, nothing else', () {
    final findings = rule.run(loadResult);
    // One per Random() creation in flagged.dart: returned from
    // generateToken, via a StringBuffer into resetPassword, a top-level
    // holder into the authToken parameter, a field holder via element
    // writes into sessionKey, the nonce getter, a CSRF header map key and
    // the return of newVerificationCode. clean.dart (secure generator, UI
    // randomness, look-alike names, widget keys, Random parameters) and
    // test/ stay silent.
    final flagged = findings
        .where((f) => f.filePath == 'lib/flagged.dart')
        .map((f) => f.line)
        .toList();
    expect(flagged, [7, 13, 26, 32, 43, 47, 51]);
    expect(findings.map((f) => f.filePath).toSet(), {
      'lib/flagged.dart',
      'lib/suppressed.dart',
    });
    expect(findings.every((f) => f.severity == Severity.warning), isTrue);
    expect(findings.map((f) => f.fingerprint).toSet(), hasLength(8));
  });

  test('isSecretSinkName needs the secret word at the end', () {
    for (final name in [
      'authToken',
      'generatePassword',
      'csrf_tokens',
      'X-CSRF-Token',
      'sessionKey',
      'resetCode',
      'nonce',
    ]) {
      expect(isSecretSinkName(name), isTrue, reason: name);
    }
    for (final name in [
      'tokenLength',
      'passwordHint',
      'tokenColor',
      'key',
      'itemKey',
      'code',
      'userId',
      'token',
      'sessionId',
      'handleToken',
      'nextPageToken',
    ]) {
      expect(isSecretSinkName(name), isFalse, reason: name);
    }
  });

  test('CLI: scan reports it and honours the inline suppression', () async {
    final result = await runCli([
      'scan',
      '--project-root',
      fixturePath,
      '--format',
      'json',
    ]);
    final report = jsonDecode(result.stdout) as Map<String, Object?>;
    final files = [
      for (final f in report['findings']! as List<Object?>)
        if (f case {'ruleId': 'insecure-random', 'filePath': final Object path})
          path,
    ];
    expect(files.toSet(), {'lib/flagged.dart'});
    expect(files, hasLength(7));
  });
}
