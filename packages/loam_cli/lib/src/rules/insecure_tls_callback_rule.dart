import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:path/path.dart' as p;

import '../loader/project_loader.dart';
import '../model/anchor.dart';
import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/project_path.dart';
import 'generated_file.dart';
import 'rule.dart';

/// A plain [Rule], not a [FileRule]: both checks read resolved elements (the
/// `HttpClient` setter from `dart:io`, the `Uri` members from `dart:core`), so
/// the rule needs a full (resolved) load.
///
/// Detects code that turns off transport security.
///
/// Rule ID: `insecure-tls-callback`
///
/// Two checks, both on the resolved element model (no name or text match):
///
/// 1. **TLS bypass** — an assignment to `badCertificateCallback` whose setter
///    belongs to `dart:io`'s `HttpClient` (or a class implementing it), plain
///    or in a cascade, where the assigned function returns the literal `true`
///    on every path: `(cert, host, port) => true`, a block body whose every
///    `return` is `return true;` and that has no `throw`, or a tear-off of a
///    function or method of the same file with such a body. Every certificate
///    is then accepted, so anyone on the network can read and change the
///    traffic. Severity: [Severity.error]. A callback that checks the host,
///    port or certificate (pinning) returns something other than the literal
///    `true` on some path and is never reported.
/// 2. **Plaintext HTTP** — a URL with the `http` scheme written as a literal
///    into `Uri.parse`, `Uri.tryParse`, `Uri.http(...)` or
///    `Uri(scheme: 'http', host: ...)`. Severity: [Severity.warning].
///
/// Deliberately **not** reported (a finding must be trustworthy):
/// - Loopback and emulator hosts: `localhost` (and `*.localhost`),
///   `127.0.0.0/8`, `::1`, `0.0.0.0` and `10.0.2.2` (Android emulator).
/// - URLs whose host is not a literal (`'http://$host/api'`, a variable), and
///   URLs on port 0, which no request can reach (placeholders for an
///   in-process handler such as `Uri.parse('http://foo:0/$path')`).
/// - Test code (`test/`, `integration_test/`, `test_driver/`, `*_test.dart`)
///   and generated files.
/// - A TLS bypass inside `if (kDebugMode) { ... }`: Flutter removes that
///   branch from release builds.
///
/// **Semantic anchor (fingerprint stability):**
/// `member:kind:contentHash:n` — `member` is the enclosing class/member,
/// content is the host for plaintext HTTP, `n` counts identical anchors in
/// the same file.
///
/// **Suppression:** `// loam-ignore: insecure-tls-callback – <reason>`.
class InsecureTlsCallbackRule implements Rule {
  /// The stable rule ID for [InsecureTlsCallbackRule].
  static const String ruleIdStatic = 'insecure-tls-callback';

  /// Creates an [InsecureTlsCallbackRule] rooted at [projectRoot].
  const InsecureTlsCallbackRule({required this.projectRoot});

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
      if (_isTestCode(relativePath)) continue;
      final unit = file.result.unit;
      unit.accept(
        _Visitor(
          relativePath: relativePath,
          lineInfo: unit.lineInfo,
          functions: _FunctionIndex.of(unit),
          findings: findings,
        ),
      );
    }
    return findings;
  }
}

/// Whether [relativePath] is test code, whose fake servers legitimately use
/// self-signed certificates and plain HTTP.
bool _isTestCode(String relativePath) {
  final parts = p.posix.split(relativePath);
  const testDirs = {'test', 'integration_test', 'test_driver'};
  if (parts.take(parts.length - 1).any(testDirs.contains)) return true;
  return parts.last.endsWith('_test.dart');
}

/// Bodies of the functions and methods declared in one unit, by element, so a
/// tear-off (`badCertificateCallback = _trustAll`) can be followed.
class _FunctionIndex extends RecursiveAstVisitor<void> {
  final Map<Element, FunctionBody> bodies = {};

  static _FunctionIndex of(CompilationUnit unit) =>
      _FunctionIndex()..visitCompilationUnit(unit);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element != null) bodies[element] = node.functionExpression.body;
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element != null) bodies[element] = node.body;
    super.visitMethodDeclaration(node);
  }
}

