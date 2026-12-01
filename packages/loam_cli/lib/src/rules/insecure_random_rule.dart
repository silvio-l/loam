import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../loader/project_loader.dart';
import '../model/anchor.dart';
import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/project_path.dart';
import 'generated_file.dart';
import 'hardcoded_secrets_rule.dart' show isSecretScanExempt;
import 'rule.dart';

/// A plain [Rule], not a [FileRule]: sources and the data flow are resolved
/// on the element model, so it needs a full (resolved) load.
///
/// Detects a predictable `dart:math` `Random()` whose output is used as a
/// token, password or key.
///
/// Rule ID: `insecure-random`
///
/// `Random()` (and `Random(seed)`) is a fast, non-cryptographic generator:
/// its output can be predicted. For anything secret, `Random.secure()` is
/// required. A finding is emitted at a `Random(…)` instance creation —
/// resolved to the `Random` class of `dart:math`, never matched by name —
/// whose value **provably flows** into a secret-like sink within the same
/// declaration (local data flow on the element model). Without such a flow
/// there is no finding: dice, shuffles, colours, jitter, animations and
/// sampling stay silent.
///
/// **Sources:** the creation itself, and a local variable, field or
/// top-level variable of the same file initialised with (or assigned) it.
///
/// **Flow:** any expression that contains a source or a tainted value
/// (`rng.nextInt(n)`, `chars[rng.nextInt(n)]`, `List.generate(16, (_) =>
/// rng.nextInt(256))`, `'$a${rng.nextInt(9)}'`, `base64Url.encode(bytes)`)
/// is tainted; a local variable becomes tainted when its initializer, an
/// assignment, an element write (`bytes[i] = …`) or a method call on it
/// (`buffer.write(…)`, `list.add(…)`, `list.shuffle(rng)`) takes a tainted
/// value. Only a collection or buffer of the core libraries (`List`, `Set`,
/// `Map`, `Queue`, typed-data lists, `StringBuffer`) is tainted by a method
/// call: `client.setJitter(rng.nextInt(9))` leaves `client` clean. Fields
/// assigned elsewhere and values crossing into other files are not followed.
///
/// **Sinks** — the name must *end* in a secret word (`password`,
/// `passphrase`, `secret`, `nonce`, `salt`, `otp`, `credential`, `apiKey`;
/// `token` after another word except `handle`, `request`, `page`, …;
/// `key` after `api`, `private`, `secret`, `access`, `auth`, `signing`,
/// `encryption`, `session`, `aes`, `hmac`, …; `code` after
/// `verification`, `reset`, `otp`, …; plural forms too):
/// - a variable or field declaration with that name and a tainted
///   initializer, or an assignment to such a name;
/// - an argument bound to a parameter with that name (resolved);
/// - a map literal entry whose string key has that name;
/// - a `return` (or `=>`) of a tainted value from a function, method or
///   getter with that name (`String generateToken()`).
///
/// Deliberately **not** reported: names that merely *contain* a secret word
/// (`tokenLength`, `passwordHint`, `tokenColor`), a bare `key` (widget keys)
/// or `token` (XDG portal handle tokens, parser tokens), correlators such as
/// `handleToken`, `requestToken` or `pageToken`, any `…Id` (`sessionId` is
/// often a log correlation id),
/// values of type `Random` themselves, `Random` objects received as
/// parameters, and test, fixture and example code (`test/`, `example/`,
/// `*_test.dart`, …) as in `hardcoded-secrets`.
///
/// **Semantic anchor (fingerprint stability):**
/// `enclosingMemberName:insecure-random:sinkName:n` — `n` counts earlier
/// findings with the same sink name in the same member.
///
/// **Suppression:** `// loam-ignore: insecure-random – <reason>`.
class InsecureRandomRule implements Rule {
  /// The stable rule ID for [InsecureRandomRule].
  static const String ruleIdStatic = 'insecure-random';

  /// Creates an [InsecureRandomRule] rooted at [projectRoot].
  const InsecureRandomRule({required this.projectRoot});

  /// Absolute path of the project being analysed.
  final String projectRoot;

  @override
  String get ruleId => ruleIdStatic;

  @override
  RuleCategory get category => RuleCategory.slop;

