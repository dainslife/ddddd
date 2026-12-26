import 'dart:math';

import 'package:test/test.dart';
import 'package:wtd_plan/sqlite_store.dart';
import 'package:wtd_plan/wtd_plan.dart';

import 'support/harness.dart';

void main() {
  late Harness h;
  setUp(() => h = Harness());

  Json t(String key, [Json more = const {}]) => {
    'key': key,
    'title': '할 일 $key',
    ...more,
  };

  /// 휴지통에 간 것은 빼고, 사용자가 보는 모습만 견줘요.
  Future<String> visible() async => (await h.store.read(
    const PlanScope(sourceKey: 'test', projectTitle: '시험'),
  )).fingerprint;

  group('실패하면 저장소가 그대로예요', () {
    setUp(() => h.put(plan([t('a')])));

    for (final (name, bad) in [
      ('51개', plan([for (var i = 0; i < 51; i++) t('t$i')])),
      (
        '고리',
        plan([
          t('x', {
            'after': ['y'],
          }),
          t('y', {
            'after': ['x'],
          }),
        ]),
      ),
      (
        '틀린 한 줄',
        plan([
          t('x'),
          t('y'),
          t('z', {'start': '2026-02-30'}),
        ]),
      ),
    ]) {
      test(name, () async {
        final before = h.dump();
        await expectLater(h.preview(bad), throwsA(isA<PlanException>()));
        expect(h.dump(), before);
      });
    }

    test('쓰다가 중간에 실패', () async {
      final preview = await h.preview({
        ...plan([t('b'), t('c')]),
        'milestones': [
          {'key': 'm', 'title': '공개', 'date': '2026-12-31'},
        ],
      });
      // 할 일을 다 쓴 뒤 마일스톤에서 실패하게 만들어요.
      h.sql(
        'CREATE TRIGGER broken BEFORE INSERT ON milestone '
        "BEGIN SELECT RAISE(ABORT, 'broken'); END",
      );
      final before = h.dump();
      final request = {'preview_id': preview['preview_id']};
      await expectLater(h.service.apply(request), throwsException);
      expect(h.dump(), before);
      // 고장이 풀리면 같은 미리 보기로 다시 할 수 있어요.
      h.sql('DROP TRIGGER broken');
      expect(total(await h.service.apply(request)), 3);
    });
  });

  group('적용', () {
    test('미리 보기는 아무것도 쓰지 않아요', () async {
      final before = h.dump();
      await h.preview(plan([t('a')]));
      expect(h.dump(), before);
    });

    test('미리 본 뒤 데이터가 바뀌면 거절해요', () async {
      await h.put(plan([t('a'), t('b')]));
      final preview = await h.preview(
        plan([
          t('a', {'status': 'done'}),
        ]),
      );
      h.userSet(await h.row('b'), {'title': '딴 제목'});
      final before = h.dump();
      await expectLater(
        h.service.apply({'preview_id': preview['preview_id']}),
        refuses('바뀌었어요'),
      );
      expect(h.dump(), before);
    });

    test('처음 넣을 때 그사이 같은 제목의 프로젝트가 생겨도 거절해요', () async {
      final preview = await h.preview(plan([t('a')]));
      h.userAddProject('시험');
      await expectLater(
        h.service.apply({'preview_id': preview['preview_id']}),
        refuses('바뀌었어요'),
      );
    });

    test('상관없는 프로젝트가 바뀐 것은 괜찮아요', () async {
      final other = h.userAddProject('딴 일');
      final preview = await h.preview(plan([t('a')]));
      h.userAddTask(other, '딴 할 일');
      expect(
        total(await h.service.apply({'preview_id': preview['preview_id']})),
        2,
      );
    });

    test('30분이 지나면 거절해요', () async {
      final preview = await h.preview(plan([t('a')]));
      h.time = h.time.add(const Duration(minutes: 30));
      await expectLater(
        h.service.apply({'preview_id': preview['preview_id']}),
        refuses('30분'),
      );
    });

    test('두 번 적용해도 한 번만 쓰고 같은 결과예요(동시에, 껐다 켠 뒤에도)', () async {
      final request = {
        'preview_id': (await h.preview(plan([t('a')])))['preview_id'],
      };
      final both = await Future.wait([
        h.service.apply(request),
        h.service.apply(request),
      ]);
      expect(both[0], both[1]);
      final after = h.dump();
      await h.restart();
      h.time = h.time.add(const Duration(hours: 1));
      expect(await h.service.apply(request), both[0]);
      expect(h.dump(), after);
    });

    test('모든 쓰기가 batch_id와 agent로 기록돼요', () async {
      final result = await h.put(plan([t('a')]));
      expect(h.dump(), contains('${result['batch_id']}, agent, task'));
    });
  });

  group('되돌리기', () {
    test('처음 넣은 것을 한 번에 없던 일로 해요', () async {
      final before = await visible();
      final applied = await h.put({
        ...plan([
          t('a', {'section': '준비'}),
          t('b', {
            'after': ['a'],
            'parent': 'a',
          }),
        ]),
        'milestones': [
          {'key': 'm', 'title': '공개', 'date': '2026-12-31'},
        ],
      });
      await h.service.undo({'batch_id': applied['batch_id']});
      expect(await visible(), before);
      // 연결도 돌아갔으니 다시 넣으면 새로 만들어요.
      final again = await h.put(plan([t('a')]));
      expect((again['summary']! as Json)['tasks_created'], 1);
    });

    test('갱신, 빼기, 순서 변경과 연결까지 원래대로 돌려요', () async {
      await h.put(
        plan([
          t('a', {'section': '준비'}),
          t('b', {
            'after': ['a'],
          }),
          t('c'),
        ]),
      );
      final before = await visible();
      final applied = await h.put(
        plan(
          [
            t('a', {'section': '새 구획', 'status': 'doing', 'note': '메모'}),
            t('b', {'after': <String>[], 'start': '2026-12-01', 'days': 2}),
            t('d', {
              'after': ['b'],
            }),
          ],
          remove: ['c'],
        ),
      );
      expect(await visible(), isNot(before));
      await h.restart();
      await h.service.undo({'batch_id': applied['batch_id']});
      expect(await visible(), before);
    });

    test('두 번 되돌려도 한 번만 되돌려요', () async {
      final batch = {
        'batch_id': (await h.put(plan([t('a')])))['batch_id'],
      };
      final first = await h.service.undo(batch);
      final after = h.dump();
      expect(await h.service.undo(batch), first);
      expect(h.dump(), after);
    });

    test('되돌린 미리 보기를 또 적용할 수는 없어요', () async {
      final request = {
        'preview_id': (await h.preview(plan([t('a')])))['preview_id'],
      };
      final applied = await h.service.apply(request);
      await h.service.undo({'batch_id': applied['batch_id']});
      await expectLater(h.service.apply(request), refuses('이미 되돌렸어요'));
    });

    Future<void> refusedAfter(
      Json applied,
      Future<void> Function() edit,
    ) async {
      await edit();
      final before = h.dump();
      await expectLater(
        h.service.undo({'batch_id': applied['batch_id']}),
        refuses('사라져요'),
      );
      expect(h.dump(), before);
    }

    test('사이에 사용자가 같은 칸을 고치면 전부 거절해요', () async {
      await h.put(plan([t('a'), t('b')]));
      final applied = await h.put(
        plan([
          t('a', {'status': 'doing'}),
          t('b', {'status': 'doing'}),
        ]),
      );
      await refusedAfter(
        applied,
        () async => h.userSet(await h.row('a'), {
          'status': 'completed',
          'workflow_state': 'completed',
        }),
      );
    });

    test('사용자가 다른 칸을 고친 것은 남기고 되돌려요', () async {
      await h.put(plan([t('a')]));
      final applied = await h.put(
        plan([
          t('a', {'status': 'doing'}),
        ]),
      );
      h.userSet(await h.row('a'), {'title': '내 제목'});
      await h.service.undo({'batch_id': applied['batch_id']});
      final a = await h.task('a');
      expect((a['title'], a['status']), ('내 제목', 'todo'));
    });

    test('만든 프로젝트에 사용자가 할 일을 넣었으면 거절해요', () async {
      final applied = await h.put(plan([t('a')]));
      await refusedAfter(applied, () async {
        h.userAddTask((await h.snapshot()).project!.id, '내 할 일');
      });
    });

    test('뒤에 넣은 계획이 있으면 그것부터 되돌려야 해요', () async {
      final first = await h.put(plan([t('a')]));
      final second = await h.put(
        plan([
          t('a', {'status': 'doing'}),
        ]),
      );
      await refusedAfter(first, () async {});
      await h.service.undo({'batch_id': second['batch_id']});
      await h.service.undo({'batch_id': first['batch_id']});
    });

    test('없는 묶음과 사용자 묶음은 되돌리지 않아요', () async {
      await h.put(plan([t('a')]));
      await expectLater(
        h.service.undo({'batch_id': 'nope'}),
        refuses('찾을 수 없'),
      );
      final users = h.userSet(await h.row('a'), {'title': '내 제목'});
      await expectLater(
        h.service.undo({'batch_id': users}),
        refuses('만든 묶음이 아니'),
      );
    });
  });

  group('읽기 전용과 보호', () {
    test('읽기 전용에서는 미리 보기와 읽기만 돼요', () async {
      final applied = await h.put(plan([t('a')]));
      await h.restart(canWrite: false);
      final before = h.dump();
      final preview = await h.preview(
        plan([
          t('a', {'status': 'done'}),
        ]),
      );
      expect(total(preview), 1);
      expect(preview['can_apply'], isFalse);
      await expectLater(
        h.service.apply({'preview_id': preview['preview_id']}),
        refuses('읽기 전용'),
      );
      await expectLater(
        h.service.undo({'batch_id': applied['batch_id']}),
        refuses('읽기 전용'),
      );
      expect(h.dump(), before);
    });

    test('다른 앱이 만든 DB는 열지 않아요', () {
      final path = '${h.path}.other';
      final sql = "ATTACH '$path' AS other; CREATE TABLE other.task (id TEXT)";
      h.sql(sql);
      final ids = Uuid7(now: () => h.time, random: Random(1));
      for (final readOnly in [true, false]) {
        expect(
          () => SqliteStore.open(path, ids: ids, readOnly: readOnly),
          throwsA(isA<NotATestStoreException>()),
        );
      }
    });

    test('메모 내용은 물어볼 때만 나와요', () async {
      await h.put(
        plan([
          t('a', {'note': '비밀 이야기'}),
        ]),
      );
      expect(
        '${await h.service.get({'source_key': 'test'})}',
        isNot(contains('비밀')),
      );
      h.userSet(await h.row('a'), {'notes': '사용자의 비밀'});
      expect(
        '${await h.preview(plan([
          t('a', {'note': '새 메모'}),
        ]))}',
        isNot(contains('비밀')),
      );
      expect('${await h.read()}', contains('사용자의 비밀'));
    });

    test('project_id로 읽으면 연결 없는 할 일도 id와 나와요', () async {
      await h.put(plan([t('a')]));
      final projectId = (await h.snapshot()).project!.id;
      final mine = h.userAddTask(projectId, '내 것');
      h.userConnect(mine, (await h.row('a')).id);
      final read = await h.service.get({'project_id': projectId});
      expect(read['source_key'], 'test');
      expect(tasksOf(read).map((t) => t['id']), contains(mine));
      expect(listOf(read, 'unlinked_dependencies').single['before_id'], mine);
      final empty = h.userAddProject('빈 것');
      expect((await h.service.get({'project_id': empty}))['tasks'], isEmpty);
      await expectLater(h.service.get({}), refuses('하나만'));
    });
  });
}
