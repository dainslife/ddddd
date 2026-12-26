import 'dart:math';

import 'package:test/test.dart';
import 'package:wtd_plan/wtd_plan.dart';

import 'support/harness.dart';

/// 무작위 계획과 무작위 사용자 수정을 섞어서, 늘 지켜야 할 약속 넷을 봐요.
/// 1. 같은 계획을 바로 다시 넣으면 변경 0개
/// 2. 사용자가 고친 칸은 계획을 다시 넣어도 그대로
/// 3. 되돌리면 넣기 전 모습 그대로
/// 4. 거절된 계획은 아무것도 쓰지 않음
void main() {
  const keys = ['a', 'b', 'c', 'd', 'e', 'f'];

  Json randomPlan(Random random) {
    T? maybe<T>(T Function() make) => random.nextBool() ? make() : null;
    String day() => '2026-12-${10 + random.nextInt(15)}';
    final used = keys.where((_) => random.nextInt(4) > 0).toList();
    return {
      'source_key': 'test',
      'project': {'title': '시험'},
      'tasks': [
        for (final key in used)
          {
            'key': key,
            'title': '할 일 $key${random.nextInt(2)}',
            'section': ?maybe(() => '구획${random.nextInt(2)}'),
            'start': ?maybe(day),
            'days': ?maybe(() => 1 + random.nextInt(4)),
            'status': ?maybe(() => PlanStatus.writable[random.nextInt(3)]),
            'note': ?maybe(() => '메모${random.nextInt(2)}'),
            'after': ?maybe(
              () => keys.where((_) => random.nextInt(6) == 0).toList(),
            ),
            if (random.nextInt(5) == 0)
              'parent': maybe(() => keys[random.nextInt(keys.length)]),
          },
      ],
      'milestones': [
        {'key': 'm', 'title': '마일스톤', 'date': day()},
      ],
      'remove': [
        for (final key in keys)
          if (!used.contains(key) && random.nextInt(3) == 0) key,
      ],
    };
  }

  test('무작위 200판', () async {
    var applied = 0;
    var refused = 0;
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      final h = Harness();
      await h.put({
        'source_key': 'test',
        'project': {'title': '시험'},
        'tasks': [
          for (final key in keys) {'key': key, 'title': '할 일 $key'},
        ],
      });

      for (var round = 0; round < 4; round++) {
        final edited = <(WtdRow, Json)>[];
        final snap = await h.snapshot();
        for (final row in [...snap.tasks.values, ...snap.dependencies.values]) {
          if (row.isDeleted || random.nextInt(5) > 0) continue;
          if (row.entity == WtdEntity.dependency || random.nextInt(4) == 0) {
            h.userTrash(row);
            continue;
          }
          final columns = switch (random.nextInt(4)) {
            0 => {'title': '내 제목 $round'},
            1 => {'status': 'completed', 'workflow_state': 'completed'},
            2 => {'notes': '내 메모 $round'},
            _ => {'start_date': '2026-11-01', 'due_date': '2026-11-0$round'},
          };
          if (columns['due_date'] == '2026-11-00') continue;
          h.userSet(row, columns);
          edited.add((row, columns));
        }

        final plan = randomPlan(random);
        final before = h.dump();
        final view = (await h.snapshot()).fingerprint;
        final Json result;
        try {
          result = await h.put(plan);
        } on PlanException {
          refused++;
          expect(h.dump(), before, reason: 'seed $seed: 거절은 쓰지 않아요');
          continue;
        }
        applied++;
        final after = (await h.snapshot()).tasks;
        for (final (row, columns) in edited) {
          for (final MapEntry(key: column, :value) in columns.entries) {
            expect(
              after[row.id]!.fields[column],
              value,
              reason: 'seed $seed/$round: 사용자의 $column',
            );
          }
        }
        final again = await h.preview(plan);
        expect(
          total(again),
          0,
          reason: 'seed $seed/$round: ${again['changes']}',
        );

        if (result['batch_id'] != null && random.nextBool()) {
          await h.service.undo({'batch_id': result['batch_id']});
          // 되돌린 뒤 연결이 없는 휴지통 줄은 사진에 안 나와요.
          expect(
            (await h.snapshot()).fingerprint,
            view,
            reason: 'seed $seed/$round: 되돌리기',
          );
        }
      }
      await h.store.close();
    }
    // 시험이 한쪽으로만 쏠리지 않았는지도 봐요.
    expect(applied, greaterThan(200));
    expect(refused, greaterThan(20));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
