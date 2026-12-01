import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../config/loam_config.dart';
import '../llm/llm_provider.dart';
import '../llm/slop_prompt.dart';
import '../llm/verdict.dart';
import '../llm/verdict_cache.dart';
import '../loader/project_loader.dart';
import '../model/anchor.dart';
import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/project_path.dart';
import 'generated_file.dart';
import 'rule.dart';

/// Minimum number of source lines a function/method body must span to be
/// judged by the LLM (fixed, so the candidate set is reproducible).
const int kLlmSlopMinBodyLines = 6;

/// A cached verdict only becomes a finding at or above this score …
const double kLlmSlopThreshold = 0.7;

/// … and only with this label.
const String kLlmSlopLabel = 'slop';

/// Result of an [LlmSlopRule] pass: the [findings] backed by cached verdicts
/// and the [open] requests for candidates that have no verdict yet.
class LlmSlopOutcome {
  /// Creates an outcome.
  const LlmSlopOutcome({
    required this.findings,
    required this.open,
    this.pendingFingerprints = const {},
  });

  /// Findings from cached verdicts at or above the threshold.
  final List<Finding> findings;

  /// Requests for candidates without a cached verdict (in source order).
  final List<VerdictRequest> open;

  /// Fingerprints a finding of an [open] candidate would carry. Its verdict
  /// is undecided, so a baseline entry with such a fingerprint is neither
  /// fixed nor stale.
  final Set<String> pendingFingerprints;
}

/// Judges large functions/methods through cached LLM verdicts.
///
/// Rule ID: `llm-slop`
///
/// Candidates are chosen semantically on the parsed tree: top-level
/// functions, methods, getters and setters whose body spans at least
/// [kLlmSlopMinBodyLines] lines, in source directories and outside generated
/// files. Each candidate is looked up in the [VerdictCache]; a finding exists
/// **only** for a cached verdict with `label == slop` and
/// `score >= kLlmSlopThreshold` — never from raw provider output (Invariant
/// 2). A candidate without verdict is reported through
/// [LlmSlopOutcome.open] instead of a finding (ADR-0009). The rule never
/// calls a provider; same code + same cache ⇒ identical result (Invariant 5).
///
/// **Semantic anchor:** `Owner.member:llm-slop` (getters `get m`, setters
/// `set m`), plus `:n` for the n-th candidate with a repeated name —
/// independent of line numbers and of other candidates' verdicts.
///
/// **Finding contract:** `severity`: [Severity.warning], `kind`: `'llm-slop'`.
///
/// **Suppression:** `// loam-ignore: llm-slop – <reason>`.
class LlmSlopRule implements FileRule {
  /// The stable rule ID.
  static const String ruleIdStatic = 'llm-slop';

  /// Creates the rule over [cache], rooted at [projectRoot].
  const LlmSlopRule({
    required this.projectRoot,
    required this.cache,
    this.sourceDirs = kDefaultSourceDirs,
  });

  /// Absolute path of the analysed project.
  final String projectRoot;

  /// Verdicts consulted for every candidate.
  final VerdictCache cache;

  /// Top-level directories that count as production code.
  final List<String> sourceDirs;

  @override
  String get ruleId => ruleIdStatic;

  @override
  RuleCategory get category => RuleCategory.slop;

  @override
  List<Finding> run(ProjectLoadResult result) => runPerFile(this, result);

  @override
  List<Finding> runFile(LoadedFile file) => inspectFile(file).findings;

  /// Findings and open requests for the whole project.
  LlmSlopOutcome analyze(ProjectLoadResult result) {
    final findings = <Finding>[];
    final open = <VerdictRequest>[];
    final pending = <String>{};
    for (final file in result.resolved) {
      final outcome = inspectFile(file);
      findings.addAll(outcome.findings);
      open.addAll(outcome.open);
      pending.addAll(outcome.pendingFingerprints);
    }
    return LlmSlopOutcome(
      findings: findings,
      open: open,
      pendingFingerprints: pending,
    );
  }

