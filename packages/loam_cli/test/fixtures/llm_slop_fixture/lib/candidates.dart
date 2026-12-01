int tiny(int a) => a + 1;

int big(int a) {
  final b = a + 1;
  final c = b * 2;
  final d = c - 3;
  final e = d / 4;
  final f = e.toInt();
  return f;
}

class Service {
  int method(int a) {
    final b = a + 1;
    final c = b * 2;
    final d = c - 3;
    final e = d / 4;
    final f = e.toInt();
    return f;
  }

  int get value {
    final b = 1;
    final c = b * 2;
    final d = c - 3;
    final e = d / 4;
    final f = e.toInt();
    return f;
  }
}

extension on String {
  int firstPad(int a) {
    final b = length + a;
    final c = b * 2;
    final d = c - 3;
    final e = d / 4;
    final f = e.toInt();
    return f;
  }
}

extension on String {
  int firstPad(int a) {
    final b = length - a;
    final c = b * 3;
    final d = c - 5;
    final e = d / 7;
    final f = e.toInt();
    return f;
  }
}