  @override
  List<Finding> run(ProjectLoadResult result) {
    final findings = <Finding>[];
    for (final file in result.resolved) {
      if (isGeneratedDartFile(file.path)) continue;
      final relativePath = projectRelativePosixPath(file.path, projectRoot);
      if (isSecretScanExempt(relativePath)) continue;
      findings.addAll(_scanUnit(file.result.unit, relativePath));
    }
    return findings;
  }
}

// ---------------------------------------------------------------------------
// Sink names
// ---------------------------------------------------------------------------

final RegExp _wordSplit = RegExp(r'[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d+');

const _secretWords = {
  'password',
  'passwd',
  'pwd',
  'passphrase',
  'secret',
  'nonce',
  'salt',
  'otp',
  'credential',
  'apikey',
};

const _keyPrefixes = {
  'api',
  'private',
  'secret',
  'access',
  'auth',
  'signing',
  'encryption',
  'client',
  'session',
  'aes',
  'hmac',
  'master',
  'crypto',
  'cipher',
};

const _codePrefixes = {
  'verification',
  'reset',
  'otp',
  'recovery',
  'activation',
  'invite',
  'invitation',
  'pairing',
  'confirmation',
};

/// Words before `token` that make it a correlator, not a secret: an XDG
/// portal `handleToken`, a `requestToken`, a `pageToken`.
const _nonSecretTokenPrefixes = {
  'handle',
  'request',
  'cancel',
  'cancellation',
  'page',
  'continuation',
  'next',
  'sync',
  'parser',
  'lexer',
  'scanner',
};

String _singular(String word) => word.length > 3 && word.endsWith('s')
    ? word.substring(0, word.length - 1)
    : word;

/// `true` when [name] ends in a word that names a secret: `authToken`,
/// `generatePassword`, `csrf_tokens`, `X-CSRF-Token`, `sessionKey`,
/// `resetCode`. `tokenLength`, `passwordHint`, a bare `key`, `code` or
/// `token`, and correlators such as `handleToken` or `pageToken` do not.
bool isSecretSinkName(String name) {
  final words = _wordSplit
      .allMatches(name)
      .map((m) => m.group(0)!.toLowerCase())
      .toList();
  if (words.isEmpty) return false;
  final last = _singular(words.last);
  final previous = words.length > 1 ? words[words.length - 2] : null;
  return switch (last) {
    'key' => previous != null && _keyPrefixes.contains(previous),
    'code' => previous != null && _codePrefixes.contains(previous),
    'token' => previous != null && !_nonSecretTokenPrefixes.contains(previous),
    _ => _secretWords.contains(last),
  };
}

// ---------------------------------------------------------------------------
// Sources
// ---------------------------------------------------------------------------

/// Whether [e] (parentheses stripped) creates a `dart:math` `Random` without
/// `.secure()`.
bool _isInsecureCreation(Expression e) {
  final expr = e.unParenthesized;
  if (expr is! InstanceCreationExpression) return false;
  final constructor = expr.constructorName.element;
  if (constructor == null || constructor.name == 'secure') return false;
  final owner = constructor.enclosingElement;
  return owner.name == 'Random' && owner.library.uri.toString() == 'dart:math';
}

/// The variable behind a reference: a field or top-level variable for its
/// implicit getter/setter, the element itself otherwise.
Element? _variableOf(Element? element) => switch (element) {
  GetterElement() => element.variable,
  SetterElement() => element.variable,
  _ => element,
};

/// Collects variables of the unit that hold an insecure `Random`.
class _HolderCollector extends RecursiveAstVisitor<void> {
  final Map<Element, InstanceCreationExpression> holders = {};

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    final init = node.initializer;
    final element = node.declaredFragment?.element;
    if (init != null && element != null && _isInsecureCreation(init)) {
      holders.putIfAbsent(
        element,
        () => init.unParenthesized as InstanceCreationExpression,
      );
    }
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    if (node.operator.lexeme != '=') return;
    if (!_isInsecureCreation(node.rightHandSide)) return;
    final element = _variableOf(node.writeElement);
    if (element == null) return;
    holders.putIfAbsent(
      element,
      () => node.rightHandSide.unParenthesized as InstanceCreationExpression,
    );
  }
}

