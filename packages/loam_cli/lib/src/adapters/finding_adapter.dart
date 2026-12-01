import '../model/finding.dart';

/// A source of findings that joins loam's own rules in one run: the SDK
/// analyzer, or an external tool's SARIF file configured under `sources:` in
/// `loam.yaml`.
///
/// The contract is deliberately narrow — findings in, nothing else: no
/// start/stop hooks, no state between runs, no access to the loaded project.
/// The runner collects every source after loam's own rules, filters the
/// result through the `ignore:` globs and merges it with
/// [mergeAdapterFindings]. Reporters, baseline and gate see plain [Finding]s
/// whose [Finding.origin] names the source.
abstract interface class FindingAdapter {
  /// The source's name; equals the [Finding.origin] name of its findings.
  String get name;

  /// Returns this source's findings for [projectRoot] (project-relative POSIX
  /// paths, origin [name]).
  ///
  /// Never throws. When the source cannot deliver a complete list (a missing
  /// tool or file, broken output) it calls [onSkipped] with a human-readable
  /// sentence that names the fix and returns what it has (usually nothing).
  Future<List<Finding>> collect(
    String projectRoot, {
    required void Function(String message) onSkipped,
  });

  /// The loam rule IDs that already report what this source's [ruleId]
  /// reports. A finding of this source is dropped when one of them reports the
  /// same file and line. Empty for sources without a known overlap.
  Set<String> overlappingLoamRules(String ruleId);
}

/// The findings one [FindingAdapter] delivered in a run.
typedef AdapterFindings = ({FindingAdapter source, List<Finding> findings});

/// Merges the findings of [sources] into loam's own [loam] findings.
///
/// Dedup and priority, in this order:
/// - loam's own findings always stay;
/// - then the sources in the given order (the runner passes the analyzer
///   first, then the `sources:` entries in `loam.yaml` order);
/// - a finding whose location key (file + line + rule ID) is already present
///   is dropped, so the earlier entry wins a collision;
/// - a source finding is also dropped when a loam rule from
///   [FindingAdapter.overlappingLoamRules] reports the same file and line.
///
/// The result is not sorted; the caller sorts.
List<Finding> mergeAdapterFindings(
  List<Finding> loam,
  List<AdapterFindings> sources,
) {
  final seen = <String>{for (final f in loam) _locationKey(f)};
  final loamAt = <String, Set<String>>{};
  for (final f in loam) {
    loamAt.putIfAbsent('${f.filePath}:${f.line}', () => {}).add(f.ruleId);
  }
  final merged = [...loam];
  for (final (:source, :findings) in sources) {
    for (final f in findings) {
      if (!seen.add(_locationKey(f))) continue;
      final overlapping = source.overlappingLoamRules(f.ruleId);
      final present = loamAt['${f.filePath}:${f.line}'];
      if (present != null && overlapping.any(present.contains)) continue;
      merged.add(f);
    }
  }
  return merged;
}

String _locationKey(Finding f) => '${f.filePath}:${f.line}:${f.ruleId}';
