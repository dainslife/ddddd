import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../core/changes.dart';
import '../core/ids.dart';
import '../core/snapshot.dart';
import '../wtd_rules.dart';
import 'plan_store.dart';

/// 이 파일은 우리 시험용 저장소가 아니에요.
class NotATestStoreException implements Exception {
  const NotATestStoreException();
}

/// 시험용 저장소예요. 진짜 wtd DB를 여는 용도가 아니라서, 다른 앱이 만든
/// 파일이면 손대지 않고 거절해요.
class SqliteStore implements PlanStore {
  SqliteStore._(this._db, this._ids);

  /// SQLite 파일 머리에 적는 표시예요("wtdP").
  static const _applicationId = 0x77746450;

  factory SqliteStore.open(
    String path, {
    required Uuid7 ids,
    bool readOnly = false,
  }) {
    final db = sqlite3.open(
      path,
      mode: readOnly ? OpenMode.readOnly : OpenMode.readWriteCreate,
    );
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      _prepare(db, readOnly: readOnly);
      return SqliteStore._(db, ids);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  final Database _db;
  final Uuid7 _ids;

  static bool _isOurs(Database db) =>
      db.select('PRAGMA application_id').single.values.single == _applicationId;

  static void _prepare(Database db, {required bool readOnly}) {
    if (_isOurs(db)) return;
    if (readOnly) throw const NotATestStoreException();
    db.execute('BEGIN IMMEDIATE');
    try {
      // 두 서버가 동시에 처음 열 수 있으니 잠근 뒤에 다시 봐요.
      if (!_isOurs(db)) {
        if (db.select('SELECT 1 FROM sqlite_master LIMIT 1').isNotEmpty) {
          throw const NotATestStoreException();
        }
        for (final MapEntry(key: entity, value: columns)
            in wtdColumns.entries) {
          db.execute(
            'CREATE TABLE ${wtdTableNames[entity]} (id TEXT PRIMARY KEY, '
            '${columns.entries.map((c) => '${c.key} ${c.value}').join(', ')})',
          );
        }
        db.execute('''
          CREATE TABLE plan_link (
            source_key TEXT NOT NULL,
            kind TEXT NOT NULL,
            key TEXT NOT NULL,
            wtd_id TEXT NOT NULL,
            last_values TEXT NOT NULL,
            PRIMARY KEY (source_key, kind, key)
          )''');
        db.execute('''
          CREATE TABLE plan_batch (
            id TEXT PRIMARY KEY,
            request_id TEXT NOT NULL UNIQUE,
            project_id TEXT NOT NULL,
            counts TEXT NOT NULL,
            undone_by TEXT
          )''');
        db.execute('''
          CREATE TABLE change_log (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            batch_id TEXT NOT NULL,
            source TEXT NOT NULL,
            entity TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            action TEXT NOT NULL,
            before TEXT,
            after TEXT,
            at TEXT NOT NULL
          )''');
        db.execute('CREATE INDEX change_log_batch ON change_log (batch_id)');
        db.execute('PRAGMA application_id = $_applicationId');
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  T _transaction<T>(String begin, T Function() body) {
    _db.execute(begin);
    try {
      final result = body();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> close() async => _db.close();

  // ---- 읽기 ----

  List<WtdRow> _rows(
    WtdEntity entity, [
    String where = '1',
    List<Object?> args = const [],
  ]) {
    final columns = wtdColumns[entity]!.keys;
    return [
      for (final row in _db.select(
        'SELECT * FROM ${wtdTableNames[entity]} WHERE $where ORDER BY id',
        args,
      ))
        WtdRow(entity, row['id'] as String, {
          for (final column in columns) column: row[column],
        }),
    ];
  }

  WtdRow? _row(WtdEntity entity, String id) =>
      _rows(entity, 'id = ?', [id]).firstOrNull;

  static PlanLink _linkOf(Row row) => PlanLink(
    sourceKey: row['source_key'] as String,
    kind: LinkKind.values.byName(row['kind'] as String),
    key: row['key'] as String,
    wtdId: row['wtd_id'] as String,
    last: jsonDecode(row['last_values'] as String) as Map<String, Object?>,
  );

  @override
  Future<PlanSnapshot> read(PlanScope scope) async =>
      _transaction('BEGIN', () => _snapshot(scope));

  @override
  Future<String> fingerprint(PlanScope scope) async =>
      (await read(scope)).fingerprint;

  PlanSnapshot _snapshot(PlanScope scope) {
    final links = scope.sourceKey == null
        ? const <PlanLink>[]
        : _db
              .select(
                'SELECT * FROM plan_link WHERE source_key = ? '
                'ORDER BY kind, key',
                [scope.sourceKey],
              )
              .map(_linkOf)
              .toList();
    Set<String> linked(LinkKind kind) => {
      for (final link in links)
        if (link.kind == kind) link.wtdId,
    };

    final projectId = scope.projectId ?? linked(LinkKind.project).firstOrNull;

    List<WtdRow> ofProject(WtdEntity entity, Set<String> alsoIds) => _rows(
      entity,
      '(project_id = ? AND deleted_at IS NULL) '
      'OR id IN (SELECT value FROM json_each(?))',
      [projectId, jsonEncode(alsoIds.toList())],
    );

    final tasks = ofProject(WtdEntity.task, {
      ...linked(LinkKind.task),
      ...scope.ids,
    });
    final title = scope.projectTitle;
    return PlanSnapshot(
      project: projectId == null ? null : _row(WtdEntity.project, projectId),
      sameTitleProjects: title == null
          ? const []
          : [
              for (final row in _rows(WtdEntity.project, 'deleted_at IS NULL'))
                if (row.isOpen &&
                    row.id != projectId &&
                    normalizeTitle(row.title) == normalizeTitle(title))
                  row,
            ],
      projectSourceKeys: [
        for (final row in _db.select(
          "SELECT source_key FROM plan_link WHERE kind = 'project' "
          'AND wtd_id = ? ORDER BY source_key',
          [projectId],
        ))
          row['source_key'] as String,
      ],
      links: links,
      headings: ofProject(WtdEntity.heading, linked(LinkKind.section)),
      tasks: tasks,
      dependencies: _dependenciesAround({
        for (final task in tasks) task.id,
      }, linked(LinkKind.dependency)),
      milestones: ofProject(WtdEntity.milestone, {
        ...linked(LinkKind.milestone),
        ...scope.ids,
      }),
    );
  }

  /// 할 일에서 순서를 따라 닿는 것을 모두 모아요.
  List<WtdRow> _dependenciesAround(Set<String> taskIds, Set<String> linkedIds) {
    final live = _rows(WtdEntity.dependency, 'deleted_at IS NULL');
    final reached = {...taskIds};
    final found = <String, WtdRow>{};
    var grew = true;
    while (grew) {
      grew = false;
      for (final row in live) {
        if (found.containsKey(row.id)) continue;
        final before = row.text('predecessor_id')!;
        final after = row.text('successor_id')!;
        if (reached.contains(before) || reached.contains(after)) {
          reached.addAll([before, after]);
          found[row.id] = row;
          grew = true;
        }
      }
    }
    for (final id in linkedIds) {
      if (found.containsKey(id)) continue;
      if (_row(WtdEntity.dependency, id) case final row?) found[id] = row;
    }
    return found.values.toList();
  }

  // ---- 쓰기 ----

  static BatchReceipt _receipt(Row row) => BatchReceipt(
    batchId: row['id'] as String,
    projectId: row['project_id'] as String,
    counts: (jsonDecode(row['counts'] as String) as Map<String, Object?>)
        .cast<String, int>(),
    isUndone: row['undone_by'] != null,
  );

  BatchReceipt? _findBatch(String requestId) {
    final rows = _db.select('SELECT * FROM plan_batch WHERE request_id = ?', [
      requestId,
    ]);
    return rows.isEmpty ? null : _receipt(rows.single);
  }

  @override
  Future<BatchReceipt?> findBatch(String requestId) async =>
      _findBatch(requestId);

  @override
  Future<BatchReceipt> writeBatch(
    ChangeSet changes, {
    required String requestId,
    required PlanScope scope,
    required String expectedFingerprint,
  }) async => _transaction('BEGIN IMMEDIATE', () {
    if (_findBatch(requestId) case final already?) return already;
    if (_snapshot(scope).fingerprint != expectedFingerprint) {
      throw const StaleSnapshotException();
    }
    final batchId = _ids.next();
    _db.execute(
      'INSERT INTO plan_batch (id, request_id, project_id, counts) '
      'VALUES (?, ?, ?, ?)',
      [batchId, requestId, changes.projectId, jsonEncode(changes.counts)],
    );
    for (final change in changes.rows) {
      _writeRow(change, batchId, agentSource);
    }
    for (final link in changes.links) {
      _writeLink(link, batchId);
    }
    return BatchReceipt(
      batchId: batchId,
      projectId: changes.projectId,
      counts: changes.counts,
    );
  });

  String _now() => _ids.now().toUtc().toIso8601String();

  void _writeRow(RowChange change, String batchId, String source) {
    final table = wtdTableNames[change.entity]!;
    final columns = wtdColumns[change.entity]!.keys;
    final before = _row(change.entity, change.id);
    final Map<String, Object?> values;
    if (change.action == RowAction.create) {
      values = {for (final column in columns) column: change.set[column]};
      _db.execute(
        'INSERT INTO $table (id, ${columns.join(', ')}) '
        'VALUES (?${', ?' * columns.length})',
        [change.id, ...values.values],
      );
    } else {
      values = {
        ...change.set,
        if (change.action == RowAction.trash) deletedAtColumn: _now(),
        if (change.action == RowAction.restore) deletedAtColumn: null,
      };
      _update(change.entity, change.id, values);
    }
    _log(
      batchId: batchId,
      source: source,
      entity: change.entity.name,
      id: change.id,
      action: change.action.name,
      before: before == null || change.action == RowAction.create
          ? null
          : {for (final column in values.keys) column: before.fields[column]},
      after: values,
    );
  }

  void _update(WtdEntity entity, String id, Map<String, Object?> values) {
    if (values.keys.any((name) => !wtdColumns[entity]!.containsKey(name))) {
      throw ArgumentError('모르는 칸이에요: ${values.keys.join(', ')}');
    }
    _db.execute(
      'UPDATE ${wtdTableNames[entity]} '
      'SET ${values.keys.map((name) => '$name = ?').join(', ')} WHERE id = ?',
      [...values.values, id],
    );
    if (_db.updatedRows != 1) throw StateError('바꿀 줄이 없어요.');
  }

  static const _linkEntity = 'plan_link';

  void _writeLink(LinkChange change, String batchId) {
    final target = (change.after ?? change.before)!;
    _putLink(target, change.after);
    _log(
      batchId: batchId,
      source: agentSource,
      entity: _linkEntity,
      id: target.wtdId,
      action: change.after == null ? 'delete' : 'put',
      before: change.before?.toJson(),
      after: change.after?.toJson(),
    );
  }

  void _putLink(PlanLink at, PlanLink? value) {
    if (value == null) {
      _db.execute(
        'DELETE FROM plan_link WHERE source_key = ? AND kind = ? AND key = ?',
        [at.sourceKey, at.kind.name, at.key],
      );
    } else {
      _db.execute(
        'INSERT OR REPLACE INTO plan_link '
        '(source_key, kind, key, wtd_id, last_values) VALUES (?, ?, ?, ?, ?)',
        [
          value.sourceKey,
          value.kind.name,
          value.key,
          value.wtdId,
          jsonEncode(value.last),
        ],
      );
    }
  }

  void _log({
    required String batchId,
    required String source,
    required String entity,
    required String id,
    required String action,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
  }) => _db.execute(
    'INSERT INTO change_log '
    '(batch_id, source, entity, entity_id, action, before, after, at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [
      batchId, source, entity, id, action, //
      before == null ? null : jsonEncode(before),
      after == null ? null : jsonEncode(after),
      _now(),
    ],
  );

  // ---- 되돌리기 ----

  @override
  Future<BatchReceipt> undoBatch(
    String batchId,
  ) async => _transaction('BEGIN IMMEDIATE', () {
    final batches = _db.select('SELECT * FROM plan_batch WHERE id = ?', [
      batchId,
    ]);
    if (batches.isEmpty) {
      final known = _db.select(
        'SELECT 1 FROM change_log WHERE batch_id = ? LIMIT 1',
        [batchId],
      ).isNotEmpty;
      throw UndoRefusedException(
        known ? UndoRefusal.notOurs : UndoRefusal.notFound,
      );
    }
    final receipt = _receipt(batches.single);
    if (receipt.isUndone) return receipt;

    final log = _db.select(
      'SELECT * FROM change_log WHERE batch_id = ? ORDER BY seq DESC',
      [batchId],
    );
    Map<String, Object?>? decode(Object? json) => json == null
        ? null
        : jsonDecode(json as String) as Map<String, Object?>;

    // 먼저 전부 견줘 보고, 하나라도 달라졌으면 손대지 않아요.
    final conflicts = <Map<String, Object?>>[];
    final reverted = <(String, String)>{};
    final created = <(WtdEntity, String)>{};
    final checked = <(String, String, String)>{};
    for (final entry in log) {
      final name = entry['entity'] as String;
      final id = entry['entity_id'] as String;
      final before = decode(entry['before']);
      final after = decode(entry['after']);
      if (name == _linkEntity) {
        final link = PlanLink.fromJson((after ?? before)!);
        // 한 묶음이 같은 연결을 지우고 다시 넣을 수 있어요. 마지막 것만 봐요.
        if (!checked.add((link.sourceKey, link.kind.name, link.key))) continue;
        final now = _db
            .select(
              'SELECT * FROM plan_link '
              'WHERE source_key = ? AND kind = ? AND key = ?',
              [link.sourceKey, link.kind.name, link.key],
            )
            .map(_linkOf)
            .firstOrNull;
        final same = after == null
            ? now == null
            : now != null && now.sameAs(PlanLink.fromJson(after));
        if (!same) {
          conflicts.add({'kind': 'link', 'key': link.key, 'id': link.wtdId});
        }
        continue;
      }
      final entity = WtdEntity.values.byName(name);
      final row = _row(entity, id);
      if (entry['action'] == RowAction.create.name) created.add((entity, id));
      for (final MapEntry(key: column, :value) in after!.entries) {
        // 같은 칸을 두 번 썼으면 나중 값(먼저 읽힌 것)만 견줘요.
        if (!reverted.add((id, column))) continue;
        if (row == null || row.fields[column] != value) {
          conflicts.add({'kind': name, 'id': id, 'column': column});
        }
      }
    }
    for (final (entity, column, target) in wtdReferences) {
      for (final (createdEntity, id) in created) {
        if (createdEntity != target) continue;
        for (final row in _rows(entity, '$column = ? AND deleted_at IS NULL', [
          id,
        ])) {
          // 이 묶음이 만들거나 옮긴 것이면 함께 되돌아가니 괜찮아요.
          if (reverted.contains((row.id, column))) continue;
          conflicts.add({'kind': entity.name, 'id': row.id, 'column': column});
        }
      }
    }
    if (conflicts.isNotEmpty) {
      throw UndoRefusedException(
        UndoRefusal.changedSince,
        conflicts: conflicts,
      );
    }

    final undoId = _ids.next();
    for (final entry in log) {
      final name = entry['entity'] as String;
      final id = entry['entity_id'] as String;
      final before = decode(entry['before']);
      final after = decode(entry['after']);
      if (name == _linkEntity) {
        final link = PlanLink.fromJson((after ?? before)!);
        _putLink(link, before == null ? null : PlanLink.fromJson(before));
      } else {
        // 만든 것을 되돌릴 때도 지우지 않고 휴지통으로 보내요.
        _update(
          WtdEntity.values.byName(name),
          id,
          before ?? {deletedAtColumn: _now()},
        );
      }
      _log(
        batchId: undoId,
        source: agentSource,
        entity: name,
        id: id,
        action: 'undo',
        before: after,
        after: before,
      );
    }
    _db.execute('UPDATE plan_batch SET undone_by = ? WHERE id = ?', [
      undoId,
      batchId,
    ]);
    return BatchReceipt(
      batchId: receipt.batchId,
      projectId: receipt.projectId,
      counts: receipt.counts,
      isUndone: true,
    );
  });

  // ---- 시험에서 사용자를 흉내 내기 ----

  /// 사용자가 wtd 화면에서 한 일을 흉내 내요. 시험과 예제에서만 써요.
  String userWrite(RowChange change) {
    final batchId = _ids.next();
    _transaction(
      'BEGIN IMMEDIATE',
      () => _writeRow(change, batchId, userSource),
    );
    return batchId;
  }
}
