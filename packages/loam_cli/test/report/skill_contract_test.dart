@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:loam/src/baseline/baseline_engine.dart';
import 'package:loam/src/llm/slop_prompt.dart' show slopPromptVersion;
import 'package:loam/src/llm/verdict_cache.dart';
import 'package:loam/src/llm/verdict_exchange.dart';
import 'package:loam/src/model/finding.dart';
import 'package:loam/src/report/json_reporter.dart';
import 'package:loam/src/report/reporter.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Handover contract between `loam --format json` and the loam.dev skill in
/// `skill/`: the skill names the report and baseline schema versions it was
/// written against and refuses others. These tests turn red when the CLI
/// emits a schema the skill does not know, so schema drift is noticed here and
/// not by an agent misreading fields.
void main() {
  // `dart test` runs from packages/loam_cli/ -> the repo root is two levels up.
  final repoRoot = p.normalize(p.join(Directory.current.path, '..', '..'));
  final skillDir = p.join(repoRoot, 'skill', 'skills', 'loam');
  final script = p.join(skillDir, 'scripts', 'loam_findings.dart');
  final String? notInRepo = File(script).existsSync()
      ? null
      : 'skill/ is not part of the published package';

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('loam_skill_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Finding finding(String fingerprint, String ruleId, Severity severity) =>
      Finding(
        ruleId: ruleId,
        severity: severity,
        filePath: p.join(tmp.path, 'lib', 'a.dart'),
        line: 3,
        message: 'm',
        fingerprint: fingerprint,
      );

  Map<String, dynamic> render(List<Finding> findings) =>
      jsonDecode(
            const JsonReporter().render(
              ReportPayload(
                findings: findings,
                projectRoot: tmp.path,
                rulesetVersion: 'ruleset@abc',
                toolVersion: '0.0.0',
                isTty: false,
              ),
            ),
          )
          as Map<String, dynamic>;

  Future<(int, Map<String, dynamic>)> runSkill(
    Map<String, dynamic> report, {
    String? baselinePath,
  }) async {
    final reportFile = File(p.join(tmp.path, 'report.json'))
      ..writeAsStringSync(jsonEncode(report));
    final r = await Process.run(Platform.resolvedExecutable, [
      script,
      '--report',
      reportFile.path,
      if (baselinePath != null) ...['--baseline', baselinePath],
    ]);
    return (r.exitCode, jsonDecode(r.stdout as String) as Map<String, dynamic>);
  }

  test('the skill names the schema version loam emits', skip: notInRepo, () {
    final emitted = render(const [])['schemaVersion'];
    final source = File(script).readAsStringSync();
    final supported = RegExp(
      r'const supportedReportSchema = (\d+);',
    ).firstMatch(source)?.group(1);
    final skillMd = File(p.join(skillDir, 'SKILL.md')).readAsStringSync();

    expect(supported, '$emitted');
    expect(skillMd, contains('**`schemaVersion` $emitted**'));
  });

  test(
    'the skill names the LLM exchange files and prompt version',
    skip: notInRepo,
    () {
      final skillMd = File(p.join(skillDir, 'SKILL.md')).readAsStringSync();

      expect(skillMd, contains(llmRequestsRelativePath));
      expect(skillMd, contains(VerdictCache.relativePath));
      expect(skillMd, contains('--answers'));
      expect(skillMd, contains('promptVersion'));
      expect(slopPromptVersion, startsWith('prompt@'));
    },
  );

  test(
    'ratchet view: only findings outside the real baseline are actionable',
    skip: notInRepo,
    () async {
      final old = finding('fp-old', 'slop-empty-catch', Severity.warning);
      final fresh = finding('fp-new', 'unused-public-exports', Severity.error);
      BaselineEngine(projectRoot: tmp.path).write([old], 'ruleset@abc');

      final (code, out) = await runSkill(
        render([old, fresh]),
        baselinePath: p.join(tmp.path, 'baseline.json'),
      );

      expect(code, 0);
      expect(out['compatible'], isTrue);
      expect(out['mode'], 'ratchet');
      expect(
        [for (final f in out['findings'] as List) f['fingerprint']],
        ['fp-new'],
      );
      expect(out['baselined'], {
        'total': 1,
        'byRule': {'slop-empty-catch': 1},
      });
      expect((out['baseline'] as Map)['rulesetMatches'], isTrue);
    },
  );

  test(
    'a different report schemaVersion is refused',
    skip: notInRepo,
    () async {
      final report = render(const []);
      report['schemaVersion'] = (report['schemaVersion'] as int) + 1;

      final (code, out) = await runSkill(report);

      expect(code, 2);
      expect(out['compatible'], isFalse);
    },
  );
}
