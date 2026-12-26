import 'dart:math';

/// 시간순으로 커지는 UUIDv7을 만들어요. 시계와 난수는 밖에서 받아요.
class Uuid7 {
  Uuid7({required this.now, required this.random});

  final DateTime Function() now;
  final Random random;
  int _lastMillis = 0;
  int _counter = 0;

  String next() {
    var millis = now().millisecondsSinceEpoch;
    if (millis <= _lastMillis) {
      // 같은 밀리초에 여러 개를 만들어도 순서가 지켜지게 해요.
      millis = _lastMillis;
      if (++_counter > 0xfff) {
        millis++;
        _counter = 0;
      }
    } else {
      _counter = 0;
    }
    _lastMillis = millis;

    String hex(int value, int width) =>
        value.toRadixString(16).padLeft(width, '0');
    final time = hex(millis, 12);
    final variant = hex(0x8000 | random.nextInt(0x4000), 4);
    final tail =
        hex(random.nextInt(1 << 24), 6) + hex(random.nextInt(1 << 24), 6);
    return '${time.substring(0, 8)}-${time.substring(8)}-'
        '7${hex(_counter, 3)}-$variant-$tail';
  }
}
