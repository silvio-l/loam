// Nothing in this file may produce a finding.
import 'dart:io';

import 'package:flutter/foundation.dart';

const _pinnedSha1 = [1, 2, 3];

HttpClient pinned() {
  final client = HttpClient();
  client.badCertificateCallback = (cert, host, port) =>
      host == 'device.local' && cert.sha1.toString() == _pinnedSha1.toString();
  return client;
}

HttpClient hostCheck() {
  final client = HttpClient();
  client.badCertificateCallback = (cert, host, port) {
    if (host == 'device.local') return true;
    return false;
  };
  return client;
}

HttpClient throwsOtherwise() {
  final client = HttpClient();
  client.badCertificateCallback = (cert, host, port) {
    if (host != 'device.local') throw StateError('untrusted $host');
    return true;
  };
  return client;
}

HttpClient alwaysFalse() =>
    HttpClient()..badCertificateCallback = (cert, host, port) => false;

bool _check(X509Certificate cert, String host, int port) =>
    host == 'device.local';

HttpClient tearOffCheck() => HttpClient()..badCertificateCallback = _check;

HttpClient debugOnly() {
  final client = HttpClient();
  if (kDebugMode) {
    client.badCertificateCallback = (cert, host, port) => true;
  }
  return client;
}

/// Not `dart:io`'s `HttpClient`: same setter name, no TLS involved.
class FakeClient {
  set badCertificateCallback(bool Function(Object, String, int)? cb) {}
}

void fake() => FakeClient().badCertificateCallback = (c, h, p) => true;

final secure = Uri.parse('https://api.example.com/v1');
final local = Uri.parse('http://localhost:8080/v1');
final subLocal = Uri.parse('http://app.localhost/v1');
final loop = Uri.parse('http://127.0.0.1:3000');
final loop6 = Uri.parse('http://[::1]:3000/');
final emulator = Uri.parse('http://10.0.2.2:8080/api');
final anyIf = Uri.parse('http://0.0.0.0:8080');
final inProcess = Uri.parse('http://foo:0000/asset.js');
final inProcess6 = Uri.parse('http://[fe80::1]:0/x');
final localHelper = Uri.http('localhost:8080', '/v1');
final httpsBuilt = Uri(scheme: 'https', host: 'example.net');
final localBuilt = Uri(scheme: 'http', host: '127.0.0.1');

Uri dynamicHost(String host) => Uri.parse('http://$host/api');
Uri dynamicDomain(String domain) => Uri.parse('http://api.$domain/v1');
Uri fromVariable(String url) => Uri.parse(url);
Uri builtDynamic(String host) => Uri(scheme: 'http', host: host);

/// Not `Uri.parse`: an unrelated `parse` with an http string.
class Link {
  static Link parse(String s) => Link();
}

final link = Link.parse('http://example.com');
const docs = 'http://example.com'; // a string, never parsed as a Uri here
