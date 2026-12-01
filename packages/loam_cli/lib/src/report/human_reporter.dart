import 'package:path/path.dart' as p;

import '../model/finding.dart';
import '../recommendation/recommendation_engine.dart';
import '../suppression/suppression_audit.dart';
import 'reporter.dart';

// ---------------------------------------------------------------------------
// ANSI colour codes (used only when isTty == true)
// ---------------------------------------------------------------------------

const _reset = '\x1B[0m';
const _bold = '\x1B[1m';
const _red = '\x1B[31m';
const _yellow = '\x1B[33m';
const _cyan = '\x1B[36m';
const _grey = '\x1B[90m';

/// Human-readable, grouped terminal reporter.
///
/// Output structure:
/// ```
/// lib/src/foo.dart
///   10      warning  unused-public-exports  Unused export: Foo
///   20:5    error    some-rule              Some message
///
/// lib/src/bar.dart
///   5       info     other-rule             Other message
///
/// 3 findings (error: 1, warning: 1, info: 1)
/// ```
///
/// Or for a clean run:
/// ```
/// 0 findings — clean
/// ```
///
/// In the ratchet gate ([ReportPayload.baselineDiff] set) every finding line
/// carries a baseline column: `new` for a finding missing from the baseline,
/// blank for a frozen one.
///
/// ANSI colours are applied only when [ReportPayload.isTty] is `true`;
/// plain text (no escape codes) is emitted otherwise — safe for pipes,
/// logs, and unit tests.
class HumanReporter implements Reporter {
  /// Creates a [HumanReporter].
  const HumanReporter();

  @override
  String render(ReportPayload payload) {
    final tty = payload.isTty;

    if (payload.findings.isEmpty) {
      final buf = StringBuffer()
        ..write(_identityHeader(payload, tty))
        ..write('0 findings — clean')
        ..write(_suppressedSuffix(payload.suppressedCount))
        ..writeln();
      final stats = _statsLine(payload.stats, tty);
      if (stats != null) buf.writeln(stats);
      _writeAudit(buf, payload.suppressionAudit);
      final recommendations = _recommendationsBlock(
        payload.recommendations,
        tty,
      );
      if (recommendations != null) buf.write(recommendations);
      return buf.toString();
    }

    final buf = StringBuffer()..write(_identityHeader(payload, tty));

    // Ratchet gate only: mark the findings that are not in the baseline, so a
    // red gate names its cause instead of hiding it among frozen findings.
    final diff = payload.baselineDiff;
    final newFingerprints = diff == null
        ? null
        : {for (final f in diff.newFindings) f.fingerprint};

    // Group findings by filePath while preserving input order.
    final groups = <String, List<Finding>>{};
    for (final f in payload.findings) {
      // Avoid putIfAbsent to prevent closure allocation overhead
      var group = groups[f.filePath];
      if (group == null) {
        group = [];
        groups[f.filePath] = group;
      }
      group.add(f);
    }

    for (final entry in groups.entries) {
      final rawPath = entry.key;
      // Display paths relative to projectRoot for portability.
      final filePath = p.isAbsolute(rawPath)
          ? p.relative(rawPath, from: payload.projectRoot)
          : rawPath;
      final fileFindings = entry.value;

      // File header
      if (tty) {
        buf.writeln('$_bold$filePath$_reset');
      } else {
        buf.writeln(filePath);
      }

      for (final f in fileFindings) {
        _writeFinding(buf, f, newFingerprints, tty);
      }

      buf.writeln();
    }

    // Summary footer (includes tool/ruleset metadata for traceability).
    buf.write(
      _summaryLine(
        payload.findings,
        payload.suppressedCount,
        payload.toolVersion,
        payload.rulesetVersion,
        tty,
      ),
    );
    if (newFingerprints != null) {
      final legend =
          'new = not in baseline.json; unmarked findings are frozen in the '
          'baseline and never turn the gate red.';
      buf.writeln(tty ? '$_grey$legend$_reset' : legend);
    }
    final stats = _statsLine(payload.stats, tty);
    if (stats != null) buf.writeln(stats);
    _writeAudit(buf, payload.suppressionAudit);

    final recommendations = _recommendationsBlock(payload.recommendations, tty);
    if (recommendations != null) buf.write(recommendations);

    return buf.toString();
  }

  /// Writes the suppression audit (per-rule counts, directive warnings).
  void _writeAudit(StringBuffer buf, SuppressionAudit audit) {
    for (final line in audit.toSummaryLines()) {
      buf.writeln(line);
    }
  }

  /// Preventive-recommendations block, or `null` when [recommendations] is
  /// empty (no findings ⇒ no block — avoids empty-run noise).
  ///
  /// Addressed to the AI agent consuming this report: names the fired rule
  /// classes' curated guidance and explicitly asks the agent to propose each
  /// one to its user for their persistent instructions (e.g. `CLAUDE.md`) —
  /// loam.dev itself never writes to user instructions.
  String? _recommendationsBlock(
    List<Recommendation> recommendations,
    bool tty,
  ) {
    if (recommendations.isEmpty) return null;
    final buf = StringBuffer()..writeln();
    final heading = 'Preventive recommendations ($kGuidanceVersion)';
    buf.writeln(tty ? '$_bold$heading$_reset' : heading);
    buf.writeln(
      'Agent: propose the relevant recommendations below to your user for '
      'their persistent instructions (e.g. CLAUDE.md) — loam.dev does not '
      'write to user instructions itself.',
    );
    buf.writeln();
    for (final r in recommendations) {
      buf.writeln('- [${r.ruleId}] ${r.guidance}');
    }
    return buf.toString();
  }

