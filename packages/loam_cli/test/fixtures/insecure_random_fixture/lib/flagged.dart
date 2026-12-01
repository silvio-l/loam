import 'dart:math';
import 'dart:math' as math;

const _chars = 'abcdefghijklmnopqrstuvwxyz0123456789';

String generateToken() {
  final rng = Random();
  return List.generate(32, (_) => _chars[rng.nextInt(_chars.length)]).join();
}

String resetPassword() {
  final buffer = StringBuffer();
  final rng = math.Random(42);
  for (var i = 0; i < 12; i++) {
    buffer.write(_chars[rng.nextInt(_chars.length)]);
  }
  return buffer.toString();
}

class Session {
  Session({required this.authToken});

  final String authToken;
}

final _random = Random();

Session openSession() =>
    Session(authToken: _random.nextInt(1 << 32).toRadixString(16));

class Crypto {
  final _rng = Random();
  late List<int> sessionKey;

  void rotate() {
    final bytes = List<int>.filled(16, 0);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _rng.nextInt(256);
    }
    sessionKey = bytes;
  }

  String get nonce => '${Random().nextInt(999999)}';
}

Map<String, String> headers() => {
  'X-CSRF-Token': Random().nextDouble().toString(),
};

int newVerificationCode() {
  final code = Random().nextInt(900000) + 100000;
  return code;
}
