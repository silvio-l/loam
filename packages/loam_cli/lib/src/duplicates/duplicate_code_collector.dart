import 'dart:convert';
import 'dart:math' as math;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../config/loam_config.dart' show kDefaultSourceDirs;
import '../loader/project_loader.dart';
import '../rules/generated_file.dart';
import 'boilerplate_matcher.dart';
import 'duplicate_cluster.dart';
import 'information_content.dart';

export 'duplicate_cluster.dart';

/// Detects duplicated code blocks across a Dart project using normalised
/// token sequences and Rabin-Karp rolling hashing.
///
/// The collector is the **single seam** shared by the future `code-duplicates`
/// rule. It mirrors the [FunctionComplexityCollector] pattern: an injectable,
/// `const`-constructible component that accepts a [ProjectLoadResult] and
/// returns a sorted list of [DuplicateCluster]s.
///
/// **What is detected:**
/// - **Type-1 clones** — exact duplicates (whitespace / comment independent,
///   because the analysis is AST-based).
/// - **Type-2 clones** — structurally identical blocks where identifier names
///   and/or literal values differ. Consistent (alpha) renaming assigns each
///   *distinct* identifier within a block a stable fragment-local slot index
///   (`ID#0`, `ID#1`, …) and does the same for literals (`LIT#0`, `LIT#1`, …).
///   Two blocks match only if they share the same repetition pattern of slots —
///   genuine renames produce the same pattern; parallel boilerplate with
///   different leaf-value repetitions does not.
///
/// **What is NOT detected:**
/// - **Type-3 clones** — blocks with inserted/deleted lines. Out of scope for
///   this sprint; too FP-prone for a deterministic default-on rule (PRD §Out
///   of Scope).
///
/// **Granularity:**
/// The collector works at the level of **function/method bodies** — each body
/// is treated as an independent sequence of statements. A duplicate is reported
/// when two or more bodies share a normalised token sequence with at least
/// [kMinDuplicateTokens] tokens.
///
/// **Exclusions:**
/// - Generated files (`*.g.dart`, `*.freezed.dart`, `*.mocks.dart`, …) are
///   excluded via [isGeneratedDartFile] — not re-implemented here.
/// - Files that could not be resolved by the [ProjectLoader] are silently
///   skipped; the collector never throws.
///
/// **Determinism (Invariant 5):**
/// The returned list is sorted by the first location's filePath → startLine.
/// Two invocations on equal inputs yield an identical list.
class DuplicateCodeCollector {
  /// Creates a [DuplicateCodeCollector].
  const DuplicateCodeCollector();