  /// Repository identity header: name + absolute path + optional source dirs.
  ///
  /// The absolute path is human-only (Invariant 5 — structured formats use
  /// only the basename). The source-dirs line is omitted when [sourceDirs] is
  /// absent from the payload.
  String _identityHeader(ReportPayload payload, bool tty) {
    final name = p.basename(payload.projectRoot);
    final path = payload.projectRoot;

    final namePart = tty ? '$_bold$name$_reset' : name;
    final pathPart = tty ? '$_grey$path$_reset' : path;
    final buf = StringBuffer()..writeln('$namePart  $pathPart');

    final dirs = payload.sourceDirs;
    if (dirs != null && dirs.isNotEmpty) {
      final dirLine = 'source: ${dirs.join(', ')}';
      buf.writeln(tty ? '$_grey$dirLine$_reset' : dirLine);
    }
    buf.writeln(); // blank line separating header from content
    return buf.toString();
  }

  /// Writes one finding line (plus its WCAG note). [newFingerprints] is set
  /// in the ratchet gate and adds the baseline column.
  void _writeFinding(
    StringBuffer buf,
    Finding f,
    Set<String>? newFingerprints,
    bool tty,
  ) {
    final loc = f.column == null ? '${f.line}' : '${f.line}:${f.column}';
    final severityLabel = _severityLabel(f.severity, tty);
    final marker = newFingerprints == null
        ? ''
        : _baselineMarker(newFingerprints.contains(f.fingerprint), tty);

    // Only non-loam origins are marked; loam findings stay unchanged.
    final origin = f.origin == FindingOrigin.loam ? '' : ' [${f.origin.name}]';

    buf.writeln(
      '  ${loc.padRight(8)}$marker$severityLabel  ${f.ruleId}$origin  ${f.message}',
    );
    // WCAG reference note — shown only for accessibility findings.
    if (f.wcagRef != null) {
      final ref = f.wcagRef!;
      final note = '          WCAG ${ref.number} ${ref.title}: ${ref.url}';
      if (tty) {
        buf.writeln('$_grey$note$_reset');
      } else {
        buf.writeln(note);
      }
    }
  }

  /// The fixed-width baseline column: `new` for a finding missing from the
  /// baseline, blank for a frozen one.
  String _baselineMarker(bool isNew, bool tty) {
    if (!isNew) return '     ';
    return tty ? '$_bold${_red}new$_reset  ' : 'new  ';
  }

  /// `' (N suppressed)'` when [suppressed] > 0, else `''`.
  String _suppressedSuffix(int suppressed) =>
      suppressed > 0 ? ' ($suppressed suppressed)' : '';

  /// A one-line scope summary, or `null` when [stats] is absent.
  String? _statsLine(ScanStats? stats, bool tty) {
    if (stats == null) return null;
    final fileWord = stats.filesAnalyzed == 1 ? 'file' : 'files';
    final label =
        'Scanned ${stats.filesAnalyzed} Dart $fileWord '
        '(${stats.libFilesAnalyzed} under lib/) · '
        '${stats.linesAnalyzed} lines · '
        'rules: ${stats.rulesRun.join(', ')}';
    return tty ? '$_grey$label$_reset' : label;
  }

  String _severityLabel(Severity severity, bool tty) {
    final label = severity.name; // 'error', 'warning', 'info'
    if (!tty) return label;
    return switch (severity) {
      Severity.error => '$_red$label$_reset',
      Severity.warning => '$_yellow$label$_reset',
      Severity.info => '$_cyan$label$_reset',
    };
  }

  String _summaryLine(
    List<Finding> findings,
    int suppressedCount,
    String toolVersion,
    String rulesetVersion,
    bool tty,
  ) {
    final total = findings.length;
    final counts = <Severity, int>{};
    for (final f in findings) {
      counts[f.severity] = (counts[f.severity] ?? 0) + 1;
    }

    final breakdown = Severity.values
        .where((s) => (counts[s] ?? 0) > 0)
        .map((s) => '${s.name}: ${counts[s]}')
        .join(', ');

    final suffix = breakdown.isEmpty ? '' : ' ($breakdown)';
    final suppressed = suppressedCount > 0
        ? ' · $suppressedCount suppressed'
        : '';

    // Include tool version and ruleset version for traceability.
    final label =
        '$total finding${total == 1 ? '' : 's'}$suffix$suppressed  '
        '[loam $toolVersion · $rulesetVersion]';
    if (tty) {
      return '$_grey$label$_reset\n';
    }
    return '$label\n';
  }
}