class _Visitor extends RecursiveAstVisitor<void> {
  _Visitor({
    required this.relativePath,
    required this.lineInfo,
    required this.functions,
    required this.findings,
  });

  final String relativePath;
  final LineInfo lineInfo;
  final _FunctionIndex functions;
  final List<Finding> findings;
  final AnchorCounter _anchors = AnchorCounter();

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    final setter = node.writeElement;
    if (setter is! SetterElement || setter.name != 'badCertificateCallback') {
      return;
    }
    if (!_belongsToHttpClient(setter)) return;
    if (!_alwaysTrue(node.rightHandSide)) return;
    if (_insideDebugGuard(node)) return;
    _report(
      node,
      kind: 'tls-bypass',
      content: 'badCertificateCallback',
      severity: Severity.error,
      message:
          '`badCertificateCallback` always returns `true` — the `HttpClient` '
          'accepts every certificate, so anyone on the network can read and '
          'change its traffic.',
      remedy:
          'Remove the callback and fix the server certificate. To trust one '
          'self-signed server, compare the host and the certificate '
          '(`cert.sha1`, `cert.pem`) against a pinned value and return `false` '
          'for everything else, or add the certificate to a `SecurityContext`.',
    );
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    _checkUriCall(node, node.methodName.element, node.argumentList);
  }

  @override
  void visitDotShorthandInvocation(DotShorthandInvocation node) {
    super.visitDotShorthandInvocation(node);
    _checkUriCall(node, node.memberName.element, node.argumentList);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    super.visitInstanceCreationExpression(node);
    _checkUriConstructor(node, node.constructorName.element, node.argumentList);
  }

  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) {
    super.visitDotShorthandConstructorInvocation(node);
    final element = node.constructorName.element;
    _checkUriConstructor(
      node,
      element is ConstructorElement ? element : null,
      node.argumentList,
    );
  }

  /// `Uri.parse('http://…')`, `Uri.tryParse('http://…')`.
  void _checkUriCall(AstNode node, Element? element, ArgumentList args) {
    if (element is! MethodElement || !element.isStatic) return;
    if (element.name != 'parse' && element.name != 'tryParse') return;
    if (!_isDartCoreUri(element.enclosingElement)) return;
    final url = _positionalString(args, 0);
    if (url == null) return;
    final host = _plainHttpHost(url);
    if (host == null) return;
    _reportPlaintext(_positionalArgument(args, 0) ?? node, host);
  }

  /// `Uri.http('host', …)` and `Uri(scheme: 'http', host: 'host')`.
  void _checkUriConstructor(
    AstNode node,
    ConstructorElement? element,
    ArgumentList args,
  ) {
    if (element == null || !_isDartCoreUri(element.enclosingElement)) return;
    final String? host;
    switch (element.name) {
      case 'http':
        final authority = _positionalString(args, 0);
        host = authority != null && authority.complete
            ? _hostOfAuthority(authority.text)
            : null;
      case 'new':
        final scheme = _namedString(args, 'scheme');
        if (scheme == null || scheme.toLowerCase() != 'http') return;
        host = _namedString(args, 'host');
      default:
        return;
    }
    if (host == null || host.isEmpty || _isLoopback(host)) return;
    final at = element.name == 'http' ? _positionalArgument(args, 0) : null;
    _reportPlaintext(at ?? node, host);
  }

  void _reportPlaintext(AstNode node, String host) => _report(
    node,
    kind: 'plaintext-http',
    content: host.toLowerCase(),
    severity: Severity.warning,
    message:
        'Plaintext `http://` URL to `$host` — requests and responses travel '
        'unencrypted and can be read or changed on the way.',
    remedy:
        'Use `https://`. If the server only speaks HTTP and that is '
        'intended (a device on the local network), suppress with '
        '`// loam-ignore: insecure-tls-callback – <reason>`.',
  );

  void _report(
    AstNode node, {
    required String kind,
    required String content,
    required Severity severity,
    required String message,
    required String remedy,
  }) {
    final location = lineInfo.getLocation(node.offset);
    findings.add(
      Finding(
        ruleId: InsecureTlsCallbackRule.ruleIdStatic,
        severity: severity,
        filePath: relativePath,
        line: location.lineNumber,
        column: location.columnNumber,
        message: message,
        fingerprint: computeFingerprint(
          ruleId: InsecureTlsCallbackRule.ruleIdStatic,
          relativePath: relativePath,
          semanticAnchor: _anchors.next(
            '${enclosingMemberName(node)}:$kind',
            content,
          ),
        ),
        kind: kind,
        remedy: remedy,
      ),
    );
  }

  /// Whether [e] is a function that returns the literal `true` on every path.
  bool _alwaysTrue(Expression e) {
    final expression = e.unParenthesized;
    if (expression is FunctionExpression) {
      return _bodyAlwaysTrue(expression.body);
    }
    if (expression is SimpleIdentifier || expression is PrefixedIdentifier) {
      final element = switch (expression) {
        SimpleIdentifier() => expression.element,
        PrefixedIdentifier() => expression.element,
        _ => null,
      };
      final body = element == null ? null : functions.bodies[element];
      return body != null && _bodyAlwaysTrue(body);
    }
    return false;
  }
}

