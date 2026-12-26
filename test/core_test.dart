import 'dart:math';

import 'package:test/test.dart';
import 'package:wtd_plan/src/core/dates.dart';
import 'package:wtd_plan/src/core/input.dart';
import 'package:wtd_plan/wtd_plan.dart';

import 'support/harness.dart';

void main() {
  group('날짜', () {
    test('달과 해를 넘기고 윤년을 알아요', () {
      expect(addDays('2026-12-30', 3), '2027-01-02');
      expect(addDays('2028-02-28', 1), '2028-02-29');
      expect(addDays('2027-03-01', -1), '2027-02-28');
    });
    test('달력에 없는 날짜는 거절해요', () {
      expect(isValidDate('2026-12-27'), isTrue);
      for (final bad in ['2026-02-29', '2026-13-01', '2026-1-1', '내일', '']) {
        expect(isValidDate(bad), isFalse, reason: bad);
      }
    });
  });

  test('id는 UUIDv7이고 만든 순서대로 커져요', () {
    final ids = Uuid7(now: () => DateTime.utc(2026), random: Random(1));
    final made = [for (var i = 0; i < 5000; i++) ids.next()];
    expect(
      made.first,
      matches(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ),
    );
    expect(made, [...made]..sort());
    expect(made.toSet(), hasLength(5000));
  });

  group('틀린 계획은 어디가 왜 틀렸는지 알려요', () {
    void refused(String name, Json input, String text, {String? key}) => test(
      name,
      () => expect(() => PlanInput.parse(input), refuses(text, key: key)),
    );

    Json t(String key, [Json more = const {}]) => {
      'key': key,
      'title': key,
      ...more,
    };

    refused('51개', plan([for (var i = 0; i < 51; i++) t('t$i')]), '50개까지');
    refused(
      '고리',
      plan([
        t('a', {
          'after': ['c'],
        }),
        t('b', {
          'after': ['a'],
        }),
        t('c', {
          'after': ['b'],
        }),
      ]),
      '고리',
    );
    refused(
      '자기 뒤에 자기',
      plan([
        t('a', {
          'after': ['a'],
        }),
      ]),
      '고리',
      key: 'a',
    );
    refused('겹친 key', plan([t('a'), t('a')]), 'key가 겹쳐요', key: 'a');
    refused(
      '두 단계 하위',
      plan([
        t('a'),
        t('b', {'parent': 'a'}),
        t('c', {'parent': 'b'}),
      ]),
      '또 하위',
      key: 'c',
    );
    refused(
      '거꾸로 된 날짜',
      plan([
        t('a', {'start': '2026-12-27', 'due': '2026-12-26'}),
      ]),
      '빨라요',
      key: 'a',
    );
    refused(
      '없는 날짜',
      plan([
        t('a', {'start': '2026-02-30'}),
      ]),
      '달력',
      key: 'a',
    );
    refused(
      '모르는 칸',
      plan([
        t('a', {'depends': 'b'}),
      ]),
      'after',
      key: 'a',
    );
    refused(
      '모르는 status',
      plan([
        t('a', {'status': 'wip'}),
      ]),
      'todo',
      key: 'a',
    );
    refused(
      '긴 메모',
      plan([
        t('a', {'note': '가' * 501}),
      ]),
      '501자',
      key: 'a',
    );
    refused(
      '빈 제목',
      plan([
        {'key': 'a', 'title': ' '},
      ]),
      'title',
      key: 'a',
    );
    refused(
      'key 없음',
      plan([
        {'title': '가'},
      ]),
      '1번째에 key',
    );
    refused(
      '날짜를 비우면서 days',
      plan([
        t('a', {'start': null, 'days': 2}),
      ]),
      'days를 빼고',
      key: 'a',
    );
    refused('뺄 것과 넣을 것이 같음', plan([t('a')], remove: ['a']), 'remove', key: 'a');
    refused('source_key 없음', {'tasks': <Json>[]}, 'source_key');

    test('여러 곳이 틀리면 한 번에 모두 알려요', () {
      final bad = plan([
        t('a', {'status': 'x'}),
        t('b', {'days': 0}),
      ]);
      expect(
        () => PlanInput.parse(bad),
        throwsA(
          isA<PlanException>().having(
            (e) => e.issues.map((i) => i.key),
            'key',
            ['a', 'b'],
          ),
        ),
      );
    });

    test('메모 500자와 할 일 50개는 받아요', () {
      final input = PlanInput.parse(
        plan([
          for (var i = 0; i < 50; i++) t('t$i', {'note': '가' * 500}),
        ]),
      );
      expect(input.tasks, hasLength(50));
    });
  });
}
