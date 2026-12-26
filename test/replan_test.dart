import 'package:test/test.dart';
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

  group('예제', () {
    test('할 일 3개, 순서 2개, 마일스톤 1개가 생겨요', () async {
      final result = await h.put(examplePlan());
      final summary = result['summary']! as Json;
      expect(summary['projects_created'], 1);
      expect(summary['sections_created'], 2);
      expect(summary['tasks_created'], 3);
      expect(summary['dependencies_added'], 2);
      expect(summary['milestones_created'], 1);
      expect(result['batch_id'], isNotNull);

      final mac = await h.task('mac', 'wtd-mcp');
      expect((mac['start'], mac['due']), ('2026-12-29', '2026-12-30'));
      final cloud = await h.task('cloud', 'wtd-mcp');
      expect((cloud['start'], cloud['due']), ('2026-12-27', '2026-12-29'));
      final spec = await h.row('spec', 'wtd-mcp');
      expect(spec.fields['status'], 'completed');
      expect(spec.fields['workflow_state'], 'completed');
    });

    test('똑같이 다시 넣으면 변경이 0개이고 아무것도 안 써요', () async {
      await h.put(examplePlan());
      await h.restart();
      final before = h.dump();
      final preview = await h.preview(examplePlan());
      expect(total(preview), 0);
      expect(preview['changes'], isEmpty);
      expect(preview['kept_user_edits'], isEmpty);
      final again = await h.service.apply({
        'preview_id': preview['preview_id'],
      });
      expect(again['batch_id'], isNull);
      expect(h.dump(), before);
    });

    test('cloud만 done으로 바꾸면 그 할 일만 바뀌어요(껐다 켜도)', () async {
      await h.put(examplePlan());
      await h.restart();
      final next = examplePlan();
      taskIn(next, 'cloud')['status'] = 'done';
      final preview = await h.preview(next);
      expect(total(preview), 1);
      final change = listOf(preview, 'changes').single;
      expect(change['key'], 'cloud');
      expect(change['fields'], {
        'status': {'from': 'todo', 'to': 'done'},
      });
      await h.service.apply({'preview_id': preview['preview_id']});
      await h.restart();
      expect((await h.task('cloud', 'wtd-mcp'))['status'], 'done');
      expect(tasksOf(await h.read('wtd-mcp')), hasLength(3));
      expect(total(await h.preview(next)), 0);
    });

    test('get_plan 결과를 그대로 다시 보내도 변경이 0개예요', () async {
      await h.put(examplePlan());
      final read = await h.read('wtd-mcp');
      expect(total(await h.preview(read)), 0);
    });
  });

  group('날짜 계산', () {
    test('앞 할 일이 여럿이면 가장 늦게 끝나는 날에 시작해요', () async {
      await h.put(
        plan([
          t('c', {
            'days': 1,
            'after': ['a', 'b'],
          }),
          t('a', {'start': '2026-12-01', 'days': 2}),
          t('b', {'start': '2026-12-01', 'days': 5}),
        ]),
      );
      expect((await h.task('c'))['start'], '2026-12-05');
    });

    test('근거가 없으면 비워 두고 알려요', () async {
      final preview = await h.preview(
        plan([
          t('a'),
          t('b', {
            'days': 2,
            'after': ['a'],
          }),
          t('c', {'days': 2}),
        ]),
      );
      expect(
        listOf(preview, 'warnings').map((w) => w['key']),
        containsAll(['b', 'c']),
      );
      await h.service.apply({'preview_id': preview['preview_id']});
      expect((await h.task('b')).containsKey('start'), isFalse);
      expect((await h.task('c')).containsKey('due'), isFalse);
    });

    test('계획에 있는 앞 할 일은 사용자가 옮겨도 계획 값으로 계산해요', () async {
      final p = plan([
        t('a', {'start': '2026-12-01', 'days': 3}),
        t('b', {
          'days': 2,
          'after': ['a'],
        }),
      ]);
      await h.put(p);
      h.userSet(await h.row('a'), {'due_date': '2026-12-20'});
      final preview = await h.preview(p);
      expect(total(preview), 0);
      expect((await h.task('b'))['start'], '2026-12-03');
      // 대신 겹친다고 알려요.
      expect(listOf(preview, 'warnings').single['key'], 'b');
    });

    test('계획에 없는 앞 할 일은 지금 값으로 계산해요', () async {
      await h.put(
        plan([
          t('a', {'start': '2026-12-01', 'days': 3}),
        ]),
      );
      h.userSet(await h.row('a'), {'due_date': '2026-12-20'});
      await h.put(
        plan([
          t('b', {
            'days': 2,
            'after': ['a'],
          }),
        ]),
      );
      expect((await h.task('b'))['start'], '2026-12-20');
    });

    test('앞 일이 끝나기 전에 시작하면 막지 않고 알려요', () async {
      final preview = await h.preview(
        plan([
          t('a', {'start': '2026-12-01', 'days': 5}),
          t('b', {
            'start': '2026-12-02',
            'days': 1,
            'after': ['a'],
          }),
        ]),
      );
      expect(preview['can_apply'], isTrue);
      expect(listOf(preview, 'warnings').single['key'], 'b');
    });

    test('한쪽만 적어 앞뒤가 뒤집히면 오류예요', () async {
      await h.put(
        plan([
          t('a', {'start': '2026-12-10', 'days': 3}),
        ]),
      );
      expect(
        h.preview(
          plan([
            t('a', {'due': '2026-12-01'}),
          ]),
        ),
        refuses('함께 적어요', key: 'a'),
      );
    });
  });

  group('사용자가 고친 것을 지켜요', () {
    test('옮긴 날짜, 완료, 휴지통, 직접 이은 순서가 남아요', () async {
      final p = plan([
        t('a', {'start': '2026-12-01', 'days': 2}),
        t('b', {'start': '2026-12-05', 'days': 2}),
        t('c'),
        t('d', {
          'after': ['a'],
        }),
      ]);
      await h.put(p);
      final [a, b, c, d] = [
        for (final key in ['a', 'b', 'c', 'd']) await h.row(key),
      ];
      h.userSet(a, {'start_date': '2026-12-02', 'due_date': '2026-12-04'});
      h.userSet(b, {'status': 'completed', 'workflow_state': 'completed'});
      h.userTrash(c);
      final edge = h.userConnect(b.id, d.id);

      await h.restart();
      expect(total(await h.preview(p)), 0);
      // 계획도 같은 칸을 바꿔서 부딪치게 해요.
      final next = plan([
        t('a', {'start': '2026-12-10', 'days': 2}),
        t('b', {'start': '2026-12-05', 'days': 2, 'status': 'doing'}),
        t('c', {'status': 'doing'}),
        t('d', {'after': <String>[]}),
      ]);
      final preview = await h.preview(next);
      expect(
        listOf(preview, 'kept_user_edits').map((k) => (k['key'], k['field'])),
        containsAll([
          ('a', 'start'),
          ('a', 'due'),
          ('b', 'status'),
          ('c', 'deleted'),
        ]),
      );
      await h.service.apply({'preview_id': preview['preview_id']});

      expect((await h.row('a')).fields['start_date'], '2026-12-02');
      expect((await h.row('b')).fields['status'], 'completed');
      expect((await h.row('c')).isDeleted, isTrue);
      final snap = await h.snapshot();
      final live = snap.dependencies.values.where((d) => !d.isDeleted);
      expect(live.single.id, edge, reason: '우리가 이은 것만 빠져요');
      expect(tasksOf(await h.read()), hasLength(3));
    });

    test('사용자가 안 건드린 칸은 계획대로 바뀌어요', () async {
      await h.put(
        plan([
          t('a', {'start': '2026-12-01', 'days': 2}),
        ]),
      );
      h.userSet(await h.row('a'), {'title': '내가 고친 제목'});
      await h.put(
        plan([
          {'key': 'a', 'title': '새 제목', 'start': '2026-12-03', 'days': 2},
        ]),
      );
      final a = await h.task('a');
      expect(a['title'], '내가 고친 제목');
      expect((a['start'], a['due']), ('2026-12-03', '2026-12-04'));
    });

    test('사용자가 계획과 같은 값으로 고치면 다음부터는 계획을 따라요', () async {
      await h.put(
        plan([
          t('a', {'status': 'todo'}),
        ]),
      );
      h.userSet(await h.row('a'), {'workflow_state': 'started'});
      final preview = await h.preview(
        plan([
          t('a', {'status': 'doing'}),
        ]),
      );
      expect(preview['kept_user_edits'], isEmpty);
      expect(total(preview), 0);
      await h.service.apply({'preview_id': preview['preview_id']});
      await h.put(
        plan([
          t('a', {'status': 'done'}),
        ]),
      );
      expect((await h.task('a'))['status'], 'done');
    });

    test('완료된 할 일은 우리가 완료했어도 다시 열지 않아요', () async {
      await h.put(
        plan([
          t('a', {'status': 'done'}),
        ]),
      );
      final preview = await h.preview(
        plan([
          t('a', {'status': 'todo'}),
        ]),
      );
      expect(total(preview), 0);
      expect(
        listOf(preview, 'kept_user_edits').single['reason'],
        'completed_not_reopened',
      );
    });

    test('끊은 순서는 다시 잇지 않아요', () async {
      final p = plan([
        t('a'),
        t('b', {
          'after': ['a'],
        }),
      ]);
      await h.put(p);
      h.userTrash((await h.snapshot()).dependencies.values.single);
      final preview = await h.preview(p);
      expect(total(preview), 0);
      expect(listOf(preview, 'kept_user_edits').single['field'], 'after');
    });

    test('끊은 순서는 날짜 계산의 근거로도 쓰지 않아요', () async {
      await h.put(
        plan([
          t('d', {'start': '2026-12-01', 'days': 2}),
          t('f', {
            'days': 3,
            'after': ['d'],
          }),
          t('b'),
        ]),
      );
      h.userTrash((await h.snapshot()).dependencies.values.single);
      // 끊은 d → f까지 세면 b → d → f → b로 도는 계획이에요.
      final p = plan([
        t('b', {
          'days': 1,
          'after': ['f'],
        }),
        t('d', {
          'days': 1,
          'after': ['b'],
        }),
        t('f', {'days': 3}),
      ]);
      await h.put(p);
      expect((await h.task('b'))['start'], '2026-12-04');
      expect(total(await h.preview(p)), 0);
    });

    test('휴지통까지 비워도 다시 만들지 않아요', () async {
      await h.put(plan([t('a')]));
      final a = await h.row('a');
      h.sql("DELETE FROM task WHERE id = '${a.id}'");
      expect(total(await h.preview(plan([t('a')]))), 0);
    });

    test('날짜 한쪽을 옮겨서 앞뒤가 뒤집히게 되면 사용자 날짜를 지켜요', () async {
      await h.put(
        plan([
          t('a', {'start': '2026-12-01', 'due': '2026-12-10'}),
        ]),
      );
      h.userSet(await h.row('a'), {'start_date': '2026-12-08'});
      final preview = await h.preview(
        plan([
          t('a', {'start': '2026-12-01', 'due': '2026-12-05'}),
        ]),
      );
      expect(total(preview), 0);
      expect(
        listOf(preview, 'kept_user_edits').map((k) => k['reason']),
        contains('would_invert_dates'),
      );
    });

    test('구획 이름을 바꿔도 새 할 일이 그 구획으로 들어가요', () async {
      await h.put(
        plan([
          t('a', {'section': '준비'}),
        ]),
      );
      final heading = (await h.snapshot()).headings.values.single;
      h.userSet(heading, {'title': '시작하기'});
      final result = await h.put(
        plan([
          t('a', {'section': '준비'}),
          t('b', {'section': '준비'}),
        ]),
      );
      expect((result['summary']! as Json)['sections_created'], 0);
      expect((await h.task('b'))['section'], '시작하기');
    });

    test('지운 구획은 다시 만들지 않아요', () async {
      final p = plan([
        t('a', {'section': '준비'}),
      ]);
      await h.put(p);
      h.userSet(await h.row('a'), {'heading_id': null});
      h.userTrash((await h.snapshot()).headings.values.single);
      expect(total(await h.preview(p)), 0);
      final more = await h.preview(
        plan([
          t('b', {'section': '준비'}),
        ]),
      );
      expect((more['summary']! as Json)['sections_created'], 0);
      expect(listOf(more, 'warnings').single['key'], 'b');
    });

    test('반복 할 일은 읽기만 해요', () async {
      await h.put(plan([t('a'), t('b')]));
      h.userSet(await h.row('a'), {'recurrence_rule': 'FREQ=DAILY'});
      final preview = await h.preview(
        plan([
          t('a', {'status': 'done'}),
          t('b', {
            'after': ['a'],
          }),
        ]),
      );
      expect(total(preview), 0);
      expect(listOf(preview, 'warnings'), hasLength(2));
      expect(
        total(
          await h.preview({
            'source_key': 'test',
            'remove': ['a'],
          }),
        ),
        0,
      );
    });
  });

  group('같은 제목', () {
    late String projectId;
    late String existing;
    setUp(() {
      projectId = h.userAddProject('시험');
      existing = h.userAddTask(projectId, '장보기', {'start_date': '2026-12-01'});
    });

    test('프로젝트 제목이 같으면 멈춰요', () async {
      final preview = await h.preview(plan([t('a')]));
      expect(preview['can_apply'], isFalse);
      expect(listOf(preview, 'possible_duplicates').single['kind'], 'project');
      final before = h.dump();
      await expectLater(
        h.service.apply({'preview_id': preview['preview_id']}),
        refuses('같은 제목'),
      );
      expect(h.dump(), before);
    });

    Json into(List<Json> tasks) => {
      'source_key': 'test',
      'project': {'id': projectId},
      'tasks': tasks,
    };

    test('할 일 제목이 같으면 멈추고, id를 주면 이어져요', () async {
      final stop = await h.preview(
        into([
          {'key': 'shop', 'title': ' 장보기 '},
        ]),
      );
      expect(stop['can_apply'], isFalse);
      final found = listOf(stop, 'possible_duplicates').single;
      expect(listOf(found, 'existing').single['id'], existing);

      final linked = into([
        {'key': 'shop', 'title': '장보기', 'id': existing, 'status': 'doing'},
      ]);
      await h.put(linked);
      expect(tasksOf(await h.read()).single['id'], existing);
      expect((await h.task('shop'))['status'], 'doing');
      // 다음부터는 id 없이도 이어져요.
      expect(
        total(
          await h.preview(
            into([
              {'key': 'shop', 'title': '장보기'},
            ]),
          ),
        ),
        0,
      );
    });

    test('allow_duplicate를 주면 새로 만들어요', () async {
      await h.put(
        into([
          {'key': 'shop', 'title': '장보기', 'allow_duplicate': true},
        ]),
      );
      expect(tasksOf(await h.read()), hasLength(2));
    });

    test('key를 바꿔 보내도 두 벌이 되지 않게 멈춰요', () async {
      await h.put(into([t('old')]));
      final preview = await h.preview(
        into([
          {'key': 'new', 'title': '할 일 old'},
        ]),
      );
      final found = listOf(preview, 'possible_duplicates').single;
      expect(listOf(found, 'existing').single['key'], 'old');
    });

    test('마일스톤도 같은 제목이면 멈춰요', () async {
      h.userAdd(WtdEntity.milestone, {
        'project_id': projectId,
        'title': '공개',
        'date': '2026-12-31',
      });
      final preview = await h.preview({
        ...into([]),
        'milestones': [
          {'key': 'm', 'title': '공개', 'date': '2026-12-31'},
        ],
      });
      expect(preview['can_apply'], isFalse);
    });

    test('다른 프로젝트의 id나 없는 id는 거절해요', () async {
      final other = h.userAddTask(h.userAddProject('딴 일'), '딴 할 일');
      expect(
        h.preview(
          into([
            t('a', {'id': other}),
          ]),
        ),
        refuses('다른 프로젝트'),
      );
      expect(
        h.preview(
          into([
            t('a', {'id': 'nope'}),
          ]),
        ),
        refuses('찾을 수 없'),
      );
    });
  });

  group('빼기와 비우기', () {
    test('계획에 없는 할 일은 그대로 두고 알리기만 해요', () async {
      await h.put(plan([t('a'), t('b')]));
      final snap = await h.snapshot();
      final mine = h.userAddTask(snap.project!.id, '내가 만든 것');
      final preview = await h.preview(plan([t('a')]));
      expect(total(preview), 0);
      expect(
        listOf(preview, 'not_in_plan').map((e) => e['key'] ?? e['id']),
        unorderedEquals(['b', mine]),
      );
    });

    test('remove에 적은 연결된 할 일만 휴지통으로 가요', () async {
      await h.put(plan([t('a'), t('b')]));
      await h.put({
        'source_key': 'test',
        'remove': ['b'],
      });
      expect(tasksOf(await h.read()).single['key'], 'a');
      expect((await h.row('b')).isDeleted, isTrue);
      expect(
        h.preview({
          'source_key': 'test',
          'remove': ['z'],
        }),
        refuses('이 key로 넣은 할 일이 없어요', key: 'z'),
      );
    });

    test('우리가 뺀 것을 다시 넣으면 새로 만들지 않고 되살려요', () async {
      await h.put(plan([t('a')]));
      final id = (await h.row('a')).id;
      await h.put({
        'source_key': 'test',
        'remove': ['a'],
      });
      final result = await h.put(
        plan([
          t('a', {'status': 'doing'}),
        ]),
      );
      expect((result['summary']! as Json)['tasks_restored'], 1);
      expect((await h.task('a'))['id'], id);
    });

    test('우리가 뺐는데 사용자가 되살린 것은 또 빼지 않아요', () async {
      await h.put(plan([t('a')]));
      await h.put({
        'source_key': 'test',
        'remove': ['a'],
      });
      h.userRestore(await h.row('a'));
      final preview = await h.preview({
        'source_key': 'test',
        'remove': ['a'],
      });
      expect(total(preview), 0);
      expect(preview['kept_user_edits'], hasLength(1));
    });

    test('하위가 남는 할 일은 뺄 수 없어요', () async {
      await h.put(
        plan([
          t('a'),
          t('b', {'parent': 'a'}),
        ]),
      );
      expect(
        h.preview({
          'source_key': 'test',
          'remove': ['a'],
        }),
        refuses('하위', key: 'a'),
      );
      await h.put({
        'source_key': 'test',
        'remove': ['a', 'b'],
      });
      expect(tasksOf(await h.read()), isEmpty);
    });

    test('안 적은 칸은 그대로이고 null은 비워요', () async {
      await h.put(
        plan([
          t('a', {
            'start': '2026-12-01',
            'days': 2,
            'note': '메모',
            'section': '준비',
          }),
        ]),
      );
      await h.put(
        plan([
          {'key': 'a', 'due': null, 'section': null},
        ]),
      );
      final a = await h.task('a');
      expect(a['start'], '2026-12-01');
      expect(a['note'], '메모');
      expect(a.containsKey('due'), isFalse);
      expect(a.containsKey('section'), isFalse);
    });

    test('휴지통에 있는 프로젝트에는 넣지 않아요', () async {
      await h.put(plan([t('a')]));
      h.userTrash((await h.snapshot()).project!);
      expect(h.preview(plan([t('a')])), refuses('휴지통'));
    });
  });

  group('순서와 하위', () {
    test('after를 줄이면 우리 순서만 빠지고, 안 적으면 그대로예요', () async {
      await h.put(
        plan([
          t('a'),
          t('b'),
          t('c', {
            'after': ['a', 'b'],
          }),
        ]),
      );
      expect(total(await h.preview(plan([t('c')]))), 0);
      await h.put(
        plan([
          t('c', {
            'after': ['b'],
          }),
        ]),
      );
      expect((await h.task('c'))['after'], ['b']);
    });

    test('사용자가 이은 순서와 합쳐 고리가 되면 거절해요', () async {
      await h.put(plan([t('a'), t('b'), t('c')]));
      h.userConnect((await h.row('a')).id, (await h.row('b')).id);
      final mid = h.userAddTask(h.userAddProject('딴 곳'), '사이');
      h.userConnect((await h.row('b')).id, mid);
      h.userConnect(mid, (await h.row('c')).id);
      expect(
        h.preview(
          plan([
            t('a', {
              'after': ['c'],
            }),
          ]),
        ),
        refuses('고리'),
      );
    });

    test('모르는 key와 마일스톤 key는 앞 할 일이 될 수 없어요', () async {
      expect(
        h.preview(
          plan([
            t('a', {
              'after': ['ghost'],
            }),
          ]),
        ),
        refuses('"ghost"', key: 'a'),
      );
      expect(
        h.preview({
          ...plan([
            t('a', {
              'after': ['m'],
            }),
          ]),
          'milestones': [
            {'key': 'm', 'title': '공개', 'date': '2026-12-31'},
          ],
        }),
        refuses('마일스톤', key: 'a'),
      );
    });

    test('하위 할 일을 만들고, wtd에서 두 단계가 되는 것은 거절해요', () async {
      await h.put(
        plan([
          t('child', {'parent': 'top'}),
          t('top'),
        ]),
      );
      expect((await h.task('child'))['parent'], 'top');
      expect(
        h.preview(
          plan([
            t('deep', {'parent': 'child'}),
          ]),
        ),
        refuses('두 단계', key: 'deep'),
      );
      expect(
        h.preview(
          plan([
            t('top', {'parent': 'new'}),
            t('new'),
          ]),
        ),
        refuses('두 단계', key: 'top'),
      );
    });
  });
}
