import 'dart:math';

const _chars = 'abcdefghijklmnopqrstuvwxyz0123456789';

class Key {
  const Key(this.value);
  final String value;
}

// Secure generator: never reported.
String generateToken() {
  final rng = Random.secure();
  return List.generate(32, (_) => _chars[rng.nextInt(_chars.length)]).join();
}

// UI randomness: colours, dice, shuffles, jitter.
final _rng = Random();

int pickColor(List<int> palette) => palette[_rng.nextInt(palette.length)];

int rollDice() => Random().nextInt(6) + 1;

List<String> shuffled(List<String> items) => [...items]..shuffle(_rng);

Duration retryDelay(int attempt) =>
    Duration(milliseconds: 100 * attempt + _rng.nextInt(50));

// Animation offsets.
double wobble(double t) => sin(t) * _rng.nextDouble();

// Names that merely contain a secret word, and bare widget keys.
int tokenLength() => 8 + _rng.nextInt(8);

String passwordHint() => 'Hint ${_rng.nextInt(3)}';

Key itemKey() => Key('${_rng.nextInt(1000)}');

Key buildKey() {
  final key = Key('${Random().nextInt(1000)}');
  return key;
}

// A Random object itself is no secret value.
final Random tokenRandom = Random();

// A Random received from outside is not provably insecure.
String fromCaller(Random random) => '${random.nextInt(10)}';

String generatePassword(Random random) =>
    List.generate(12, (_) => _chars[random.nextInt(_chars.length)]).join();

// A secret not derived from Random.
String sessionToken(String user) => 'token-$user';

// A value computed with Random that never reaches a secret name.
String greeting() {
  final n = _rng.nextInt(3);
  final password = 'stored elsewhere';
  return '$password $n';
}

// A bare `token` is a correlator here (XDG portal handle token), not a
// secret; so is a page or request token.
String portalRequestPath(String sender) {
  final token = 'wp${Random().nextInt(1 << 30)}';
  return '/org/freedesktop/portal/desktop/request/$sender/$token';
}

String nextPageToken() => '${_rng.nextInt(1 << 30)}';

// A session id used only to correlate log lines.
String generateSessionId() =>
    '${DateTime.now().millisecondsSinceEpoch}-${_rng.nextInt(1 << 30)}';

// Jitter handed to a client does not make the token it returns random.
abstract class ApiClient {
  void setJitter(int millis);
  Future<String> fetchToken();
}

Future<String> login(ApiClient client) async {
  client.setJitter(_rng.nextInt(100));
  final authToken = await client.fetchToken();
  return authToken;
}

Future<String> loginCascade(ApiClient client) async {
  client..setJitter(Random().nextInt(100));
  final authToken = await client.fetchToken();
  return authToken;
}
