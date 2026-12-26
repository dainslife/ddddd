import '../wtd_rules.dart';
import 'dates.dart';
import 'issues.dart';

const maxTasks = 50;
const maxMilestones = 50;
const maxTitleLength = 200;
const maxNoteLength = 500;
const maxKeyLength = 64;
const maxDays = 3650;

/// 계획에 적힌 칸이에요. 안 적었으면 이 객체가 없고, null을 적었으면
/// [value]가 null이에요. 둘은 뜻이 달라요(그대로 두기와 비우기).
class Given<T extends Object> {
  const Given(this.value);
  final T? value;
}

class ProjectInput {
  const ProjectInput({this.title, this.id, this.allowDuplicate = false});
  final String? title;
  final String? id;
  final bool allowDuplicate;
}

class TaskInput {
  const TaskInput({
    required this.key,
    this.id,
    this.allowDuplicate = false,
    this.title,
    this.section,
    this.start,
    this.due,
    this.days,
    this.status,
    this.parent,
    this.note,
    this.after,
  });

  final String key;
  final String? id;
  final bool allowDuplicate;
  final String? title;
  final Given<String>? section;
  final Given<String>? start;
  final Given<String>? due;
  final int? days;
  final String? status;
  final Given<String>? parent;
  final Given<String>? note;

  /// 앞 할 일의 key. null을 적으면 빈 목록과 같아요.
  final List<String>? after;
}

class MilestoneInput {
  const MilestoneInput({
    required this.key,
    this.id,
    this.allowDuplicate = false,
    this.title,
    this.date,
  });

  final String key;
  final String? id;
  final bool allowDuplicate;
  final String? title;
  final String? date;
}

class PlanInput {
  const PlanInput({
    required this.sourceKey,
    this.project = const ProjectInput(),
    this.tasks = const [],
    this.milestones = const [],
    this.remove = const [],
  });

  final String sourceKey;
  final ProjectInput project;
  final List<TaskInput> tasks;
  final List<MilestoneInput> milestones;
  final List<String> remove;

  /// 받은 JSON을 검사해서 옮겨요. 틀린 곳을 모두 모아 한 번에 알려요.
  static PlanInput parse(Map<String, Object?> json) => _Parser().parse(json);
}

// get_plan 결과를 고쳐서 다시 보낼 수 있게, 읽기 전용 칸은 조용히 넘겨요.
const _readOnlyTop = {'unlinked_dependencies', 'notice'};
const _readOnlyTask = {'parent_id', 'recurring', 'canceled'};

class _Parser {
  final issues = <PlanIssue>[];

  void fail(String problem, String fix, {String? key, String? field}) =>
      issues.add(PlanIssue(key: key, field: field, problem: problem, fix: fix));

  PlanInput parse(Map<String, Object?> json) {
    _unknown(json, const {
      'source_key',
      'project',
      'tasks',
      'milestones',
      'remove',
    }, readOnly: _readOnlyTop);

    final sourceKey = _key(json['source_key'], 'source_key');
    final project = _project(json);
    final tasks = _items(json, 'tasks', maxTasks, _task);
    final milestones = _items(json, 'milestones', maxMilestones, _milestone);
    final remove = _keys(json['remove'], 'remove');
    if (remove.length > maxTasks) {
      fail(
        'remove가 ${remove.length}개예요.',
        '한 번에 $maxTasks개까지예요. 나눠서 보내요.',
        field: 'remove',
      );
    }

    final input = PlanInput(
      sourceKey: sourceKey ?? '',
      project: project,
      tasks: tasks,
      milestones: milestones,
      remove: remove,
    );
    _checkTogether(input);
    if (issues.isNotEmpty) throw PlanException(issues);
    return input;
  }

  void _unknown(
    Map<String, Object?> json,
    Set<String> known, {
    Set<String> readOnly = const {},
    String? key,
  }) {
    for (final name in json.keys) {
      if (known.contains(name) || readOnly.contains(name)) continue;
      fail(
        '모르는 칸이에요: $name',
        '쓸 수 있는 칸은 ${known.join(', ')}예요.',
        key: key,
        field: name,
      );
    }
  }

