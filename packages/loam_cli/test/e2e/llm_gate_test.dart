@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:loam/src/baseline/baseline_engine.dart';
import 'package:loam/src/llm/slop_prompt.dart';
import 'package:loam/src/llm/verdict.dart';
import 'package:loam/src/llm/verdict_cache.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_runner.dart';
import '../support/shared_store.dart';

const _member = '''
int big(int a) {
  final b = a + 1;
  final c = b + 2;
  final d = c + 3;
  final e = d + 4;
  return e;
}''';

/// `loam gate --llm`: cached verdicts only, the prompt version is part of the
/// baseline identity.
void main() {
  useSharedAnalyzerStore();

  late Directory project;
  String root() => project.path;

  Future<CliResult> loam(List<String> args) =>
      runCli(['--no-update-check', ...args, '--project-root', root()]);

  Map<String, dynamic> baselineJson() =>
      jsonDecode(File(p.join(root(), 'baseline.json')).readAsStringSync())
          as Map<String, dynamic>;

  void slopVerdict() =>
      (VerdictCache()..put(_member, Verdict(score: 0.9, label: 'slop'))).save(
        root(),
      );

  setUp(() {
    project = Directory.systemTemp.createTempSync('loam_llm_gate_');
    File(p.join(root(), 'pubspec.yaml')).writeAsStringSync('''
name: llm_gate_project
environment:
  sdk: ">=3.0.0 <4.0.0"
''');
    Directory(p.join(root(), 'lib')).createSync();
    File(p.join(root(), 'lib', 'a.dart')).writeAsStringSync('$_member\n');
  });

  tearDown(() => project.deleteSync(recursive: true));

  test(
    'baseline --write --llm records promptVersion, plain write omits it',
    () async {
      slopVerdict();
      expect((await loam(['baseline', '--write', '--llm'])).exitCode, 0);
      expect(baselineJson()['promptVersion'], slopPromptVersion);
      expect((baselineJson()['findings'] as List).single['ruleId'], 'llm-slop');

      expect((await loam(['baseline', '--write'])).exitCode, 0);
      expect(baselineJson().containsKey('promptVersion'), isFalse);
    },
  );

  test('same prompt version: ratchet as usual, no drift warning', () async {
    slopVerdict();
    await loam(['baseline', '--write', '--llm']);
    final r = await loam(['gate', '--llm', '--profile', 'strict']);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stderr, isNot(contains('promptVersion')));
    expect(r.stdout, matches(RegExp(r'1 (frozen|eingefroren)')));
  });

  test('other prompt version: warning, explained red, refresh hint', () async {
    slopVerdict();
    await loam(['baseline', '--write']); // written without the LLM rule
    final r = await loam(['gate', '--llm', '--profile', 'strict']);
    expect(r.exitCode, 1);
    expect(r.stderr, contains('baseline promptVersion (none) differs'));
    expect(r.stderr, contains('baseline --write --llm'));
    expect(r.stderr, contains('prompt version differs'));

    // Baseline written under an older prompt, same finding set: warns, passes.
    slopVerdict();
    await loam(['baseline', '--write', '--llm']);
    final file = File(p.join(root(), 'baseline.json'));
    file.writeAsStringSync(
      file.readAsStringSync().replaceAll(slopPromptVersion, 'prompt@0'),
    );
    final older = await loam(['gate', '--llm', '--profile', 'strict']);
    expect(older.exitCode, 0);
    expect(older.stderr, contains('prompt@0'));
  });

  test(
    'without --llm the gate is unchanged, even with promptVersion',
    () async {
      slopVerdict();
      await loam(['baseline', '--write', '--llm']);
      final r = await loam(['gate', '--profile', 'strict']);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stderr, isNot(contains('promptVersion')));
      expect(r.stderr, isNot(contains('verdict')));
      // llm-slop baseline entries are not compared without --llm: neither
      // "fixed" nor stale, so --strict-baseline stays green.
      expect(
        r.stdout,
        matches(
          RegExp(r'0 (new|neu), 0 (frozen|eingefroren), 0 (fixed|gefixt)'),
        ),
      );
      final strict = await loam([
        'gate',
        '--profile',
        'strict',
        '--strict-baseline',
      ]);
      expect(strict.exitCode, 0, reason: strict.stderr);
    },
  );

  test('open requests are reported but never turn the gate red', () async {
    await loam(['baseline', '--write', '--llm']); // empty cache
    final r = await loam(['gate', '--llm', '--profile', 'strict']);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stderr, contains('1 open verdict request'));
  });

  test('prune keeps llm entries and promptVersion', () async {
    slopVerdict();
    await loam(['baseline', '--write', '--llm']);
    final r = await loam(['baseline', '--prune']);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stdout, contains('no stale entries'));
    expect(baselineJson()['promptVersion'], slopPromptVersion);
  });

  test('update without --llm keeps llm entries and promptVersion', () async {
    slopVerdict();
    await loam(['baseline', '--write', '--llm']);
    final r = await loam(['baseline', '--update']);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(baselineJson()['promptVersion'], slopPromptVersion);
    expect((baselineJson()['findings'] as List).single['ruleId'], 'llm-slop');
    final gate = await loam(['gate', '--llm', '--profile', 'strict']);
    expect(gate.exitCode, 0, reason: gate.stderr);
  });

  test('frozen llm entries without a cached verdict are undecided, not '
      'stale: strict gate stays green, prune keeps them', () async {
    slopVerdict();
    await loam(['baseline', '--write', '--llm']);
    final cache = File(p.join(root(), '.loam', 'verdicts.json'));

    // Missing cache and slightly changed code (same member, no verdict hit).
    for (final change in <void Function()>[
      cache.deleteSync,
      () => File(
        p.join(root(), 'lib', 'a.dart'),
      ).writeAsStringSync('${_member.replaceAll('+ 4', '+ 5')}\n'),
    ]) {
      change();
      final gate = await loam([
        'gate',
        '--llm',
        '--profile',
        'strict',
        '--strict-baseline',
      ]);
      expect(gate.exitCode, 0, reason: gate.stderr);
      expect(gate.stderr, contains('1 open verdict request'));

      final prune = await loam(['baseline', '--prune']);
      expect(prune.exitCode, 0, reason: prune.stderr);
      expect((baselineJson()['findings'] as List).single['ruleId'], 'llm-slop');
      slopVerdict();
    }
  });

  test('engine round-trips promptVersion additively', () {
    final engine = BaselineEngine(projectRoot: root());
    engine.write(const [], 'ruleset@x', promptVersion: 'prompt@7');
    expect(engine.read().promptVersion, 'prompt@7');
    expect(baselineJson()['schemaVersion'], 1);
    engine.write(const [], 'ruleset@x');
    expect(engine.read().promptVersion, isNull);
  });

  test('promptVersionDrifted only matters when the LLM layer runs', () {
    expect(promptVersionDrifted('prompt@1', null), isFalse);
    expect(promptVersionDrifted(null, null), isFalse);
    expect(promptVersionDrifted('prompt@1', 'prompt@1'), isFalse);
    expect(promptVersionDrifted('prompt@1', 'prompt@2'), isTrue);
    expect(promptVersionDrifted(null, 'prompt@1'), isTrue);
  });
}