  /// Findings and open requests for one [file].
  LlmSlopOutcome inspectFile(LoadedFile file) {
    if (isGeneratedDartFile(file.path)) {
      return const LlmSlopOutcome(findings: [], open: []);
    }
    final relativePath = projectRelativePosixPath(file.path, projectRoot);
    final firstSegment = relativePath.split('/').first;
    if (!relativePath.contains('/') || !sourceDirs.contains(firstSegment)) {
      return const LlmSlopOutcome(findings: [], open: []);
    }
    final unit = file.parsed.unit;
    final findings = <Finding>[];
    final open = <VerdictRequest>[];
    final pending = <String>{};
    unit.accept(
      _CandidateVisitor(
        content: file.parsed.content,
        relativePath: relativePath,
        ruleId: ruleId,
        cache: cache,
        findings: findings,
        open: open,
        pending: pending,
        lineOf: (offset) => unit.lineInfo.getLocation(offset),
      ),
    );
    return LlmSlopOutcome(
      findings: findings,
      open: open,
      pendingFingerprints: pending,
    );
  }
}

/// Whether [verdict] is strong enough to become a finding.
bool isSlopVerdict(Verdict verdict) =>
    verdict.label == kLlmSlopLabel && verdict.score >= kLlmSlopThreshold;

class _CandidateVisitor extends RecursiveAstVisitor<void> {
  _CandidateVisitor({
    required this.content,
    required this.relativePath,
    required this.ruleId,
    required this.cache,
    required this.findings,
    required this.open,
    required this.pending,
    required this.lineOf,
  });

  final String content;
  final String relativePath;
  final String ruleId;
  final VerdictCache cache;
  final List<Finding> findings;
  final List<VerdictRequest> open;
  final Set<String> pending;
  final CharacterLocation Function(int offset) lineOf;
  final Map<String, int> _occurrences = {};

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _check(
      node: node,
      body: node.body,
      name: node.name,
      prefix: node.isGetter
          ? 'get '
          : node.isSetter
          ? 'set '
          : '',
      owner: ownerTypeName(node),
    );
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is CompilationUnit) {
      _check(
        node: node,
        body: node.functionExpression.body,
        name: node.name,
        prefix: node.isGetter
            ? 'get '
            : node.isSetter
            ? 'set '
            : '',
        owner: '',
      );
    }
    super.visitFunctionDeclaration(node);
  }

  void _check({
    required AstNode node,
    required FunctionBody body,
    required Token name,
    required String prefix,
    required String owner,
  }) {
    if (body is EmptyFunctionBody) return;
    final start = lineOf(body.offset).lineNumber;
    final end = lineOf(body.end).lineNumber;
    if (end - start + 1 < kLlmSlopMinBodyLines) return;

    // The repeat index counts every candidate, so a finding's fingerprint
    // does not depend on the verdicts of earlier same-named members.
    final member = '$prefix${name.lexeme}';
    final qualified = owner.isEmpty ? member : '$owner.$member';
    final key = '$qualified:llm-slop';
    final idx = _occurrences[key] ?? 0;
    _occurrences[key] = idx + 1;

    final fingerprint = computeFingerprint(
      ruleId: ruleId,
      relativePath: relativePath,
      semanticAnchor: idx == 0 ? key : '$key:$idx',
    );
    final code = content.substring(node.offset, node.end);
    final verdict = cache.lookup(code);
    if (verdict == null) {
      pending.add(fingerprint);
      open.add(
        VerdictRequest(
          key: verdictKey(code, cache.promptVersion),
          prompt: slopPrompt,
          code: code,
        ),
      );
      return;
    }
    if (!isSlopVerdict(verdict)) return;

    final location = lineOf(name.offset);
    findings.add(
      Finding(
        ruleId: ruleId,
        severity: Severity.warning,
        filePath: relativePath,
        line: location.lineNumber,
        column: location.columnNumber,
        message:
            '`$qualified` was judged as likely AI slop '
            '(score ${verdict.score}).',
        fingerprint: fingerprint,
        kind: 'llm-slop',
        remedy:
            'Rewrite or remove the code so it serves a concrete purpose, or '
            'suppress with `// loam-ignore: llm-slop – <reason>`.',
      ),
    );
  }
}

/// Asks [provider] for the verdicts of [open] requests and stores the answers
/// in [cache]. Returns the number of verdicts stored. Calls the provider
/// only when there is something open, and stores only answers to requests
/// that were actually asked.
Future<int> resolveOpenRequests(
  List<VerdictRequest> open,
  LlmProvider provider,
  VerdictCache cache,
) async {
  if (open.isEmpty) return 0;
  final unique = {for (final r in open) r.key: r};
  final answers = await provider.judge(unique.values.toList());
  var stored = 0;
  for (final r in unique.values) {
    final v = answers[r.key];
    if (v == null) continue;
    cache.put(r.code, v);
    stored++;
  }
  return stored;
}