  List<T> _items<T>(
    Map<String, Object?> json,
    String name,
    int limit,
    T? Function(Map<String, Object?> json, int index) read,
  ) {
    final raw = json[name];
    if (raw == null) return const [];
    if (raw is! List<Object?>) {
      fail('$name는 목록이어야 해요.', '[ ]로 감싸요.', field: name);
      return const [];
    }
    if (raw.length > limit) {
      fail(
        '$name가 ${raw.length}개예요.',
        '한 번에 $limit개까지예요. 나눠서 보내요. 안 보낸 것은 지워지지 않아요.',
        field: name,
      );
      return const [];
    }
    final result = <T>[];
    for (final (index, item) in raw.indexed) {
      if (item is! Map<Object?, Object?>) {
        fail('$name의 ${index + 1}번째가 객체가 아니에요.', '{ }로 적어요.', field: name);
        continue;
      }
      final parsed = read(item.cast<String, Object?>(), index);
      if (parsed != null) result.add(parsed);
    }
    return result;
  }

  ProjectInput _project(Map<String, Object?> json) {
    if (!json.containsKey('project')) return const ProjectInput();
    final raw = json['project'];
    if (raw is! Map<Object?, Object?>) {
      fail('project는 객체여야 해요.', '{"title":"프로젝트 이름"}처럼 적어요.', field: 'project');
      return const ProjectInput();
    }
    final map = raw.cast<String, Object?>();
    _unknown(map, const {'title', 'id', 'allow_duplicate'}, key: 'project');
    return ProjectInput(
      title: _title(map, 'project'),
      id: _id(map, 'project'),
      allowDuplicate: _bool(map, 'allow_duplicate', 'project'),
    );
  }

  String? _itemKey(Map<String, Object?> json, String name, int index) {
    if (json['key'] == null) {
      fail(
        '$name의 ${index + 1}번째에 key가 없어요.',
        '짧고 바뀌지 않는 이름을 key로 적어요. 이미 있는 것이면 id도 함께 적어요.',
        field: 'key',
      );
      return null;
    }
    return _key(json['key'], 'key');
  }

  TaskInput? _task(Map<String, Object?> json, int index) {
    final key = _itemKey(json, 'tasks', index);
    if (key == null) return null;
    _unknown(
      json,
      const {
        'key', 'title', 'section', 'start', 'due', 'days', 'status', //
        'after', 'parent', 'note', 'id', 'allow_duplicate',
      },
      readOnly: _readOnlyTask,
      key: key,
    );

    final start = _date(json, 'start', key);
    final due = _date(json, 'due', key);
    var days = json['days'];
    if (days != null && (days is! int || days < 1 || days > maxDays)) {
      fail(
        'days는 1~$maxDays 사이 정수여야 해요.',
        '하루짜리면 1이에요.',
        key: key,
        field: 'days',
      );
      days = null;
    }
    if (days != null) {
      for (final (name, given) in [('start', start), ('due', due)]) {
        if (given != null && given.value == null) {
          fail(
            '$name를 null로 비우면서 days로 날짜를 계산할 수 없어요.',
            '날짜를 비우려면 days를 빼고, 계산하려면 $name 칸을 아예 빼요.',
            key: key,
            field: name,
          );
        }
      }
    }
    if ((start?.value, due?.value) case (final s?, final d?)
        when isBefore(d, s)) {
      fail(
        '끝나는 날($d)이 시작하는 날($s)보다 빨라요.',
        'start와 due를 바로잡아요.',
        key: key,
        field: 'due',
      );
    }

    String? status;
    if (json.containsKey('status')) {
      final raw = json['status'];
      if (raw is String && PlanStatus.writable.contains(raw)) {
        status = raw;
      } else {
        fail(
          'status 값을 모르겠어요.',
          'todo, doing, done 가운데 하나를 적거나 칸을 빼요. 비울 수는 없어요.',
          key: key,
          field: 'status',
        );
      }
    }

    final parent = _text(json, 'parent', key, maxKeyLength);
    return TaskInput(
      key: key,
      id: _id(json, key),
      allowDuplicate: _bool(json, 'allow_duplicate', key),
      title: _title(json, key),
      section: _text(json, 'section', key, maxTitleLength),
      start: start,
      due: due,
      days: days as int?,
      status: status,
      parent: parent,
      note: _text(json, 'note', key, maxNoteLength, multiline: true),
      after: json.containsKey('after')
          ? _keys(json['after'], 'after', key: key)
          : null,
    );
  }

