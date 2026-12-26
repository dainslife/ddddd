import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/harness.dart';

/// 매뉴얼의 입력 예를 적힌 순서대로 정말 넣어 봐요.
void main() {
  test('사용 매뉴얼의 예가 설명대로 돼요', () async {
    final h = Harness();
    final plans = [
      for (final block in RegExp(
        r'```json\n(.*?)```',
        dotAll: true,
      ).allMatches(File('docs/manual.md').readAsStringSync()))
        jsonDecode(block[1]!) as Json,
    ].where((json) => json.containsKey('source_key')).toList();
    expect(plans, hasLength(3));

    await h.put(plans[0]);
    final pack = await h.task('pack', 'moving');
    expect((pack['start'], pack['due']), ('2027-03-02', '2027-03-04'));
    expect((await h.task('move', 'moving'))['start'], '2027-03-04');

    await h.put(plans[1]);
    expect((await h.task('pack', 'moving'))['status'], 'done');
    expect((await h.task('internet', 'moving'))['start'], '2027-03-04');
    expect(
      tasksOf(await h.read('moving')).map((t) => t['key']),
      unorderedEquals(['pack', 'move', 'internet']),
    );

    await h.put(plans[2]);
    final move = await h.task('move', 'moving');
    expect(move.containsKey('start') || move.containsKey('due'), isFalse);
  });
}
