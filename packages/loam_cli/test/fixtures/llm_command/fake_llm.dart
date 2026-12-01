// Fake headless LLM for tests: no network. Usage: fake_llm.dart <mode> <log>
// Logs one line per invocation (proves a process was started) and answers by
// <mode>: ok | fail | garbage | badscore.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final input = await utf8.decodeStream(stdin);
  File(args[1]).writeAsStringSync('${input.length}\n', mode: FileMode.append);
  switch (args[0]) {
    case 'ok':
      stdout.write('{"score": 0.9, "label": "slop"}');
    case 'fail':
      stderr.write('model unavailable');
      exit(3);
    case 'garbage':
      stdout.write('this is not json');
    case 'badscore':
      stdout.write('{"score": 7, "label": "slop"}');
  }
}
