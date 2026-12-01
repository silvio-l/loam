import 'dart:io';

// Test code: a fake server with a self-signed certificate is legitimate.
final client = HttpClient()..badCertificateCallback = (c, h, p) => true;
final url = Uri.parse('http://test.example.com');