// ---------------------------------------------------------------------------
// Flow inside one top-level declaration
// ---------------------------------------------------------------------------

/// Finds the first source an expression depends on.
class _SourceFinder extends RecursiveAstVisitor<void> {
  _SourceFinder(this.holders, this.tainted);

  final Map<Element, InstanceCreationExpression> holders;
  final Map<Element, InstanceCreationExpression> tainted;
  InstanceCreationExpression? found;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (found != null) return;
    if (_isInsecureCreation(node)) {
      found = node;
      return;
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (found != null) return;
    final element = _variableOf(node.element);
    if (element == null) return;
    found = tainted[element] ?? holders[element];
  }
}

class _Sink {
  _Sink(this.source, this.name, this.node);
  final InstanceCreationExpression source;
  final String name;
  final AstNode node;
}

/// Taints local variables (to a fixpoint) and then collects sinks for one
/// top-level declaration.
class _FlowAnalysis {
  _FlowAnalysis(this.holders);

  final Map<Element, InstanceCreationExpression> holders;
  final Map<Element, InstanceCreationExpression> tainted = {};

  InstanceCreationExpression? sourceOf(AstNode? node) {
    if (node == null) return null;
    final finder = _SourceFinder(holders, tainted);
    node.accept(finder);
    return finder.found;
  }

  List<_Sink> analyse(AstNode declaration) {
    // Each round can only add tainted locals, so it stops after at most one
    // round per local variable.
    while (true) {
      final before = tainted.length;
      declaration.accept(_TaintPropagator(this));
      if (tainted.length == before) break;
    }
    final sinks = <_Sink>[];
    declaration.accept(_SinkCollector(this, sinks));
    return sinks;
  }
}

bool _isLocal(Element? element) =>
    element is LocalVariableElement || element is FormalParameterElement;

/// The local variable an element write or a method call mutates: `x` in
/// `x = …`, `x[i] = …`, `x.add(…)`.
Element? _mutatedLocal(Expression? target) {
  final expr = target?.unParenthesized;
  if (expr is! SimpleIdentifier) return null;
  final element = expr.element;
  return _isLocal(element) ? element : null;
}

const _containerTypes = {
  'dart:core': {'List', 'Set', 'Map', 'StringBuffer'},
  'dart:collection': {'Queue'},
};

/// Whether [target] is a core collection or buffer, the only receivers whose
/// content a method call (`add`, `write`, `shuffle`, …) can provably fill.
bool _isContainer(Expression? target) {
  final type = target?.staticType;
  if (type is! InterfaceType) return false;
  bool matches(InterfaceType t) =>
      _containerTypes[t.element.library.uri.toString()]?.contains(
        t.element.name,
      ) ??
      false;
  return matches(type) || type.allSupertypes.any(matches);
}

/// The local container a method call on [target] can fill.
Element? _mutatedContainer(Expression? target) =>
    _isContainer(target) ? _mutatedLocal(target) : null;

class _TaintPropagator extends RecursiveAstVisitor<void> {
  _TaintPropagator(this.flow);

  final _FlowAnalysis flow;

  void _taint(Element? element, AstNode? value) {
    if (element == null || !_isLocal(element)) return;
    if (flow.tainted.containsKey(element)) return;
    final source = flow.sourceOf(value);
    if (source != null) flow.tainted[element] = source;
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    _taint(node.declaredFragment?.element, node.initializer);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    final lhs = node.leftHandSide;
    final target = lhs is IndexExpression
        ? _mutatedLocal(lhs.target)
        : node.writeElement;
    _taint(target, node.rightHandSide);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    _taint(_mutatedContainer(node.target), node.argumentList);
  }

  @override
  void visitCascadeExpression(CascadeExpression node) {
    super.visitCascadeExpression(node);
    final target = _mutatedContainer(node.target);
    for (final section in node.cascadeSections) {
      if (section is MethodInvocation) _taint(target, section.argumentList);
    }
  }
}

bool _isRandomTyped(Expression e) {
  final type = e.staticType;
  final element = type?.element;
  return element != null &&
      element.name == 'Random' &&
      element.library?.uri.toString() == 'dart:math';
}

class _SinkCollector extends RecursiveAstVisitor<void> {
  _SinkCollector(this.flow, this.sinks);

