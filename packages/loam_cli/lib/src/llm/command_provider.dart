import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'llm_provider.dart';
import 'verdict.dart';

/// Opt-in headless [LlmProvider] (ADR 0008, question 4).
///
/// Starts the user-supplied [command] once per open request (via the platform
/// shell), writes `prompt` + the code to its stdin and expects one JSON
/// verdict (`{"score": 0.0-1.0, "label": "slop"|"ok"}`) on stdout. There is no
/// built-in provider and no default: without a command this class is never
/// constructed, so loam never starts a process on its own.
///
/// A request whose command fails (exit ≠ 0, timeout, invalid output) is
/// reported on [onProblem] and simply stays open.
class CommandLlmProvider implements LlmProvider {
  /// Creates a provider running [command] per request.
  CommandLlmProvider(
    this.command, {
    required this.onProblem,
    this.timeout = const Duration(minutes: 2),
  });

  /// Shell command line supplied by the user.
  final String command;

  /// Receives one human-readable line per failed request.
  final void Function(String message) onProblem;

  /// Upper bound per request.
  final Duration timeout;

  @override
  Future<Map<String, Verdict>> judge(List<VerdictRequest> requests) async {
    final result = <String, Verdict>{};
    final sorted = [...requests]..sort((a, b) => a.key.compareTo(b.key));
    for (final request in sorted) {
      final verdict = await _ask(request);
      if (verdict != null) result[request.key] = verdict;
    }
    return result;
  }

  Future<Verdict?> _ask(VerdictRequest request) async {
    final short = request.key.length > 12
        ? request.key.substring(0, 12)
        : request.key;
    final Process process;
    File? script;
    try {
      if (Platform.isWindows) {
        // Dart escapes quotes in arguments C-style, which cmd.exe does not
        // understand; a batch file keeps the user's command line verbatim.
        final dir = Directory.systemTemp.createTempSync('loam_llm_');
        final file = File('${dir.path}\\run.cmd')
          ..writeAsStringSync('@echo off\r\n$command\r\n');
        script = file;
        process = await Process.start('cmd', ['/d', '/c', file.path]);
      } else {
        process = await Process.start('sh', ['-c', command]);
      }
    } on ProcessException catch (e) {
      onProblem(
        'request $short stays open: cannot start command: ${e.message}',
      );
      return null;
    }
    final out = utf8.decodeStream(process.stdout);
    final err = utf8.decodeStream(process.stderr);
    process.stdin.add(utf8.encode('${request.prompt}\n\n${request.code}\n'));
    unawaited(process.stdin.close().catchError((Object _) {}));
    final int exit;
    try {
      exit = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      process.kill();
      _cleanup(script);
      onProblem('request $short stays open: command timed out.');
      return null;
    }
    _cleanup(script);
    final stdoutText = await out;
    final stderrText = (await err).trim();
    if (exit != 0) {
      onProblem(
        'request $short stays open: command exited with $exit'
        '${stderrText.isEmpty ? '' : ': $stderrText'}',
      );
      return null;
    }
    try {
      return Verdict.fromJson(jsonDecode(stdoutText));
    } on VerdictFormatException catch (e) {
      onProblem('request $short stays open: invalid verdict: ${e.message}');
    } on FormatException catch (e) {
      onProblem('request $short stays open: invalid output: ${e.message}');
    }
    return null;
  }

  void _cleanup(File? script) {
    if (script == null) return;
    try {
      script.parent.deleteSync(recursive: true);
      // loam-ignore: slop-empty-catch – best-effort temp cleanup; a leftover file must not fail a verdict.
    } on FileSystemException catch (_) {
      // Leftover temp file is harmless.
    }
  }
}