bool _bodyAlwaysTrue(FunctionBody body) {
  if (body is ExpressionFunctionBody) return _isTrue(body.expression);
  if (body is! BlockFunctionBody) return false;
  final statements = body.block.statements;
  if (statements.isEmpty) return false;
  final last = statements.last;
  if (last is! ReturnStatement || !_isTrue(last.expression)) return false;
  final exits = _ExitCollector();
  body.block.accept(exits);
  return !exits.throws && exits.returns.every((r) => _isTrue(r.expression));
}

bool _isTrue(Expression? e) =>
    e != null &&
    e.unParenthesized is BooleanLiteral &&
    (e.unParenthesized as BooleanLiteral).value;

/// The `return` statements and whether a `throw` occurs in one body, not
/// descending into nested functions.
class _ExitCollector extends RecursiveAstVisitor<void> {
  final List<ReturnStatement> returns = [];
  bool throws = false;

  @override
  void visitReturnStatement(ReturnStatement node) {
    returns.add(node);
    super.visitReturnStatement(node);
  }

  @override
  void visitThrowExpression(ThrowExpression node) {
    throws = true;
    super.visitThrowExpression(node);
  }

  @override
  void visitRethrowExpression(RethrowExpression node) {
    throws = true;
    super.visitRethrowExpression(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

/// Whether [setter] is `HttpClient.badCertificateCallback` from `dart:io`, or
/// an override of it in a class implementing `HttpClient`.
bool _belongsToHttpClient(SetterElement setter) {
  final owner = setter.enclosingElement;
  if (owner is! InterfaceElement) return false;
  if (_isDartIoHttpClient(owner)) return true;
  return owner.allSupertypes.any((t) => _isDartIoHttpClient(t.element));
}

/// `dart:io` re-exports `HttpClient` from the SDK-private `dart:_http`.
bool _isDartIoHttpClient(InterfaceElement e) =>
    e.name == 'HttpClient' &&
    const {'dart:io', 'dart:_http'}.contains(e.library.uri.toString());

bool _isDartCoreUri(Element? e) =>
    e is InterfaceElement &&
    e.name == 'Uri' &&
    e.library.uri.toString() == 'dart:core';

/// Whether [node] sits in the then-branch of `if (kDebugMode)`.
bool _insideDebugGuard(AstNode node) {
  AstNode? child = node;
  AstNode? current = node.parent;
  while (current != null && current is! FunctionBody) {
    if (current is IfStatement &&
        identical(current.thenStatement, child) &&
        _isKDebugMode(current.expression)) {
      return true;
    }
    child = current;
    current = current.parent;
  }
  return false;
}

bool _isKDebugMode(Expression condition) {
  final e = condition.unParenthesized;
  final Element? element = switch (e) {
    SimpleIdentifier() => e.element,
    PrefixedIdentifier() => e.element,
    _ => null,
  };
  if (element is! PropertyAccessorElement) return false;
  final uri = element.library.uri;
  return element.name == 'kDebugMode' &&
      uri.scheme == 'package' &&
      uri.pathSegments.isNotEmpty &&
      uri.pathSegments.first == 'flutter';
}

/// Positional argument [index] of [args], or `null`.
Expression? _positionalArgument(ArgumentList args, int index) {
  final positional = args.arguments.where((a) => a is! NamedArgument).toList();
  return index < positional.length
      ? positional[index].argumentExpression
      : null;
}

/// The literal text of positional argument [index] (see [_literal]).
_Literal? _positionalString(ArgumentList args, int index) {
  final argument = _positionalArgument(args, index);
  return argument == null ? null : _literal(argument);
}

/// The value of named argument [name] when it is a complete literal.
String? _namedString(ArgumentList args, String name) {
  for (final arg in args.arguments) {
    if (arg is NamedArgument && arg.name.lexeme == name) {
      final literal = _literal(arg.argumentExpression);
      return literal != null && literal.complete ? literal.text : null;
    }
  }
  return null;
}

/// Literal text of a string expression; [complete] is false when an
/// interpolation follows [text] (`'http://api.example.com/$path'` exposes
/// only its prefix).
typedef _Literal = ({String text, bool complete});

_Literal? _literal(Expression e) {
  final expression = e.unParenthesized;
  if (expression is SimpleStringLiteral) {
    return (text: expression.value, complete: true);
  }
  if (expression is AdjacentStrings) {
    final buffer = StringBuffer();
    for (final part in expression.strings) {
      final literal = _literal(part);
      if (literal == null) return null;
      buffer.write(literal.text);
      if (!literal.complete) return (text: buffer.toString(), complete: false);
    }
    return (text: buffer.toString(), complete: true);
  }
  if (expression is StringInterpolation) {
    final first = expression.elements.first;
    return first is InterpolationString
        ? (text: first.value, complete: false)
        : null;
  }
  return null;
}

final _httpUrl = RegExp(r'^\s*http://', caseSensitive: false);
final _authorityEnd = RegExp(r'[/?#]');

/// The host of [url] when it is a plaintext `http://` URL to a host that is
/// fully written out and not a loopback address, else `null`.
String? _plainHttpHost(_Literal url) {
  final match = _httpUrl.firstMatch(url.text);
  if (match == null) return null;
  final rest = url.text.substring(match.end);
  final end = rest.indexOf(_authorityEnd);
  // Without a delimiter, an interpolation may still continue the host
  // ('http://$host', 'http://api.$domain').
  if (end < 0 && !url.complete) return null;
  final host = _hostOfAuthority(end < 0 ? rest : rest.substring(0, end));
  if (host == null || host.isEmpty || _isLoopback(host)) return null;
  return host;
}

/// The host part of an authority (`user@host:port`, `[::1]:8080`), or `null`
/// when the authority names port 0: no request can reach such a URL, so it
/// is a placeholder for an in-process handler (`http://foo:0/path`).
String? _hostOfAuthority(String? authority) {
  if (authority == null) return null;
  var host = authority;
  final at = host.lastIndexOf('@');
  if (at >= 0) host = host.substring(at + 1);
  var port = '';
  if (host.startsWith('[')) {
    final close = host.indexOf(']');
    if (close < 0) return null;
    port = host.substring(close + 1);
    host = host.substring(1, close);
  } else {
    final colon = host.indexOf(':');
    if (colon >= 0) {
      port = host.substring(colon);
      host = host.substring(0, colon);
    }
  }
  return _zeroPort.hasMatch(port) ? null : host;
}

final _zeroPort = RegExp(r'^:0+$');

final _ipv4Loopback = RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$');

bool _isLoopback(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      h.endsWith('.localhost') ||
      _ipv4Loopback.hasMatch(h) ||
      h == '::1' ||
      h == '0.0.0.0' ||
      h == '10.0.2.2';
}