  /// Collects duplicate code clusters from [result].
  ///
  /// [projectRoot] is the absolute path of the analysed package root, used to
  /// compute POSIX-relative [DuplicateLocation.filePath] values.
  ///
  /// [sourceDirs] are the top-level directories treated as production source
  /// (default [kDefaultSourceDirs] = `lib`, `bin`). A file is scanned only when
  /// its top-level directory (relative to [projectRoot]) is in this list — so
  /// `test/`, `tool/` and `example/` duplicates are excluded by default, exactly
  /// like `complexity-hotspots`. Widen it via `source_dirs` in `loam.yaml`.
  ///
  /// [boilerplate] decides which methods are skipped as intentional boilerplate
  /// (`copyWith`, `==`, `hashCode`, `fromJson`, …); the collector itself skips
  /// nothing by default, the `code-duplicates` rule passes the configured one.
  ///
  /// Never throws. Returns an empty list when [result.resolved] is empty or
  /// when no blocks with ≥ [kMinDuplicateTokens] tokens are duplicated.
  List<DuplicateCluster> collect(
    ProjectLoadResult result,
    String projectRoot, {
    List<String> sourceDirs = kDefaultSourceDirs,
    BoilerplateMatcher boilerplate = const BoilerplateMatcher.disabled(),
  }) {
    // Step 1: extract normalised token sequences from every resolvable,
    // non-generated source file (within sourceDirs).
    final blocks = <_Block>[];

    for (final file in result.resolved) {
      if (isGeneratedDartFile(file.path)) continue;
      if (!_isUnderSourceDir(file.path, projectRoot, sourceDirs)) continue;

      final relPath = _toRelativePosix(file.path, projectRoot);
      final lineInfo = file.result.lineInfo;

      // Visit the compilation unit's AST to collect all function bodies.
      final visitor = _BodyCollector(
        projectRoot: projectRoot,
        relPath: relPath,
        lineInfo: lineInfo,
        boilerplate: boilerplate,
      );
      file.result.unit.accept(visitor);
      blocks.addAll(visitor.blocks);
    }

    // Step 2: group blocks by their normalised token sequence (exact match
    // covers Type-1 and Type-2 simultaneously because consistent renaming
    // preserves the repetition pattern of identifier/literal slots).
    //
    // Two pre-filters guard against false positives before clustering:
    //  • kMinDuplicateTokens — short blocks (getters, trivial helpers) excluded.
    //  • kMinDistinctTokenTypes — low-diversity blocks (repetitive fill,
    //    data-initialisation, pure x+x+…+x patterns) excluded.
    final candidates = [
      for (final block in blocks)
        if (block.tokens.length >= kMinDuplicateTokens &&
            block.tokens.toSet().length >= kMinDistinctTokenTypes)
          block,
    ];
    final bySequence = <String, List<_Block>>{};
    for (final block in candidates) {
      final key = block.tokens.join(' ');
      (bySequence[key] ??= []).add(block);
    }

    // Stage 1 of the boilerplate filter: corpus frequencies over every
    // candidate body of this scan.
    final information = InformationModel.fromCorpus(
      candidates.map((b) => b.terms),
    );

    // Step 3: every sequence with ≥ 2 occurrences is a cluster.
    final clusters = <DuplicateCluster>[];
    for (final entry in bySequence.entries) {
      final group = entry.value;
      if (group.length < 2) continue;

      // Stage 2: a cluster counts by its most informative occurrence, so it
      // is only dropped when every copy is Flutter framework boilerplate.
      if (boilerplate.enabled &&
          group.map((b) => information.domainShare(b.terms)).reduce(math.max) <
              kMinDomainInformationShare) {
        continue;
      }

      // Sort locations lexicographically (filePath → startLine) for
      // determinism (Invariant 5) and stable fingerprint anchor.
      final locations =
          group
              .map(
                (b) => DuplicateLocation(
                  filePath: b.relPath,
                  startLine: b.startLine,
                  endLine: b.endLine,
                ),
              )
              .toList()
            ..sort((a, b) {
              final pathCmp = a.filePath.compareTo(b.filePath);
              if (pathCmp != 0) return pathCmp;
              return a.startLine.compareTo(b.startLine);
            });

      clusters.add(
        DuplicateCluster(
          locations: locations,
          tokenCount: group.first.tokens.length,
          // The grouping key is the normalised sequence itself; hashing it
          // gives a position-free identity for the clone content.
          sequenceHash: sha256.convert(utf8.encode(entry.key)).toString(),
        ),
      );
    }

    // Sort clusters by their anchor location (first element, already the
    // lexicographically smallest after the inner sort above).
    clusters.sort((a, b) {
      final first = a.locations.first;
      final second = b.locations.first;
      final pathCmp = first.filePath.compareTo(second.filePath);
      if (pathCmp != 0) return pathCmp;
      return first.startLine.compareTo(second.startLine);
    });

    return clusters;
  }

  /// Returns a POSIX path relative to [projectRoot].
  static String _toRelativePosix(String absolutePath, String projectRoot) {
    final rel = p.relative(absolutePath, from: projectRoot);
    return rel.replaceAll(r'\', '/');
  }

  /// Whether [filePath]'s top-level directory (relative to [projectRoot]) is
  /// one of [sourceDirs]. A file directly at the root, or outside it, is not.
  /// Mirrors `FunctionComplexityCollector` so both structural rules share the
  /// same `source_dirs` scoping semantics.
  static bool _isUnderSourceDir(
    String filePath,
    String projectRoot,
    List<String> sourceDirs,
  ) {
    final segments = p.split(p.relative(filePath, from: projectRoot));
    return segments.length > 1 && sourceDirs.contains(segments.first);
  }
}

// ---------------------------------------------------------------------------
// Internal data holder — not part of the public API.
// ---------------------------------------------------------------------------

/// Holds the normalised token sequence and source location for a single
/// function/method body extracted from the AST.
class _Block {
  _Block({
    required this.relPath,
    required this.startLine,
    required this.endLine,
    required this.tokens,
    required this.terms,
  });

  /// POSIX path relative to the project root.
  final String relPath;

  /// 1-based start line of the body in the source file.
  final int startLine;

  /// 1-based end line of the body in the source file.
  final int endLine;

  /// Normalised token sequence produced by consistent (alpha) renaming.
  ///
  /// Within this block, each distinct identifier name is mapped to a stable
  /// fragment-local slot: first occurrence → `ID#0`, second distinct name →
  /// `ID#1`, and so on. Literals are handled identically (`LIT#0`, `LIT#1`,
  /// …). The same name always maps to the same slot within the same block,
  /// which preserves the repetition pattern. All other tokens (keywords,
  /// punctuation, operators) are kept verbatim as structural skeleton.
  ///
  /// Comments and whitespace are never emitted by the token stream, so they
  /// are implicitly ignored.
  final List<String> tokens;

