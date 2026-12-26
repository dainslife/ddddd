/// wtd에 대한 가정은 모두 이 파일에 있어요.
///
/// 맥에서 실제 wtd와 다른 점을 찾으면 여기와 `docs/wtd-assumptions.md`를
/// 함께 고쳐요. 다른 파일은 여기 적힌 이름과 함수만 써요.
library;

/// wtd에서 이 기능이 읽고 쓰는 다섯 가지예요.
enum WtdEntity { project, heading, task, dependency, milestone }

/// 표 이름이에요.
const wtdTableNames = {
  WtdEntity.project: 'project',
  WtdEntity.heading: 'heading',
  WtdEntity.task: 'task',
  WtdEntity.dependency: 'task_dependency',
  WtdEntity.milestone: 'milestone',
};

/// 표마다 있는 칸과 SQLite 형식이에요. `id`는 모든 표에 있어요.
const wtdColumns = {
  WtdEntity.project: {
    'title': 'TEXT NOT NULL',
    'status': 'TEXT NOT NULL',
    'start_date': 'TEXT',
    'due_date': 'TEXT',
    'deleted_at': 'TEXT',
  },
  WtdEntity.heading: {
    'project_id': 'TEXT NOT NULL',
    'title': 'TEXT NOT NULL',
    'deleted_at': 'TEXT',
  },
  WtdEntity.task: {
    'project_id': 'TEXT',
    'heading_id': 'TEXT',
    'parent_task_id': 'TEXT',
    'title': 'TEXT NOT NULL',
    'notes': 'TEXT',
    'status': 'TEXT NOT NULL',
    'workflow_state': 'TEXT NOT NULL',
    'start_date': 'TEXT',
    'due_date': 'TEXT',
    'recurrence_rule': 'TEXT',
    'deleted_at': 'TEXT',
  },
  WtdEntity.dependency: {
    'predecessor_id': 'TEXT NOT NULL',
    'successor_id': 'TEXT NOT NULL',
    'type': 'TEXT NOT NULL',
    'lag_days': 'INTEGER NOT NULL',
    'deleted_at': 'TEXT',
  },
  WtdEntity.milestone: {
    'project_id': 'TEXT NOT NULL',
    'title': 'TEXT NOT NULL',
    'date': 'TEXT NOT NULL',
    'deleted_at': 'TEXT',
  },
};

/// 어느 칸이 어느 표를 가리키는지예요. 되돌리기가 남의 것을 끊지 않는지
/// 볼 때 써요.
const wtdReferences = [
  (WtdEntity.heading, 'project_id', WtdEntity.project),
  (WtdEntity.task, 'project_id', WtdEntity.project),
  (WtdEntity.milestone, 'project_id', WtdEntity.project),
  (WtdEntity.task, 'heading_id', WtdEntity.heading),
  (WtdEntity.task, 'parent_task_id', WtdEntity.task),
  (WtdEntity.dependency, 'predecessor_id', WtdEntity.task),
  (WtdEntity.dependency, 'successor_id', WtdEntity.task),
];

/// 지우기는 이 칸에 시각을 적는 것뿐이에요. 비우면 휴지통에서 나와요.
const deletedAtColumn = 'deleted_at';

/// change_log에 남기는 출처예요.
const agentSource = 'agent';
const userSource = 'user';

const openStatus = 'open';
const finishToStart = 'finish_to_start';

/// 이 기능이 만드는 순서의 간격이에요. 뒤 시작일 = 앞 due_date + lag_days라서
/// 0이면 앞 일이 끝나는 날에 바로 시작해요.
const defaultLagDays = 0;

/// wtd에 저장된 한 줄이에요.
class WtdRow {
  const WtdRow(this.entity, this.id, this.fields);

  final WtdEntity entity;
  final String id;
  final Map<String, Object?> fields;

  bool get isDeleted => fields[deletedAtColumn] != null;
  String get title => fields['title']! as String;
  String? text(String column) => fields[column] as String?;

