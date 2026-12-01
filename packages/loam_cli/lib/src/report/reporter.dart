import 'package:path/path.dart' as p;

import '../baseline/baseline_diff.dart';
import '../model/finding.dart';
import '../recommendation/recommendation_engine.dart';
import '../suppression/suppression_audit.dart';

/// Coarse scope statistics for one analysis run.
///
/// Answers "did the scan actually cover the right area, and how big is it?" —
/// the context a reader needs before trusting a finding count (or a clean
/// result). Computed by the `AnalysisRunner` from the loaded project; rendered
/// by every reporter in a format that fits the medium.
class ScanStats {
  /// Creates a [ScanStats].
  const ScanStats({
    required this.filesAnalyzed,
    required this.libFilesAnalyzed,
    required this.linesAnalyzed,
    required this.rulesRun,
  });

  /// Total first-party Dart files the analyzer resolved for this run.
  final int filesAnalyzed;

  /// How many of [filesAnalyzed] live under the package's `lib/` directory —
  /// the subset the structural rules (e.g. `complexity-hotspots`) measure.
  final int libFilesAnalyzed;

  /// Total source lines across all [filesAnalyzed] files.
  final int linesAnalyzed;

  /// The rule IDs that actually ran this scan (post-config), sorted. Lets a
  /// reader confirm every expected rule executed — not just the one that fired.
  final List<String> rulesRun;
}

/// The immutable value object that every [Reporter] receives.
///
/// Bundles all information any renderer might need so the [Reporter]
/// interface stays stable as new formats (sarif/json/markdown/html) are
/// added in later sprints.
///
/// [findings] are already deterministically sorted by the [AnalysisRunner]
/// (filePath → line → fingerprint), so reporters must preserve that order.
///
/// [isTty] is injected by the calling command (which reads `stdout.hasTerminal`)
/// rather than read directly in the reporter, keeping the reporter unit-testable
/// and side-effect-free (pure renderer, ADR 0001).
class ReportPayload {
  /// Creates a [ReportPayload].
  const ReportPayload({
    required this.findings,
    required this.projectRoot,
    required this.rulesetVersion,
    required this.toolVersion,
    required this.isTty,
    this.suppressedCount = 0,
    this.suppressionAudit = const SuppressionAudit.empty(),
    this.stats,
    this.sourceDirs,
    this.recommendations = const [],
    this.maxFindings,
    this.baselineDiff,
    this.llmOpenRequests,
    this.llmRequestsFile,
  });

  /// Number of open LLM verdict requests (`loam slop --llm`), or `null` when
  /// the LLM layer was not requested. Only the JSON report surfaces it.
  final int? llmOpenRequests;

  /// Project-relative path of the written request file, or `null` when none
  /// was written (no open requests, or the LLM layer was not requested).
  final String? llmRequestsFile;

  /// All findings from the current run, pre-sorted by the [AnalysisRunner].
  final List<Finding> findings;

  /// How many findings the active rules produced but suppression removed
  /// (`// loam-ignore:` directives and `loam.yaml` globs combined).
  ///
  /// Defaults to `0`. Reporters surface this so a `0 findings — clean` result
  /// is never mistaken for "nothing to look at" when findings were in fact
  /// knowingly suppressed — the difference an agent (or human) needs to
  /// reconcile a clean `scan` against a `health` hotspot table.
  final int suppressedCount;

  /// Suppressions per rule and warnings about unused, expired or malformed
  /// `// loam-ignore:` directives. Warnings only — they never change the exit
  /// code. Defaults to empty.
  final SuppressionAudit suppressionAudit;

  /// Coarse scope statistics for this run (files/lines analysed, rules run),
  /// or `null` when the caller did not compute them (e.g. `gate`/`baseline`,
  /// where scope context is not part of the contract). Reporters render it
  /// only when present.
  final ScanStats? stats;

  /// Absolute path to the project root (used for relative SARIF URIs etc.).
  final String projectRoot;

  /// Content-addressed version string for the active rule set
  /// (e.g. `ruleset@abc12345`). Feeds reproducibility metadata.
  final String rulesetVersion;

  /// Tool version (mirrors pubspec.yaml via `loamVersion`). Feeds SARIF block.
  final String toolVersion;

  /// Whether the output sink is a terminal (true) or a pipe/file (false).
  ///
  /// The calling command reads `stdout.hasTerminal` and passes the value here,
  /// so reporters never touch I/O directly (pure renderer, ADR 0001).
  final bool isTty;

  /// The source directories configured for this scan (e.g. `['lib', 'bin']`),
  /// or `null` when the caller did not supply them (e.g. `gate`/`baseline`
  /// without a config in scope).
  ///
  /// Reporters surface this in the identity header so the scan scope is visible.
  /// Invariant 5: structured formats (json/sarif/markdown) emit only the
  /// directory names — never an absolute path.
  final List<String>? sourceDirs;

  /// Curated, deduplicated preventive recommendations for the rule classes
  /// that fired in [findings] — one per distinct `ruleId`, produced by
  /// [RecommendationEngine.recommend] (see `recommendation_engine.dart`,
  /// issue 04). Defaults to `const []`.
  ///
  /// Reporters render this as an additional block/section, addressed to the
  /// AI agent consuming the report, on top of the individual [findings] —
  /// never in place of them. Empty when [findings] is empty, so a clean run
  /// never shows a hollow recommendations block.
  final List<Recommendation> recommendations;

  /// Cap on the findings listed by size-bounded formats (`agent`), or `null`
  /// for the format's own default. `0` means unlimited. Formats that always
  /// list everything (`human`, `json`, `sarif`, `markdown`, `html`) ignore it.
  final int? maxFindings;

  /// Baseline comparison for this run, or `null` when none was made (every
  /// command except `gate` in ratchet mode). The SARIF reporter turns it into
  /// `baselineState` (`new` / `unchanged` / `absent`) so code-scanning
  /// systems can tell new findings from frozen ones.
  final BaselineDiff? baselineDiff;
}

/// Pure renderer: converts a [ReportPayload] to a formatted [String].
///
/// Implementations MUST be pure functions:
/// - No I/O (no reading from stdin, no writing to stdout/files).
/// - No threshold/gate/exit-code logic.
/// - Same input always produces the same output (Invariant 5).
///
/// The calling command is responsible for writing the returned string and
/// determining the exit code.
abstract interface class Reporter {
  /// Renders [payload] to a formatted string.
  ///
  /// Pure function — no side effects, no thresholds, no exit logic.
  String render(ReportPayload payload);
}

/// Converts [filePath] to a forward-slash-normalised path relative to
/// [projectRoot], without a leading slash (Windows safety). Shared by every
/// reporter that prints finding locations.
String relativeReportPath(String filePath, String projectRoot) {
  final rel = p.isAbsolute(filePath)
      ? p.relative(filePath, from: projectRoot)
      : filePath;
  final forward = rel.replaceAll(r'\', '/');
  return forward.startsWith('/') ? forward.substring(1) : forward;
}
