/// Where a `Finding` comes from (internal-notes, term "origin").
///
/// Keeps sources distinguishable in every report without branching the
/// pipeline. It is deliberately NOT part of the fingerprint, so baselines
/// stay valid regardless of origin.
///
/// A value, not an enum: besides [loam] and [analyzer], every external source
/// configured under `sources:` in `loam.yaml` is its own origin, named after
/// the source ([FindingOrigin.source]). Reporters print [name] and need no
/// change for a new source.
final class FindingOrigin {
  const FindingOrigin._(this.name);

  /// The origin of findings from the external source called [name] (a
  /// `sources:` entry in `loam.yaml`). The config loader keeps [name] unique
  /// and distinct from `loam` and `analyzer`.
  const FindingOrigin.source(this.name);

  /// Produced by one of loam's own rules (the default).
  static const loam = FindingOrigin._('loam');

  /// Forwarded from the SDK analyzer.
  static const analyzer = FindingOrigin._('analyzer');

  /// The name reporters print (`loam`, `analyzer` or the source's name).
  final String name;

  @override
  bool operator ==(Object other) =>
      other is FindingOrigin && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => name;
}
