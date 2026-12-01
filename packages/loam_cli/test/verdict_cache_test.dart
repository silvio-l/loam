import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:loam/src/llm/slop_prompt.dart';
import 'package:loam/src/llm/verdict.dart';
import 'package:loam/src/llm/verdict_cache.dart';
import 'package:test/test.dart';

void main() {
  test('slopPrompt is pinned: text change requires a version bump', () {
    final hash = sha256.convert(utf8.encode(slopPrompt)).toString();
    expect(
      hash,
      '642cfc2bc6bbc05020d593c3fba17bc1b967da31970351f13b746edd4bca6fc1',
    );
    expect(slopPromptVersion, 'prompt@1');
  });

  group('Verdict', () {
    test('rejects invalid values instead of guessing', () {
      expect(
        () => Verdict(score: 1.1, label: 'ok'),
        throwsA(isA<VerdictFormatException>()),
      );
      expect(
        () => Verdict(score: -0.1, label: 'ok'),
        throwsA(isA<VerdictFormatException>()),
      );
      expect(
        () => Verdict(score: double.nan, label: 'ok'),
        throwsA(isA<VerdictFormatException>()),
      );
      expect(
        () => Verdict(score: 0.5, label: 'maybe'),
        throwsA(isA<VerdictFormatException>()),
      );
      expect(
        () => Verdict.fromJson({'score': '0.5', 'label': 'ok'}),
        throwsA(isA<VerdictFormatException>()),
      );
      expect(Verdict.fromJson({'score': 1, 'label': 'slop'}).score, 1.0);
    });
  });

  group('VerdictCache', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('verdicts'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('same code and prompt version hit with identical verdict', () {
      final v = Verdict(score: 0.9, label: 'slop');
      VerdictCache().put('void a() {}', v);
      final c = VerdictCache()..put('void a() {}', v);
      c.save(dir.path);
      final loaded = VerdictCache.load(dir.path);
      expect(loaded.lookup('void a() {}'), v);
      // whitespace-only differences are normalised away
      expect(loaded.lookup('void a() {}  \r\n'), v);
    });

    test('changed code or other prompt version is a miss', () {
      final c = VerdictCache()
        ..put('void a() {}', Verdict(score: 0.1, label: 'ok'));
      c.save(dir.path);
      expect(VerdictCache.load(dir.path).lookup('void b() {}'), isNull);
      final other = VerdictCache.load(dir.path, promptVersion: 'prompt@2');
      expect(other.lookup('void a() {}'), isNull);
      expect(other.length, 1); // kept, but not a hit
    });

    test('output is deterministic regardless of insertion order', () {
      final a = VerdictCache()
        ..put('x', Verdict(score: 0.2, label: 'ok'))
        ..put('y', Verdict(score: 0.8, label: 'slop'));
      final b = VerdictCache()
        ..put('y', Verdict(score: 0.8, label: 'slop'))
        ..put('x', Verdict(score: 0.2, label: 'ok'));
      expect(a.toJsonString(), b.toJsonString());
    });

    test('missing file gives empty cache, corrupt file throws', () {
      expect(VerdictCache.load(dir.path).length, 0);
      Directory('${dir.path}/.loam').createSync();
      File('${dir.path}/.loam/verdicts.json').writeAsStringSync('{nope');
      expect(
        () => VerdictCache.load(dir.path),
        throwsA(isA<VerdictFormatException>()),
      );
    });
  });
}
