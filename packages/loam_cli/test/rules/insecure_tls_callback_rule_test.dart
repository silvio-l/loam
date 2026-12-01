@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:loam/src/loader/project_loader.dart';
import 'package:loam/src/model/finding.dart';
import 'package:loam/src/model/rule_category.dart';
import 'package:loam/src/rules/insecure_tls_callback_rule.dart';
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
      'insecure_tls_callback_fixture',
    ),
  );

  late ProjectLoadResult loadResult;

  setUpAll(() async {
    await ensureFixtureResolved(fixturePath);
    await ensureFixtureResolved(p.join(fixturePath, '..', 'flutter_stub'));
    loadResult = await const ProjectLoader().load(fixturePath);
    expect(
      loadResult.errors,
      isEmpty,
      reason: loadResult.errors.map((e) => '${e.path}: ${e.reason}').join('; '),
    );
  });

  final rule = InsecureTlsCallbackRule(projectRoot: fixturePath);

  /// `line:kind` for every `// expect: <kind>` marker in [relativePath]; the
  /// marker names the line below it.
  Set<String> expectedIn(String relativePath) {
    final lines = File(p.join(fixturePath, relativePath)).readAsLinesSync();
    final marker = RegExp(r'^\s*// expect: ([\w-]+)$');
    return {
      for (var i = 0; i < lines.length; i++)
        if (marker.firstMatch(lines[i]) case final m?) '${i + 2}:${m[1]}',
    };
  }

  test('rule contract: id, category, strict profile', () {
    expect(rule.ruleId, 'insecure-tls-callback');
    expect(rule.category, RuleCategory.slop);
    expect(kRuleProfiles['insecure-tls-callback'], RuleProfile.strict);
  });

  test('reports exactly the marked TLS bypasses and plaintext URLs', () {
    final findings = rule.run(loadResult);
    final flagged = {
      for (final f in findings)
        if (f.filePath == 'lib/flagged.dart') '${f.line}:${f.kind}',
    };
    final expected = expectedIn('lib/flagged.dart');
    expect(expected, hasLength(13), reason: 'fixture markers');
    expect(flagged, expected);
    expect(findings.map((f) => f.filePath).toSet(), {
      'lib/flagged.dart',
      'lib/suppressed.dart',
    }, reason: 'clean.dart and test code must stay silent');
    for (final f in findings) {
      expect(
        f.severity,
        f.kind == 'tls-bypass' ? Severity.error : Severity.warning,
      );
    }
    expect(findings.map((f) => f.fingerprint).toSet(), hasLength(14));
  });

  test('findings and fingerprints are deterministic', () {
    final a = rule.run(loadResult).map((f) => f.fingerprint).toList();
    final b = rule.run(loadResult).map((f) => f.fingerprint).toList();
    expect(a, b);
  });

  test('CLI: reported by scan, inline suppression honoured', () async {
    final result = await runCli([
      'scan',
      '--project-root',
      fixturePath,
      '--format',
      'json',
    ]);
    final reported = [
      for (final f in (jsonDecode(result.stdout) as Map)['findings'] as List)
        if ((f as Map)['ruleId'] == 'insecure-tls-callback')
          f['filePath'] as String,
    ];
    expect(reported, hasLength(13));
    expect(reported.toSet(), {'lib/flagged.dart'});
  });
}