  /// The raw tokens of the body, classified for the information filter.
  final List<BodyTerm> terms;
}

// ---------------------------------------------------------------------------
// Internal AST visitor — not part of the public API.
// ---------------------------------------------------------------------------

/// Visits a compilation unit and collects one [_Block] per function/method
/// body (FunctionBody node), extracting its normalised token sequence.
///
/// The visitor deliberately operates at the body level so that the granularity
/// matches a meaningful unit of work — matching sub-statement windows (Rabin-
/// Karp line-level) is out of scope for this iteration.
class _BodyCollector extends RecursiveAstVisitor<void> {
  _BodyCollector({
    required this.projectRoot,
    required this.relPath,
    required this.lineInfo,
    required this.boilerplate,
  });

  final String projectRoot;

  final String relPath;

  /// Methods recognised as intentional boilerplate are not collected.
  final BoilerplateMatcher boilerplate;

  /// The analyzer line-info object for offset → line conversion.
  final LineInfo lineInfo;

  /// Collected blocks after visiting the compilation unit.
  final List<_Block> blocks = [];

  // ---- Executable declarations ----

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _collectBody(node.functionExpression.body);
    // Still recurse so nested local functions are collected.
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (!boilerplate.isBoilerplateMethod(node)) _collectBody(node.body);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    if (!boilerplate.isBoilerplateConstructor(node)) _collectBody(node.body);
    super.visitConstructorDeclaration(node);
  }

  // ---- Body extraction ----

  void _collectBody(FunctionBody body) {
    if (body is EmptyFunctionBody) return;

    final tokens = <String>[];
    final terms = <BodyTerm>[];
    _normaliseBody(body, tokens, terms);
    if (tokens.isEmpty) return;

    final startLoc = lineInfo.getLocation(body.offset);
    final endLoc = lineInfo.getLocation(body.end - 1);

    blocks.add(
      _Block(
        relPath: relPath,
        startLine: startLoc.lineNumber,
        endLine: endLoc.lineNumber,
        tokens: tokens,
        terms: terms,
      ),
    );
  }

  /// Produces the normalised token sequence for [body] using consistent
  /// (alpha) renaming.
  ///
  /// Walks the raw token stream anchored inside [body]'s source range.
  /// For each token:
  ///
  /// - **Identifiers**: the first distinct name encountered maps to `ID#0`,
  ///   the next new name to `ID#1`, and so on. Repeated occurrences of the
  ///   same name emit the same slot index. This preserves the repetition
  ///   pattern within the block — genuine Type-2 renames produce identical
  ///   normalised sequences, while parallel boilerplate that reuses different
  ///   identifiers at the same positions does not.
  /// - **Literals**: same slot-based scheme independently (`LIT#0`, `LIT#1`,
  ///   …). The actual literal values are not compared.
  /// - **Keywords, punctuation, operators**: kept verbatim as structural
  ///   skeleton so different AST shapes produce different sequences.
  ///
  /// Comments and whitespace are never emitted by the Dart token stream.
  ///
  /// Alongside, [terms] receives every raw token classified for the
  /// information filter: identifiers resolved to the SDK or another package
  /// are framework vocabulary, all other identifiers domain vocabulary.
  void _normaliseBody(
    FunctionBody body,
    List<String> result,
    List<BodyTerm> terms,
  ) {
    final vocabulary = _VocabularyFinder.find(body);
    final idMap = <String, int>{};
    var idCounter = 0;
    final litMap = <String, int>{};
    var litCounter = 0;

    Token? tok = body.beginToken;
    final endOffset = body.end;

    while (tok != null && tok.offset < endOffset) {
      if (tok.isEof) break;
      if (tok.type == TokenType.IDENTIFIER) {
        // Avoid putIfAbsent to prevent closure allocation overhead in tight loop
        var slot = idMap[tok.lexeme];
        if (slot == null) {
          slot = idCounter++;
          idMap[tok.lexeme] = slot;
        }
        result.add('ID#$slot');
        terms.add(
          BodyTerm(
            tok.lexeme,
            vocabulary.framework.contains(tok.offset)
                ? TermKind.framework
                : vocabulary.sdkType.contains(tok.offset)
                ? TermKind.sdkType
                : vocabulary.local.contains(tok.offset)
                ? TermKind.local
                : TermKind.domain,
          ),
        );
      } else if (_isLiteral(tok.type)) {
        // Avoid putIfAbsent to prevent closure allocation overhead in tight loop
        var slot = litMap[tok.lexeme];
        if (slot == null) {
          slot = litCounter++;
          litMap[tok.lexeme] = slot;
        }
        result.add('LIT#$slot');
        terms.add(BodyTerm(tok.lexeme, TermKind.literal));
      } else {
        // Keywords, punctuation, operators — keep as structural skeleton.
        result.add(tok.lexeme);
        terms.add(BodyTerm(tok.lexeme, TermKind.structure));
      }
      tok = tok.next;
    }
  }

