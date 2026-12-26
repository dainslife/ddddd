import 'dart:io';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart' as raw;
import 'package:test/test.dart';
import 'package:wtd_plan/sqlite_store.dart';
import 'package:wtd_plan/wtd_plan.dart';

typedef Json = Map<String, Object?>;

/// 기획서에 있는 예제예요. 부를 때마다 새로 만들어서 마음껏 고쳐도 돼요.
Json examplePlan() => {
  'source_key': 'wtd-mcp',
  'project': {'title': 'wtd MCP'},
  'tasks': <Json>[
    {
      'key': 'spec',
      'title': '기획서 쓰기',
      'section': '준비',
      'start': '2026-12-26',
      'due': '2026-12-26',
      'status': 'done',
    },
    {
      'key': 'cloud',
      'title': '첫 버전 만들기',
      'section': '만들기',
      'start': '2026-12-27',
      'days': 3,
      'after': ['spec'],
    },
    {
      'key': 'mac',
      'title': 'wtd에 붙이기',
      'section': '만들기',
      'days': 2,
      'after': ['cloud'],
    },
  ],
  'milestones': <Json>[
    {'key': 'use', 'title': '실제로 써 보기', 'date': '2026-12-31'},
  ],
};

Json taskIn(Json plan, String key) =>
    (plan['tasks']! as List<Json>).singleWhere((t) => t['key'] == key);

Json plan(List<Json> tasks, {List<String>? remove, String title = '시험'}) => {
  'source_key': 'test',
  'project': {'title': title},
  'tasks': tasks,
  'remove': ?remove,
};

Matcher refuses(String text, {String? key}) => throwsA(
  isA<PlanException>().having(
    (e) => e.issues,
    'issues',
    contains(
      isA<PlanIssue>()
          .having((i) => '${i.problem} ${i.fix}', '글', contains(text))
          .having((i) => i.key, 'key', key ?? anything),
    ),
  ),
);

/// 파일 하나를 쓰는 저장소와 도구, 그리고 흉내 낸 사용자예요.
class Harness {
  Harness() {
    addTearDown(() async {
      await store.close();
      _dir.deleteSync(recursive: true);
    });
    _open();
  }

  final Directory _dir = Directory.systemTemp.createTempSync('wtd_plan_test');
  late final String path = '${_dir.path}/wtd.sqlite';
  DateTime time = DateTime.utc(2026, 12, 26, 9);
  late SqliteStore store;
  late PlanService service;
  late String Function() _newId;

  void _open({bool canWrite = true}) {
    final ids = Uuid7(now: () => time, random: Random(time.microsecond));
    _newId = ids.next;
    store = SqliteStore.open(path, ids: ids, readOnly: !canWrite);
    service = PlanService(
      store: store,
      now: () => time,
      newId: ids.next,
      canWrite: canWrite,
    );
  }

  /// 서버를 껐다 켠 것과 같아요.
  Future<void> restart({bool canWrite = true}) async {
    await store.close();
    time = time.add(const Duration(minutes: 1));
    _open(canWrite: canWrite);
  }

  Future<Json> preview(Json plan) => service.preview(plan);

  Future<Json> put(Json plan) async =>
      service.apply({'preview_id': (await preview(plan))['preview_id']});

  Future<Json> read([String sourceKey = 'test']) =>
      service.get({'source_key': sourceKey, 'include_notes': true});

  Future<PlanSnapshot> snapshot([String sourceKey = 'test']) =>
      store.read(PlanScope(sourceKey: sourceKey));

  Future<Json> task(String key, [String sourceKey = 'test']) async =>
      tasksOf(await read(sourceKey)).singleWhere((t) => t['key'] == key);

  Future<WtdRow> row(String key, [String sourceKey = 'test']) async {
    final snap = await snapshot(sourceKey);
    final link = snap.links.singleWhere(
      (l) => l.kind == LinkKind.task && l.key == key,
    );
    return snap.tasks[link.wtdId]!;
  }

  // ---- 사용자가 wtd에서 한 일 ----

  String userSet(WtdRow row, Json columns) =>
      store.userWrite(RowChange(row.entity, row.id, RowAction.update, columns));

  void userTrash(WtdRow row) =>
      store.userWrite(RowChange(row.entity, row.id, RowAction.trash));

  void userRestore(WtdRow row) =>
      store.userWrite(RowChange(row.entity, row.id, RowAction.restore));

  String userAdd(WtdEntity entity, Json columns) {
    final id = _newId();
    store.userWrite(RowChange(entity, id, RowAction.create, columns));
    return id;
  }

  String userAddTask(String projectId, String title, [Json more = const {}]) =>
      userAdd(WtdEntity.task, {
        'project_id': projectId,
        'title': title,
        'status': 'open',
        'workflow_state': 'unstarted',
        ...more,
      });

  String userAddProject(String title) =>
      userAdd(WtdEntity.project, newProjectColumns(title));

  String userConnect(String before, String after, {int lag = 0}) => userAdd(
    WtdEntity.dependency,
    {...newDependencyColumns(before, after), 'lag_days': lag},
  );

  /// 모든 표를 통째로 떠요. "저장소가 그대로"를 글자 그대로 견주는 데 써요.
  String dump() => dumpOf(path);

  void sql(String statement) {
    final db = raw.sqlite3.open(path);
    db.execute(statement);
    db.close();
  }
}

String dumpOf(String path) {
  final db = raw.sqlite3.open(path, mode: raw.OpenMode.readOnly);
  try {
    return [
      for (final table in [
        ...wtdTableNames.values,
        'plan_link',
        'plan_batch',
        'change_log',
      ])
        '$table: ${db.select('SELECT * FROM $table ORDER BY 1, 2, 3').rows}',
    ].join('\n');
  } finally {
    db.close();
  }
}

List<Json> tasksOf(Json plan) => (plan['tasks']! as List<Object?>).cast<Json>();

int total(Json result) => (result['summary']! as Json)['total_changes']! as int;

List<Json> listOf(Json result, String field) =>
    (result[field]! as List<Object?>).cast<Json>();