  bool get isOpen => fields['status'] == openStatus;
  bool get isRecurring => fields['recurrence_rule'] != null;
  int get lagDays => fields['lag_days']! as int;
}

/// 계획 말로 옮긴 할 일의 칸 이름이에요.
abstract final class F {
  static const title = 'title';
  static const section = 'section';
  static const start = 'start';
  static const due = 'due';
  static const status = 'status';
  static const parent = 'parent';
  static const note = 'note';
  static const date = 'date';
  static const deleted = 'deleted';
}

/// 계획의 status 말이에요. canceled는 읽을 때만 나와요.
abstract final class PlanStatus {
  static const todo = 'todo';
  static const doing = 'doing';
  static const done = 'done';
  static const canceled = 'canceled';
  static const writable = [todo, doing, done];

  /// 닫힌 할 일은 이 기능이 다시 열지 않아요.
  static bool isClosed(Object? status) => status == done || status == canceled;
}

String _planStatusOf(WtdRow task) {
  if (task.fields['status'] == 'canceled') return PlanStatus.canceled;
  if (task.fields['status'] == 'completed') return PlanStatus.done;
  return switch (task.fields['workflow_state']) {
    'completed' => PlanStatus.done,
    'started' => PlanStatus.doing,
    _ => PlanStatus.todo,
  };
}

Map<String, Object?> _statusColumns(Object? status) => switch (status) {
  PlanStatus.done => {'status': 'completed', 'workflow_state': 'completed'},
  PlanStatus.doing => {'status': openStatus, 'workflow_state': 'started'},
  _ => {'status': openStatus, 'workflow_state': 'unstarted'},
};

/// 계획의 칸 이름과 wtd 칸 이름이 하나씩 맞는 것들이에요.
const _taskColumnOf = {
  F.title: 'title',
  F.section: 'heading_id',
  F.start: 'start_date',
  F.due: 'due_date',
  F.parent: 'parent_task_id',
  F.note: 'notes',
};

/// 저장된 줄을 계획의 칸으로 옮겨요.
Map<String, Object?> planViewOf(WtdRow row) => switch (row.entity) {
  WtdEntity.task => {
    for (final MapEntry(:key, :value) in _taskColumnOf.entries)
      key: row.fields[value],
    F.status: _planStatusOf(row),
    F.deleted: row.isDeleted,
  },
  WtdEntity.milestone => {
    F.title: row.title,
    F.date: row.fields['date'],
    F.deleted: row.isDeleted,
  },
  _ => {F.title: row.title, F.deleted: row.isDeleted},
};

/// 아직 없는 것의 계획 칸이에요.
Map<String, Object?> emptyPlanView(WtdEntity entity) => switch (entity) {
  WtdEntity.task => {
    for (final field in _taskColumnOf.keys) field: null,
    F.status: PlanStatus.todo,
    F.deleted: false,
  },
  WtdEntity.milestone => {F.title: null, F.date: null, F.deleted: false},
  _ => {F.title: null, F.deleted: false},
};

/// 계획의 칸을 wtd 칸으로 옮겨요. `deleted`는 휴지통 동작이 따로 맡아요.
Map<String, Object?> columnsOf(WtdEntity entity, Map<String, Object?> view) => {
  for (final MapEntry(:key, :value) in view.entries)
    if (key == F.status)
      ..._statusColumns(value)
    else if (key != F.deleted)
      (entity == WtdEntity.task ? _taskColumnOf[key]! : key): value,
};

Map<String, Object?> newProjectColumns(String title) => {
  'title': title,
  'status': openStatus,
};

Map<String, Object?> newHeadingColumns(String projectId, String title) => {
  'project_id': projectId,
  'title': title,
};

Map<String, Object?> newDependencyColumns(String before, String after) => {
  'predecessor_id': before,
  'successor_id': after,
  'type': finishToStart,
  'lag_days': defaultLagDays,
};
