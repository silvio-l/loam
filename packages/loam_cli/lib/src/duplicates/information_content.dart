import 'dart:math' as math;

/// What a raw body token contributes to a clone's information content.
enum TermKind {
  /// An identifier that belongs to the Flutter framework (`package:flutter`,
  /// `dart:ui`): it resolves to a declaration there, or it names a variable
  /// whose static type is declared there. Framework vocabulary.
  framework,

  /// A type name from the Dart SDK (`String`, `Duration`). Vocabulary, not
  /// logic, but not Flutter either: it weighs like [framework] only in a body
  /// that also uses Flutter vocabulary, so pure Dart code is never filtered.
  sdkType,

  /// Any other identifier: a member or type declared in the analysed project,
  /// a Dart SDK or package member that is not a type name, or unresolved.
  /// Domain vocabulary.
  domain,

  /// A local variable or parameter that is not framework vocabulary. Its
  /// name is the body's own choice (a Type-2 clone renames it), so it
  /// carries no shared information.
  local,

  /// Keywords, operators and punctuation: the structural skeleton.
  structure,

  /// Literal values. They carry no vocabulary.
  literal,
}

/// One raw token of a function body, as the information filter sees it.
final class BodyTerm {
  /// Creates a [BodyTerm].
  const BodyTerm(this.lexeme, this.kind);

  /// The token text as written in the source.
  final String lexeme;

  /// How the token is weighted.
  final TermKind kind;
}

/// Minimum domain information share a duplicate cluster must reach to be
/// reported (see [InformationModel.domainShare]).
///
/// A cluster is dropped only when *every* occurrence stays below this value,
/// i.e. when Flutter framework vocabulary carries at least four fifths of the
/// information of each copy. Text-style factories, controller set-up in
/// `initState`, list-tile, navigation and radio builders land there; a copy
/// with its own loops, branches or domain calls stays above it.
///
/// Calibrated on the Flutter API samples (55 clusters): widget-tree-only
/// builders score up to about 0.2, the lowest cluster with own control flow
/// just above 0.2; the boilerplate cases of the test fixture stay below 0.15,
/// its real duplicates above 0.85. The filter only applies while
/// `code_duplicates.boilerplate` is on.
const double kMinDomainInformationShare = 0.2;

/// Structural tokens that carry logic and therefore count as domain
/// information: control flow and operators, not punctuation. The
/// null-coalescing `??` is left out: widget code uses it for theme fallbacks.
const Set<String> kLogicTokens = {
  'if', 'else', 'for', 'while', 'do', 'switch', 'case', 'try', 'catch', //
  'finally', 'on', 'throw', 'rethrow', 'break', 'continue', 'await', //
  'yield', 'is', 'as', 'in', 'when', //
  '==', '!=', '<', '>', '<=', '>=', '&&', '||', '!', //
  '+', '-', '*', '/', '%', '~/', '+=', '-=', '*=', '/=', '~/=', '++', '--', //
  '&', '|', '^', '<<', '>>',
};

/// The two-stage boilerplate filter of `code-duplicates`.
///
/// Stage 1, corpus frequency: the corpus is every function body that is a
/// duplicate candidate in the current scan. For each lexeme the model records
/// in how many bodies it occurs (document frequency) and turns that into a
/// normalised surprisal ([surprisal]): lexemes nearly every body uses
/// (`return`, `context`, `Text`) weigh near 0, rare ones (domain names) near 1.
///
/// Stage 2, weighted information content: [domainShare] sums the surprisal
/// of a body's domain vocabulary and logic tokens and of its framework
/// vocabulary, and returns the domain part's share.
///
/// Deterministic: the result depends only on the multiset of candidate
/// bodies, never on scan order.
final class InformationModel {
  /// Builds the model from the term lists of all corpus bodies.
  factory InformationModel.fromCorpus(Iterable<List<BodyTerm>> bodies) {
    final df = <String, int>{};
    var n = 0;
    for (final body in bodies) {
      n++;
      final seen = <String>{};
      for (final term in body) {
        if (term.kind == TermKind.literal) continue;
        if (seen.add(term.lexeme)) df[term.lexeme] = (df[term.lexeme] ?? 0) + 1;
      }
    }
    return InformationModel._(df, n);
  }

  InformationModel._(this._df, this._corpusSize);

  final Map<String, int> _df;
  final int _corpusSize;

  /// Normalised surprisal of [lexeme] in the corpus, in `(0, 1]`:
  /// `log((N + 1) / df) / log(N + 1)`. A lexeme no corpus body contains
  /// counts as maximally rare.
  double surprisal(String lexeme) {
    final df = _df[lexeme] ?? 1;
    final scale = math.log(_corpusSize + 1);
    if (scale == 0) return 1;
    return math.log((_corpusSize + 1) / df) / scale;
  }

  /// Share of [body]'s information carried by domain vocabulary and logic
  /// tokens, in `[0, 1]`.
  ///
  /// `domain / (domain + framework)`, each the summed [surprisal] of its
  /// tokens; Dart SDK type names add to the framework part. Punctuation,
  /// literals, locals and parameters do not count. A body without any
  /// Flutter vocabulary scores 1, so code outside Flutter (or a project
  /// whose Flutter dependency does not resolve) is never filtered.
  double domainShare(List<BodyTerm> body) {
    if (!body.any((t) => t.kind == TermKind.framework)) return 1;
    var domain = 0.0;
    var framework = 0.0;
    for (final term in body) {
      switch (term.kind) {
        case TermKind.framework || TermKind.sdkType:
          framework += surprisal(term.lexeme);
        case TermKind.domain:
          domain += surprisal(term.lexeme);
        case TermKind.structure when kLogicTokens.contains(term.lexeme):
          domain += surprisal(term.lexeme);
        case TermKind.structure || TermKind.local || TermKind.literal:
          break;
      }
    }
    return domain / (domain + framework);
  }
}