  final _FlowAnalysis flow;
  final List<_Sink> sinks;

  void _check(String? name, Expression? value, AstNode at) {
    if (name == null || value == null) return;
    if (!isSecretSinkName(name) || _isRandomTyped(value)) return;
    final source = flow.sourceOf(value);
    if (source != null) sinks.add(_Sink(source, name, at));
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    _check(node.name.lexeme, node.initializer, node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    if (node.leftHandSide is IndexExpression) return;
    _check(
      _variableOf(node.writeElement)?.name,
      node.rightHandSide,
      node.leftHandSide,
    );
  }

  @override
  void visitArgumentList(ArgumentList node) {
    super.visitArgumentList(node);
    for (final argument in node.arguments) {
      _check(
        argument.correspondingParameter?.name,
        argument.argumentExpression,
        argument,
      );
    }
  }

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    super.visitMapLiteralEntry(node);
    final key = node.key;
    if (key is SimpleStringLiteral) _check(key.value, node.value, node);
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    super.visitReturnStatement(node);
    _check(_functionName(node), node.expression, node);
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {
    super.visitExpressionFunctionBody(node);
    _check(_functionName(node), node.expression, node.expression);
  }
}

/// The name of the named function, method or getter whose body directly
/// holds [node]; `null` inside an anonymous closure.
String? _functionName(AstNode node) {
  AstNode? current = node.parent;
  while (current != null) {
    if (current is MethodDeclaration) return current.name.lexeme;
    if (current is FunctionExpression) {
      final parent = current.parent;
      return parent is FunctionDeclaration ? parent.name.lexeme : null;
    }
    current = current.parent;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Findings
// ---------------------------------------------------------------------------

List<Finding> _scanUnit(CompilationUnit unit, String relativePath) {
  final holderCollector = _HolderCollector();
  unit.accept(holderCollector);

  final reported = <InstanceCreationExpression>{};
  final findings = <Finding>[];
  final anchors = AnchorCounter();
  // A function analysed alone sees field holders of the whole unit; locals
  // never leave their top-level declaration.
  for (final declaration in unit.declarations) {
    final members = switch (declaration) {
      FunctionDeclaration() || TopLevelVariableDeclaration() => [declaration],
      _ => _membersOf(declaration),
    };
    for (final member in members) {
      final sinks = _FlowAnalysis(holderCollector.holders).analyse(member);
      sinks.sort((a, b) => a.node.offset.compareTo(b.node.offset));
      for (final sink in sinks) {
        if (!reported.add(sink.source)) continue;
        findings.add(_finding(sink, relativePath, anchors, unit));
      }
    }
  }
  return findings;
}

List<AstNode> _membersOf(AstNode declaration) {
  final members = <AstNode>[];
  declaration.visitChildren(_MemberCollector(members));
  return members;
}

class _MemberCollector extends GeneralizingAstVisitor<void> {
  _MemberCollector(this.members);
  final List<AstNode> members;

  @override
  void visitClassMember(ClassMember node) => members.add(node);
}

Finding _finding(
  _Sink sink,
  String relativePath,
  AnchorCounter anchors,
  CompilationUnit unit,
) {
  final source = sink.source;
  final anchor = anchors.next(
    '${enclosingMemberName(sink.node)}:insecure-random',
    sink.name,
  );
  final location = unit.lineInfo.getLocation(source.offset);
  final sinkLine = unit.lineInfo.getLocation(sink.node.offset).lineNumber;
  return Finding(
    ruleId: InsecureRandomRule.ruleIdStatic,
    severity: Severity.warning,
    filePath: relativePath,
    line: location.lineNumber,
    column: location.columnNumber,
    message:
        '`Random()` from dart:math is predictable, but its value becomes '
        '`${sink.name}` (line $sinkLine).',
    fingerprint: computeFingerprint(
      ruleId: InsecureRandomRule.ruleIdStatic,
      relativePath: relativePath,
      semanticAnchor: anchor,
    ),
    kind: 'insecure-random',
    remedy:
        'Use `Random.secure()` for tokens, passwords, keys and nonces. If '
        'the value is not a secret, rename it or suppress with '
        '`// loam-ignore: insecure-random – <reason>`.',
  );
}