  /// Returns `true` when [type] represents a literal value token.
  static bool _isLiteral(TokenType type) {
    return type == TokenType.INT ||
        type == TokenType.DOUBLE ||
        type == TokenType.STRING ||
        type == TokenType.HEXADECIMAL ||
        type == TokenType.STRING_INTERPOLATION_EXPRESSION ||
        type == TokenType.STRING_INTERPOLATION_IDENTIFIER;
  }
}

/// Collects the offsets of identifiers inside a body that belong to the
/// Flutter framework: the body's framework vocabulary. Element-based, not by
/// name (Invariant 1). An identifier is framework vocabulary when
/// - it resolves to a declaration in `package:flutter` or `dart:ui`
///   (`TextStyle`, `Theme.of`, the `child:` label of a widget), or
/// - it names a variable, parameter or field whose static type is declared
///   there (`context`, a local `colorScheme`, an `AnimationController` field),
///
/// Type names from the Dart SDK (`String`, `Duration`) are collected
/// separately: they weigh like framework vocabulary only in a body that also
/// uses Flutter vocabulary, so pure Dart duplicates are never filtered.
///
/// Other uses of the Dart SDK and of other packages count as domain
/// vocabulary: string, number and collection calls are the language of real
/// logic.
///
/// Separately it collects the offsets of local variables and parameters that
/// are not framework vocabulary: their names are the body's own choice (a
/// Type-2 clone renames them), so they carry no shared information.
class _VocabularyFinder extends RecursiveAstVisitor<void> {
  _VocabularyFinder();

  static _VocabularyFinder find(FunctionBody body) {
    final finder = _VocabularyFinder();
    body.accept(finder);
    finder.local.removeAll(finder.framework);
    finder.sdkType.removeAll(finder.framework);
    return finder;
  }

  /// Offsets of framework identifiers.
  final Set<int> framework = {};

  /// Offsets of Dart SDK type names.
  final Set<int> sdkType = {};

  /// Offsets of local variables and parameters.
  final Set<int> local = {};

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    if (_isFlutterElement(element) ||
        (_isVariableLike(element) && _isFlutterType(node.staticType))) {
      framework.add(node.token.offset);
    } else if (element is LocalVariableElement ||
        element is FormalParameterElement &&
            element.enclosingElement is! ConstructorElement) {
      local.add(node.token.offset);
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    // `child:` of a widget: the label names a framework parameter.
    if (_isFlutterElement(node.correspondingParameter)) {
      framework.add(node.name.offset);
    }
    super.visitNamedArgument(node);
  }

  @override
  void visitDeclaredIdentifier(DeclaredIdentifier node) {
    local.add(node.name.offset);
    super.visitDeclaredIdentifier(node);
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final parameter in node.parameters) {
      final name = parameter.name;
      if (name != null) local.add(name.offset);
    }
    super.visitFormalParameterList(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    // The target of `field = …` resolves through writeElement/writeType, not
    // through the identifier's own element.
    final target = node.leftHandSide;
    if (target is SimpleIdentifier && _isFlutterType(node.writeType)) {
      framework.add(target.token.offset);
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitNamedType(NamedType node) {
    // Type names from Flutter or the Dart SDK (`TextStyle`, `String`,
    // `Duration`) are vocabulary, not logic; project types stay domain.
    final element = node.element;
    if (_isFlutterElement(element)) {
      framework.add(node.name.offset);
    } else if (_isSdkElement(element)) {
      sdkType.add(node.name.offset);
    }
    super.visitNamedType(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    if (_isFlutterType(element?.type)) {
      framework.add(node.name.offset);
    } else if (element is LocalVariableElement) {
      local.add(node.name.offset);
    }
    super.visitVariableDeclaration(node);
  }

  static bool _isVariableLike(Element? element) =>
      element is VariableElement || element is PropertyAccessorElement;

  static bool _isFlutterType(DartType? type) =>
      type is InterfaceType && _isFlutterElement(type.element);

  static bool _isSdkElement(Element? element) =>
      element?.library?.uri.scheme == 'dart';

  static bool _isFlutterElement(Element? element) {
    // A parameter's library is that of the function or constructor
    // declaring it.
    final uri = (element?.library ?? element?.enclosingElement?.library)?.uri;
    if (uri == null) return false;
    if (uri.scheme == 'dart') return uri.path == 'ui';
    return uri.scheme == 'package' &&
        uri.pathSegments.isNotEmpty &&
        uri.pathSegments.first == 'flutter';
  }
}
