import 'package:loam/src/adapters/finding_adapter.dart';
import 'package:loam/src/model/finding.dart';
import 'package:test/test.dart';

/// Dedup and priority of [mergeAdapterFindings]: loam first, then the sources
/// in the given order; the location key is file + line + rule ID.

final class _Source implements FindingAdapter {
  _Source(this.name, {this.overlaps = const {}});

  @override
  final String name;
  final Map<String, Set<String>> overlaps;

  @override
  Future<List<Finding>> collect(
    String projectRoot, {
    required void Function(String message) onSkipped,
  }) async => const [];

  @override
  Set<String> overlappingLoamRules(String ruleId) => overlaps[ruleId] ?? {};
}

Finding _f(String ruleId, int line, String origin) => Finding(
  ruleId: ruleId,
  severity: Severity.warning,
  filePath: 'lib/a.dart',
  line: line,
  message: '$origin $ruleId',
  fingerprint: '$origin-$ruleId-$line',
  origin: origin == 'loam' ? FindingOrigin.loam : FindingOrigin.source(origin),
);

void main() {
  test('loam wins a collision, then the earlier source', () {
    final merged = mergeAdapterFindings(
      [_f('x', 1, 'loam')],
      [
        (
          source: _Source('first'),
          findings: [_f('x', 1, 'first'), _f('y', 2, 'first')],
        ),
        (
          source: _Source('second'),
          findings: [_f('y', 2, 'second'), _f('z', 3, 'second')],
        ),
      ],
    );
    expect(merged.map((f) => '${f.origin.name}:${f.ruleId}'), [
      'loam:x',
      'first:y',
      'second:z',
    ]);
  });

  test('the same key twice in one source stays once; other lines stay', () {
    final merged = mergeAdapterFindings(const [], [
      (
        source: _Source('s'),
        findings: [_f('s/r', 1, 's'), _f('s/r', 1, 's'), _f('s/r', 2, 's')],
      ),
    ]);
    expect(merged.map((f) => f.line), [1, 2]);
  });

  test(
    'an overlapping loam rule on the same line drops the source finding',
    () {
      final source = _Source(
        's',
        overlaps: {
          's/catch': {'slop-empty-catch'},
        },
      );
      final merged = mergeAdapterFindings(
        [_f('slop-empty-catch', 5, 'loam')],
        [
          (
            source: source,
            findings: [_f('s/catch', 5, 's'), _f('s/catch', 6, 's')],
          ),
        ],
      );
      expect(merged.map((f) => '${f.ruleId}@${f.line}'), [
        'slop-empty-catch@5',
        's/catch@6',
      ]);
    },
  );
}
