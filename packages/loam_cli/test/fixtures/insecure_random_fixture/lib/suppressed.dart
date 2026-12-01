import 'dart:math';

String demoToken() {
  // loam-ignore: insecure-random – demo-mode placeholder, never sent to a server
  final rng = Random();
  return '${rng.nextInt(1 << 32)}';
}
