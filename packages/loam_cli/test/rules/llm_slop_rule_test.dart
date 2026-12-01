@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/llm/llm_provider.dart';
import 'package:loam/src/llm/slop_prompt.dart';
import 'package:loam/src/llm/verdict.dart';
import 'package:loam/src/llm/verdict_cache.dart';
import 'package:loam/src/loader/project_loader.dart';
import 'package:loam/src/rules/llm_slop_rule.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixture_packages.dart';

/// Attrappe: answers from a fixed map, counts calls, never touches a network.
class _FakeProvider implements LlmProvider {
  _FakeProvider(this.score, {this.label = 'slop'});
  final double score;
  final String label;
  int calls = 0;

  @override
  Future<Map<String, Verdict>> judge(List<VerdictRequest> requests) async {
    calls++;
    return {
      for (final r in requests) r.key: Verdict(score: score, label: label),
    };
  }
}

class _SilentProvider implements LlmProvider {
  @override
  Future<Map<String, Verdict>> judge(List<VerdictRequest> requests) async =>
      const {};
}

void main() {
  final fixturePath = p.normalize(
    p.join(Directory.current.path, 'test', 'fixtures', 'llm_slop_fixture'),
  );
  late ProjectLoadResult loadResult;

  setUpAll(() async {
    await ensureFixtureResolved(fixturePath);
    loadResult = await const ProjectLoader().load(fixturePath);
    expect(loadResult.errors, isEmpty);
  });

  LlmSlopRule ruleWith(VerdictCache c) =>
      LlmSlopRule(projectRoot: fixturePath, cache: c);

  test('identity and category', () {
    final rule = ruleWith(VerdictCache());
    expect(rule.ruleId, 'llm-slop');
    expect(rule.category.name, 'slop');
  });

  test('without verdicts: no findings, big members are open', () {
    final outcome = ruleWith(VerdictCache()).analyze(loadResult);
    expect(outcome.findings, isEmpty);
    // big, Service.method, Service.value, 2× firstPad — not tiny, not
    // generated.
    expect(outcome.open, hasLength(5));
    for (final r in outcome.open) {
      expect(r.prompt, slopPrompt);
      expect(r.key, endsWith('@$slopPromptVersion'));
    }
  });

  test(
    'provider answers fill the cache; rerun is identical, 0 calls',
    () async {
      final cache = VerdictCache();
      final provider = _FakeProvider(0.9);
      final first = ruleWith(cache).analyze(loadResult);
      expect(await resolveOpenRequests(first.open, provider, cache), 5);
      expect(provider.calls, 1);

      final second = ruleWith(cache).analyze(loadResult);
      final third = ruleWith(cache).analyze(loadResult);
      expect(second.open, isEmpty);
      expect(second.findings, hasLength(5));
      expect(
        third.findings.map((f) => f.fingerprint),
        second.findings.map((f) => f.fingerprint),
      );
      await resolveOpenRequests(second.open, provider, cache);
      expect(provider.calls, 1, reason: 'nothing open ⇒ provider not called');
    },
  );

  test('threshold: just below ⇒ no finding, at threshold ⇒ finding', () async {
    for (final (score, label, expected) in [
      (0.69, 'slop', 0),
      (0.7, 'slop', 5),
      (0.99, 'ok', 0),
    ]) {
      final cache = VerdictCache();
      await resolveOpenRequests(
        ruleWith(cache).analyze(loadResult).open,
        _FakeProvider(score, label: label),
        cache,
      );
      expect(
        ruleWith(cache).analyze(loadResult).findings,
        hasLength(expected),
        reason: '$label $score',
      );
    }
  });

  test('silent provider leaves candidates open without findings', () async {
    final cache = VerdictCache();
    final open = ruleWith(cache).analyze(loadResult).open;
    expect(await resolveOpenRequests(open, _SilentProvider(), cache), 0);
    expect(ruleWith(cache).analyze(loadResult).open, hasLength(5));
  });

  test('fingerprints are position-robust and distinct', () async {
    final cache = VerdictCache();
    await resolveOpenRequests(
      ruleWith(cache).analyze(loadResult).open,
      _FakeProvider(0.9),
      cache,
    );
    final findings = ruleWith(cache).analyze(loadResult).findings;
    expect(findings.map((f) => f.fingerprint).toSet(), hasLength(5));
    expect(findings.every((f) => f.fingerprint.length == 16), isTrue);

    // Same code shifted down by blank lines/comments outside the member:
    // verdict (keyed by code) still hits, fingerprint unchanged.
    final file = File(p.join(fixturePath, 'lib', 'candidates.dart'));
    final original = file.readAsStringSync();
    addTearDown(() => file.writeAsStringSync(original));
    file.writeAsStringSync('// header\n\n\n$original');
    final shifted = await const ProjectLoader().load(fixturePath);
    final again = ruleWith(cache).analyze(shifted).findings;
    expect(
      again.map((f) => f.fingerprint).toSet(),
      findings.map((f) => f.fingerprint).toSet(),
    );
    expect(again.first.line, isNot(findings.first.line));
  });

  test('repeated name: fingerprint does not depend on other verdicts', () {
    final open = ruleWith(VerdictCache()).analyze(loadResult).open;
    final pads = open.where((r) => r.code.contains('firstPad')).toList();
    expect(pads, hasLength(2));
    final slop = Verdict(score: 0.9, label: 'slop');

    String secondFingerprint(Verdict firstVerdict) {
      final cache = VerdictCache()
        ..put(pads.first.code, firstVerdict)
        ..put(pads.last.code, slop);
      final findings = ruleWith(cache)
          .analyze(loadResult)
          .findings
          .where((f) => f.message.contains('firstPad'))
          .toList();
      return findings.last.fingerprint;
    }

    expect(
      secondFingerprint(Verdict(score: 0.1, label: 'ok')),
      secondFingerprint(slop),
    );
  });
}