  MilestoneInput? _milestone(Map<String, Object?> json, int index) {
    final key = _itemKey(json, 'milestones', index);
    if (key == null) return null;
    _unknown(json, const {
      'key',
      'title',
      'date',
      'id',
      'allow_duplicate',
    }, key: key);
    final date = _date(json, 'date', key);
    if (date != null && date.value == null) {
      fail('마일스톤의 date는 비울 수 없어요.', '날짜를 적거나 칸을 빼요.', key: key, field: 'date');
    }
    return MilestoneInput(
      key: key,
      id: _id(json, key),
      allowDuplicate: _bool(json, 'allow_duplicate', key),
      title: _title(json, key),
      date: date?.value,
    );
  }

  String? _key(Object? raw, String field) {
    if (raw is String &&
        raw.isNotEmpty &&
        raw.trim() == raw &&
        raw.runes.length <= maxKeyLength &&
        !_control.hasMatch(raw)) {
      return raw;
    }
    fail(
      '$field가 비었거나 쓸 수 없는 모양이에요.',
      '앞뒤 빈칸과 줄바꿈 없이 $maxKeyLength자까지 적어요. 예: spec',
      field: field,
    );
    return null;
  }

  List<String> _keys(Object? raw, String field, {String? key}) {
    if (raw == null) return const [];
    if (raw is! List<Object?> || raw.any((e) => e is! String)) {
      fail('$field는 key 목록이어야 해요.', '["spec"]처럼 적어요.', key: key, field: field);
      return const [];
    }
    return {...raw.cast<String>()}.toList();
  }

  String? _title(Map<String, Object?> json, String key) {
    if (!json.containsKey('title')) return null;
    final title = _text(json, 'title', key, maxTitleLength);
    if (title != null && title.value == null) {
      fail('title이 비어 있어요.', '제목을 적거나 칸을 빼요.', key: key, field: 'title');
    }
    return title?.value;
  }

  Given<String>? _text(
    Map<String, Object?> json,
    String field,
    String key,
    int limit, {
    bool multiline = false,
  }) {
    if (!json.containsKey(field)) return null;
    final raw = json[field];
    if (raw == null) return const Given(null);
    if (raw is! String) {
      fail('$field는 글자여야 해요.', '따옴표로 감싸요.', key: key, field: field);
      return null;
    }
    final text = raw.trim();
    if (text.runes.length > limit) {
      fail(
        '$field가 ${text.runes.length}자예요.',
        '$limit자까지로 줄여요.',
        key: key,
        field: field,
      );
      return null;
    }
    if (!multiline && _control.hasMatch(text)) {
      fail('$field에 줄바꿈이나 제어 문자가 있어요.', '한 줄로 적어요.', key: key, field: field);
      return null;
    }
    return Given(text.isEmpty ? null : text);
  }

  Given<String>? _date(Map<String, Object?> json, String field, String key) {
    if (!json.containsKey(field)) return null;
    final raw = json[field];
    if (raw == null) return const Given(null);
    if (raw is String && isValidDate(raw)) return Given(raw);
    fail(
      '$field가 달력에 있는 날짜가 아니에요.',
      'YYYY-MM-DD로 적어요. 예: 2026-12-27',
      key: key,
      field: field,
    );
    return null;
  }

