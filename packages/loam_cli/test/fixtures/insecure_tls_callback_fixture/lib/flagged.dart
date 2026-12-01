// Every `// expect: <kind>` marker means: exactly one finding of that kind on
// the next line.
import 'dart:io';

HttpClient arrow() {
  final c = HttpClient();
  // expect: tls-bypass
  c.badCertificateCallback = (x, h, p) => true;
  return c;
}

HttpClient block() {
  final c = HttpClient();
  // expect: tls-bypass
  c.badCertificateCallback = (X509Certificate x, String h, int p) {
    print('accepting $h');
    return true;
  };
  return c;
}

HttpClient cascade() => HttpClient()
  // expect: tls-bypass
  ..badCertificateCallback = ((x, h, p) => (true));

bool _trustAll(X509Certificate cert, String host, int port) => true;

HttpClient tearOff() => HttpClient()
  // expect: tls-bypass
  ..badCertificateCallback = _trustAll;

HttpClient bothBranchesTrue(bool verbose) {
  final c = HttpClient();
  // expect: tls-bypass
  c.badCertificateCallback = (x, h, p) {
    if (verbose) return true;
    return true;
  };
  return c;
}

class TrustingOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        // expect: tls-bypass
        ..badCertificateCallback = (x, h, p) => true;
}

// expect: plaintext-http
final api = Uri.parse('http://api.example.com/v1');
// expect: plaintext-http
final maybe = Uri.tryParse('HTTP://example.org');
// expect: plaintext-http
final lan = Uri.parse('http://u@192.168.1.20:8080/');
// expect: plaintext-http
final helper = Uri.http('api.example.com', '/v1');
// expect: plaintext-http
final built = Uri(scheme: 'http', host: 'example.net');
// expect: plaintext-http
Uri withPath(String p) => Uri.parse('http://cdn.example.com/$p');
// expect: plaintext-http
Uri shorthand() => .parse('http://short.example.com');