  String? _id(Map<String, Object?> json, String key) {
    final raw = json['id'];
    if (raw == null) return null;
    if (raw is String && raw.trim().isNotEmpty) return raw;
    fail('id는 글자여야 해요.', 'get_plan이 알려준 id를 그대로 적어요.', key: key, field: 'id');
    return null;
  }

  bool _bool(Map<String, Object?> json, String field, String key) {
    final raw = json[field];
    if (raw == null) return false;
    if (raw is bool) return raw;
    fail('$field는 true나 false여야 해요.', '따옴표 없이 적어요.', key: key, field: field);
    return false;
  }

  /// 칸 하나만 봐서는 모르는 것, 곧 key끼리의 관계를 봐요.
  void _checkTogether(PlanInput input) {
    final seen = <String>{};
    for (final key in [
      ...input.tasks.map((t) => t.key),
      ...input.milestones.map((m) => m.key),
    ]) {
      if (!seen.add(key)) {
        fail(
          'key가 겹쳐요: $key',
          '할 일과 마일스톤을 통틀어 key를 하나씩만 써요.',
          key: key,
          field: 'key',
        );
      }
    }
    final ids = <String>{};
    for (final (key, id) in [
      ...input.tasks.map((t) => (t.key, t.id)),
      ...input.milestones.map((m) => (m.key, m.id)),
    ]) {
      if (id != null && !ids.add(id)) {
        fail(
          '같은 id를 두 곳에 적었어요.',
          'id 하나에는 key 하나만 이어요.',
          key: key,
          field: 'id',
        );
      }
    }

    final tasks = {for (final task in input.tasks) task.key: task};
    for (final key in input.remove) {
      if (seen.contains(key)) {
        fail(
          'remove에 있는 key가 계획에도 있어요.',
          '남길 것이면 remove에서, 버릴 것이면 tasks에서 빼요.',
          key: key,
          field: 'remove',
        );
      }
    }
    for (final task in input.tasks) {
      final parent = task.parent?.value;
      if (parent == null) continue;
      if (parent == task.key) {
        fail(
          '자기 자신을 parent로 적었어요.',
          '다른 key를 적거나 칸을 빼요.',
          key: task.key,
          field: 'parent',
        );
      } else if (tasks[parent]?.parent?.value != null) {
        fail(
          '하위 할 일 아래에 또 하위를 둘 수 없어요.',
          'parent를 맨 위 할 일(${tasks[parent]!.parent!.value})로 바꾸거나 빼요.',
          key: task.key,
          field: 'parent',
        );
      }
    }

    final cycle = findCycle({
      for (final task in input.tasks) task.key: task.after ?? const [],
    });
    if (cycle != null) {
      fail(
        '순서가 고리예요: ${cycle.join(' → ')}',
        '이 가운데 하나의 after에서 앞 할 일을 빼요.',
        key: cycle.first,
        field: 'after',
      );
    }
  }
}

final _control = RegExp(r'[\x00-\x1f\x7f\u2028\u2029]');

/// 앞 할 일을 따라가다 되돌아오는 길을 하나 찾아요. 처음과 끝이 같아요.
/// 이음은 (할 일 → 앞 할 일들)이고, 결과는 앞에서 뒤로 가는 순서예요.
List<String>? findCycle(Map<String, Iterable<String>> before) {
  final done = <String>{};
  final path = <String>[];

  List<String>? visit(String node) {
    final at = path.indexOf(node);
    if (at >= 0) return [...path.sublist(at), node].reversed.toList();
    if (done.contains(node)) return null;
    path.add(node);
    for (final next in before[node] ?? const <String>[]) {
      final found = visit(next);
      if (found != null) return found;
    }
    path.removeLast();
    done.add(node);
    return null;
  }

  for (final node in before.keys) {
    final found = visit(node);
    if (found != null) return found;
  }
  return null;
}
