import '../wtd_rules.dart';
import 'changes.dart';
import 'dates.dart';
import 'input.dart';
import 'issues.dart';
import 'outcome.dart';
import 'snapshot.dart';

/// 계획을 지금 상태와 견줘 무엇을 쓸지 정해요. 틀린 곳이 있으면
/// [PlanException]을 던지고, 저장소에는 손대지 않아요.
PlanOutcome buildPlan(
  PlanInput input,
  PlanSnapshot snapshot, {
  required String Function() newId,
}) => _Builder(input, snapshot, newId).build();

/// 계획의 한 줄과 wtd의 한 줄을 짝지은 것이에요.
class _Work {
  _Work(this.entity, this.key, this.id, {this.row, this.link})
    : isNew = row == null,
      current = row == null ? emptyPlanView(entity) : planViewOf(row) {
    result = {...current};
    // 처음 잇는 것은 지금 값을 마지막에 넣은 값으로 봐요.
    lastBefore = link != null && link!.wtdId == id
        ? {...current, ...link!.last}
        : {...current};
    last = {...lastBefore};
  }

  final WtdEntity entity;
  final String key;
  final String id;
  final WtdRow? row;
  final PlanLink? link;
  final bool isNew;

  final Map<String, Object?> current;
  late final Map<String, Object?> result;
  late final Map<String, Object?> lastBefore;
  late final Map<String, Object?> last;
  final written = <String>{};

  /// 휴지통에 있거나 반복 할 일이라 손대지 않아요.
  bool frozen = false;
  bool restore = false;

  bool get isRecurring => row?.isRecurring ?? false;
  bool userChanged(String field) => current[field] != lastBefore[field];
}

class _Builder {
  _Builder(this.input, this.snapshot, this.newId) {
    for (final link in snapshot.links) {
      links[(link.kind, link.key)] = link;
    }
  }

  final PlanInput input;
  final PlanSnapshot snapshot;
  final String Function() newId;

  final links = <(LinkKind, String), PlanLink>{};
  final errors = <PlanIssue>[];
  final rows = <RowChange>[];
  final linkChanges = <LinkChange>[];
  final details = <Map<String, Object?>>[];
  final kept = <Map<String, Object?>>[];
  final duplicates = <Map<String, Object?>>[];
  final warnings = <Map<String, Object?>>[];
  final counts = <String, int>{for (final name in _countNames) name: 0};

  late final _Work project;
  final works = <String, _Work>{};
  final milestones = <String, _Work>{};
  final removed = <String>{};
  final headingTitles = <String, String>{};
  final headingRows = <RowChange>[];
  final dependencyRows = <RowChange>[];

  static const _countNames = [
    'projects_created', 'projects_updated', 'sections_created', //
    'tasks_created', 'tasks_updated', 'tasks_trashed', 'tasks_restored',
    'dependencies_added', 'dependencies_removed',
    'milestones_created', 'milestones_updated',
  ];

  PlanOutcome build() {
    for (final heading in snapshot.headings.values) {
      headingTitles[heading.id] = heading.title;
    }
    project = _matchProject();
    for (final task in input.tasks) {
      final work = _match(
        WtdEntity.task,
        task.key,
        task.id,
        task.title,
        task.allowDuplicate,
      );
      if (work != null) works[task.key] = work;
    }
    for (final item in input.milestones) {
      final work = _match(
        WtdEntity.milestone,
        item.key,
        item.id,
        item.title,
        item.allowDuplicate,
      );
      if (work != null) milestones[item.key] = work;
      if (work != null && work.isNew && item.date == null) {
        _error(item.key, 'date', '새 마일스톤인데 날짜가 없어요.', 'date를 적어요.');
      }
    }
    _checkReferences();
    _stopIfWrong();

    final dates = _computeDates();
    if (input.project.title case final title?) {
      _merge(project, F.title, title);
    }
    for (final task in input.tasks) {
      _mergeTask(works[task.key]!, task, dates[task.key]!);
    }
    // 부모가 살아 있는지는 모두 합친 뒤에야 알 수 있어요.
    for (final task in input.tasks) {
      if (task.parent != null) _mergeParent(works[task.key]!, task.parent!);
    }
    for (final item in input.milestones) {
      final work = milestones[item.key]!;
      if (work.frozen) continue;
      if (item.title case final title?) _merge(work, F.title, title);
      if (item.date case final date?) _merge(work, F.date, date);
    }
    _removeTasks();
    _checkFamilies();
    final edges = _mergeDependencies();
    _stopIfWrong();

    _warnOverlaps(edges);
    _warnSameTitles();
    _emit();
    return PlanOutcome(
      changes: ChangeSet(
        sourceKey: input.sourceKey,
        projectId: project.id,
        rows: rows,
        links: linkChanges,
        counts: {
          ...counts,
          'total_changes': counts.values.fold(0, (a, b) => a + b),
        },
      ),
      details: details,
      keptUserEdits: kept,
      possibleDuplicates: duplicates,
      notInPlan: _notInPlan(),
      warnings: warnings,
    );
  }

  // ---- 알림 ----

  void _error(String? key, String field, String problem, String fix) =>
      errors.add(PlanIssue(key: key, field: field, problem: problem, fix: fix));

  void _warn(String? key, String message) =>
      warnings.add({'key': ?key, 'message': message});

  void _stopIfWrong() {
    if (errors.isNotEmpty) throw PlanException(errors);
  }

  void _keep(_Work work, String field, Object? planned, KeptReason reason) =>
      kept.add({
        'key': work.entity == WtdEntity.project ? 'project' : work.key,
        'field': field,
        'current': _show(field, work.current[field]),
        'plan': _show(field, planned),
        'reason': reason.code,
      });

  /// 결과에 보여 줄 값이에요. 메모 내용은 내보내지 않고 길이만 알려요.
  Object? _show(String field, Object? value) {
    if (value == null) return null;
    return switch (field) {
      F.note => '(메모 ${(value as String).runes.length}자)',
      F.section => headingTitles[value] ?? value,
      F.parent => _nameOf(value as String),
      _ => value,
    };
  }

  late final Map<String, String> _keyOfTask = {
    for (final link in snapshot.links)
      if (link.kind == LinkKind.task) link.wtdId: link.key,
  };

  String _nameOf(String taskId) {
    for (final work in works.values) {
      if (work.id == taskId) return work.key;
    }
    return _keyOfTask[taskId] ?? taskId;
  }

  // ---- 짝짓기: id → 연결 → 새로 만들기 ----

  _Work _matchProject() {
    final wanted = input.project;
    final link = links[(LinkKind.project, '')];
    final row = snapshot.project;
    if (link != null && wanted.id != null && wanted.id != link.wtdId) {
      throw PlanException.single(
        '이 source_key는 이미 다른 프로젝트에 이어져 있어요.',
        '다른 프로젝트에 넣으려면 새 source_key를 써요.',
        key: 'project',
        field: 'id',
      );
    }
    if (link != null || wanted.id != null) {
      if (row == null || row.isDeleted) {
        throw PlanException.single(
          link == null
              ? '그 id의 프로젝트를 찾을 수 없어요.'
              : '이어진 프로젝트가 휴지통에 있거나 없어졌어요. 다시 만들지 않아요.',
          link == null
              ? 'get_plan으로 id를 확인해요.'
              : 'wtd에서 프로젝트를 되살리거나, 사용자에게 물어보고 새 source_key로 넣어요.',
          key: 'project',
          field: 'id',
        );
      }
      if (!row.isOpen) _warn('project', '이 프로젝트는 wtd에서 닫힌 상태예요.');
      return _Work(WtdEntity.project, '', row.id, row: row, link: link);
    }
    if (wanted.title == null) {
      throw PlanException.single(
        '처음 넣는 계획인데 프로젝트 제목이 없어요.',
        'project.title을 적거나, 있던 프로젝트면 project.id를 적어요.',
        key: 'project',
        field: 'title',
      );
    }
    if (snapshot.sameTitleProjects.isNotEmpty && !wanted.allowDuplicate) {
      _duplicate('project', 'project', wanted.title!, [
        for (final same in snapshot.sameTitleProjects)
          {'id': same.id, 'title': same.title},
      ]);
    }
    return _Work(WtdEntity.project, '', newId());
  }

  _Work? _match(
    WtdEntity entity,
    String key,
    String? id,
    String? title,
    bool allowDuplicate,
  ) {
    final isTask = entity == WtdEntity.task;
    final what = isTask ? '할 일' : '마일스톤';
    final kind = isTask ? LinkKind.task : LinkKind.milestone;
    final otherKind = isTask ? LinkKind.milestone : LinkKind.task;
    final table = isTask ? snapshot.tasks : snapshot.milestones;
    if (links.containsKey((otherKind, key))) {
      _error(
        key,
        'key',
        '이 key는 전에 ${isTask ? '마일스톤' : '할 일'}로 썼어요.',
        '다른 key를 써요.',
      );
      return null;
    }

    final link = links[(kind, key)];
    if (id != null && id != link?.wtdId) {
      final row = table[id];
      if (row == null || row.isDeleted) {
        _error(
          key,
          'id',
          row == null ? '그 id의 $what을 찾을 수 없어요.' : '그 id의 $what은 휴지통에 있어요.',
          'get_plan으로 id를 확인하거나, 새로 만들려면 id를 빼요.',
        );
        return null;
      }
      if (row.text('project_id') != project.id) {
        _error(key, 'id', '그 $what은 다른 프로젝트에 있어요.', '같은 프로젝트의 id를 적어요.');
        return null;
      }
      final owner = snapshot.links
          .where((l) => l.kind == kind && l.wtdId == id && l.key != key)
          .firstOrNull;
      if (owner != null) {
        _error(
          key,
          'id',
          '그 $what은 이미 key "${owner.key}"로 이어져 있어요.',
          'key를 "${owner.key}"로 바꿔요.',
        );
        return null;
      }
      if (link != null) {
        _warn(key, '전에 이 key로 이었던 $what 대신 id로 적은 $what에 이어요.');
      }
      return _Work(entity, key, id, row: row, link: link);
    }

    if (link != null) {
      final row = table[link.wtdId];
      final weTrashed = link.last[F.deleted] == true;
      if (row != null) {
        final work = _Work(entity, key, row.id, row: row, link: link);
        if (row.isDeleted && !weTrashed) {
          work.frozen = true;
          _keep(work, F.deleted, false, KeptReason.trashed);
        } else if (row.isDeleted) {
          work.restore = true;
          work.result[F.deleted] = false;
          work.last[F.deleted] = false;
        } else {
          work.last[F.deleted] = false;
        }
        return work;
      }
      if (!weTrashed) {
        // 휴지통까지 비운 것이에요. 다시 만들지 않아요.
        final work = _Work(entity, key, link.wtdId, link: link)
          ..frozen = true
          ..current[F.deleted] = true;
        _keep(work, F.deleted, false, KeptReason.trashed);
        return work;
      }
    }

    if (title == null) {
      _error(key, 'title', '새 $what인데 제목이 없어요.', 'title을 적어요.');
      return null;
    }
    if (!allowDuplicate) {
      final leaving = {
        for (final key in input.remove) ?links[(LinkKind.task, key)]?.wtdId,
      };
      final same = [
        for (final row in table.values)
          if (!row.isDeleted &&
              row.text('project_id') == project.id &&
              !leaving.contains(row.id) &&
              normalizeTitle(row.title) == normalizeTitle(title))
            {
              'id': row.id,
              'key': ?(isTask ? _keyOfTask[row.id] : null),
              'title': row.title,
              if (isTask) 'status': planViewOf(row)[F.status],
              if (isTask) 'start': row.text('start_date'),
              if (isTask) 'due': row.text('due_date'),
              if (!isTask) 'date': row.text('date'),
            },
      ];
      if (same.isNotEmpty) {
        _duplicate(isTask ? 'task' : 'milestone', key, title, same);
      }
    }
    return _Work(entity, key, newId(), link: link);
  }

  void _duplicate(
    String kind,
    String key,
    String title,
    List<Map<String, Object?>> existing,
  ) => duplicates.add({
    'kind': kind,
    'key': key,
    'title': title,
    'existing': existing,
    'fix': '같은 것이면 그 id를 적고, 다른 것이면 allow_duplicate:true를 적어 다시 미리 봐요.',
  });

  // ---- key가 가리키는 것 ----

  void _checkReferences() {
    final keys = {for (final task in input.tasks) task.key};
    final milestoneKeys = {
      for (final item in input.milestones) item.key,
      for (final link in snapshot.links)
        if (link.kind == LinkKind.milestone) link.key,
    };

    void check(String owner, String field, String target) {
      if (input.remove.contains(target)) {
        _error(
          owner,
          field,
          '"$target"는 이번에 휴지통으로 보내는 할 일이에요.',
          '$field나 remove 가운데 한쪽에서 빼요.',
        );
      } else if (!keys.contains(target) &&
          !links.containsKey((LinkKind.task, target))) {
        _error(
          owner,
          field,
          milestoneKeys.contains(target)
              ? '"$target"는 마일스톤이에요. 할 일만 적을 수 있어요.'
              : '"$target"라는 key가 계획에도, 전에 넣은 것에도 없어요.',
          '철자를 고치거나 tasks에 "$target"를 넣어요.',
        );
      }
    }

    for (final task in input.tasks) {
      for (final before in task.after ?? const <String>[]) {
        check(task.key, 'after', before);
      }
      if (task.parent?.value case final parent?) {
        check(task.key, 'parent', parent);
      }
    }
    for (final key in input.remove) {
      if (!links.containsKey((LinkKind.task, key))) {
        _error(
          key,
          'remove',
          '이 key로 넣은 할 일이 없어요.',
          '이 기능이 넣거나 이은 할 일만 뺄 수 있어요. get_plan으로 key를 확인해요.',
        );
      }
    }
  }

  // ---- 날짜 계산 ----

  /// 계획에 적힌 값만으로 날짜를 정해요. 사용자가 옮긴 날짜를 계산에 섞으면
  /// 같은 계획을 다시 넣을 때 결과가 달라지기 때문이에요.
  Map<String, ({Given<String>? start, Given<String>? due})> _computeDates() {
    final tasks = {for (final task in input.tasks) task.key: task};
    final result = <String, ({Given<String>? start, Given<String>? due})>{};
    final visiting = <String>{};
    late final String? Function(String key) dueOf;

    Iterable<String> beforeOf(TaskInput task) =>
        task.after ??
        [
          for (final link in snapshot.links)
            // 사용자가 끊은 순서는 근거가 아니에요.
            if (link.kind == LinkKind.dependency &&
                snapshot.dependencies[link.wtdId]?.isDeleted == false)
              if (link.dependencyEnds case (final before, final after)
                  when after == task.key)
                before,
        ];

    void compute(TaskInput task) {
      if (result.containsKey(task.key) || !visiting.add(task.key)) return;
      var start = task.start;
      var due = task.due;
      final days = task.days;
      if (days != null) {
        if (due?.value case final end?) {
          final from = addDays(end, 1 - days);
          if (start == null) {
            start = Given(from);
          } else if (start.value != from) {
            _warn(task.key, 'start와 due가 있어서 days는 쓰지 않았어요.');
          }
        } else {
          if (start == null) {
            final before = beforeOf(task).toList();
            final ends = before.map(dueOf).toList();
            if (before.isEmpty) {
              final lastStart = works[task.key]!.lastBefore[F.start];
              if (lastStart is String) start = Given(lastStart);
            } else if (!ends.contains(null)) {
              start = Given(
                addDays(ends.cast<String>().reduce(laterOf), defaultLagDays),
              );
            }
          }
          if (start?.value case final from?) {
            due = Given(addDays(from, days - 1));
          } else {
            _warn(
              task.key,
              '시작일을 알 근거가 없어서 날짜를 정하지 않았어요. '
              'start를 적거나 앞 할 일에 날짜를 적어요.',
            );
          }
        }
      }
      result[task.key] = (start: start, due: due);
    }

    dueOf = (key) {
      final task = tasks[key];
      if (task != null) {
        compute(task);
        final due = result[key]?.due;
        // 이번에 안 적었으면 전에 계획으로 넣은 값이 근거예요.
        return due != null
            ? due.value
            : works[key]!.lastBefore[F.due] as String?;
      }
      final row = snapshot.tasks[links[(LinkKind.task, key)]?.wtdId];
      return row == null || row.isDeleted ? null : row.text('due_date');
    };

    input.tasks.forEach(compute);
    return result;
  }

  // ---- 칸마다 셋을 견주기 ----

  /// 마지막에 넣은 값, 지금 값, 새 값을 견줘요. 이 기능의 핵심이에요.
  void _merge(_Work work, String field, Object? value) {
    if (work.isNew) {
      if (value != work.result[field]) work.written.add(field);
      work.result[field] = value;
      work.last[field] = value;
      return;
    }
    final last = work.lastBefore[field];
    final current = work.current[field];
    if (value == last) {
      if (current != last) _keep(work, field, value, KeptReason.userChanged);
    } else if (current == value) {
      work.last[field] = value;
    } else if (current != last) {
      _keep(work, field, value, KeptReason.bothChanged);
    } else if (field == F.status && PlanStatus.isClosed(current)) {
      _keep(work, field, value, KeptReason.notReopened);
    } else {
      work.result[field] = value;
      work.last[field] = value;
      work.written.add(field);
    }
  }

  bool _isMovedAway(_Work work) =>
      !work.isNew && work.row!.text('project_id') != project.id;

  void _mergeTask(
    _Work work,
    TaskInput task,
    ({Given<String>? start, Given<String>? due}) dates,
  ) {
    if (work.frozen) return;
    if (work.isRecurring) {
      work.frozen = true;
      final wanted = {
        F.title: ?task.title,
        F.status: ?task.status,
        if (task.note case final note?) F.note: note.value,
        if (dates.start case final start?) F.start: start.value,
        if (dates.due case final due?) F.due: due.value,
      };
      final differs = [
        for (final MapEntry(:key, :value) in wanted.entries)
          if (value != work.current[key]) key,
      ];
      _warn(
        work.key,
        differs.isEmpty
            ? '반복 할 일이라 읽기만 해요.'
            : '반복 할 일이라 바꾸지 않았어요: ${differs.join(', ')}',
      );
      return;
    }

    if (task.title case final title?) _merge(work, F.title, title);
    if (task.status case final status?) _merge(work, F.status, status);
    if (task.note case final note?) _merge(work, F.note, note.value);
    if (dates.start case final start?) _merge(work, F.start, start.value);
    if (dates.due case final due?) _merge(work, F.due, due.value);
    _checkDateOrder(work);

    if (task.section case final section?) {
      if (_isMovedAway(work)) {
        _warn(work.key, '사용자가 다른 프로젝트로 옮겨서 구획은 그대로 뒀어요.');
      } else {
        _mergeSection(work, section.value);
      }
    }
  }

  void _checkDateOrder(_Work work) {
    final start = work.result[F.start] as String?;
    final due = work.result[F.due] as String?;
    if (start == null || due == null || !isBefore(due, start)) return;
    final changed = work.written.intersection({F.start, F.due});
    if (changed.isEmpty) return;
    if (!work.userChanged(F.start) && !work.userChanged(F.due)) {
      _error(
        work.key,
        changed.first,
        '넣고 나면 시작일($start)이 끝나는 날($due)보다 늦어져요.',
        'start와 due를 함께 적어요.',
      );
      return;
    }
    for (final field in changed) {
      _keep(work, field, work.result[field], KeptReason.wouldInvertDates);
      work.result[field] = work.current[field];
      work.last[field] = work.lastBefore[field];
      work.written.remove(field);
    }
  }

  /// 구획은 제목이 아니라 id로 견줘요. 사용자가 이름을 바꿔도 따라가요.
  void _mergeSection(_Work work, String? title) {
    if (title == null) return _merge(work, F.section, null);
    final linkKey = normalizeTitle(title);
    final link = links[(LinkKind.section, linkKey)];
    bool isLive(String? id) =>
        id != null &&
        (snapshot.headings[id]?.isDeleted == false ||
            headingRows.any((row) => row.id == id));

    var id = link?.wtdId;
    if (!isLive(id)) {
      final same = snapshot.headings.values
          .where(
            (row) =>
                !row.isDeleted &&
                row.text('project_id') == project.id &&
                normalizeTitle(row.title) == linkKey,
          )
          .firstOrNull;
      if (same != null) {
        id = same.id;
        _linkSection(linkKey, same.id, link);
      } else if (link != null) {
        // 사용자가 지운 구획이에요.
        if (work.lastBefore[F.section] != link.wtdId || work.isNew) {
          _warn(work.key, '구획 "$title"은 사용자가 지워서 다시 만들지 않았어요.');
        }
        return;
      }
    }
    if (id == null) {
      final untouched = work.isNew || !work.userChanged(F.section);
      if (!untouched) {
        headingTitles['?'] = title;
        _keep(work, F.section, '?', KeptReason.bothChanged);
        return;
      }
      id = newId();
      headingTitles[id] = title;
      headingRows.add(
        RowChange(
          WtdEntity.heading,
          id,
          RowAction.create,
          newHeadingColumns(project.id, title),
        ),
      );
      counts.update('sections_created', (n) => n + 1);
      _linkSection(linkKey, id, null);
    }
    _merge(work, F.section, id);
  }

  void _linkSection(String key, String id, PlanLink? before) {
    final after = PlanLink(
      sourceKey: input.sourceKey,
      kind: LinkKind.section,
      key: key,
      wtdId: id,
      last: const {},
    );
    links[(LinkKind.section, key)] = after;
    linkChanges.add(LinkChange(before: before, after: after));
  }

  // ---- 하위 할 일 ----

  void _mergeParent(_Work work, Given<String> parent) {
    if (work.frozen) return;
    if (_isMovedAway(work)) {
      _warn(work.key, '사용자가 다른 프로젝트로 옮겨서 parent는 그대로 뒀어요.');
      return;
    }
    final key = parent.value;
    if (key == null) return _merge(work, F.parent, null);
    final target = works[key];
    final id = target?.id ?? links[(LinkKind.task, key)]!.wtdId;
    final row = target?.row ?? snapshot.tasks[id];
    final isLive = target == null
        ? row != null && !row.isDeleted
        : target.isNew
        ? !target.frozen
        : target.result[F.deleted] == false;
    if (id != work.lastBefore[F.parent]) {
      if (!isLive) {
        _warn(work.key, 'parent "$key"가 휴지통에 있어서 그 아래에 넣지 않았어요.');
        return;
      }
      if (row != null && row.isRecurring) {
        _error(
          work.key,
          'parent',
          '반복 할 일 "$key" 아래에는 넣을 수 없어요.',
          'parent를 빼거나 다른 할 일을 적어요.',
        );
        return;
      }
      if (row != null && row.text('project_id') != project.id) {
        _error(
          work.key,
          'parent',
          '"$key"는 다른 프로젝트로 옮겨졌어요.',
          'parent를 빼거나 다른 할 일을 적어요.',
        );
        return;
      }
    }
    _merge(work, F.parent, id);
  }

  String? _finalParent(String taskId) {
    for (final work in works.values) {
      if (work.id == taskId) return work.result[F.parent] as String?;
    }
    return snapshot.tasks[taskId]?.text('parent_task_id');
  }

  /// 넣고 난 뒤에도 하위가 한 단계인지, 부모 잃은 하위가 없는지 봐요.
  void _checkFamilies() {
    final live = {
      for (final row in snapshot.tasks.values)
        if (!row.isDeleted) row.id,
      for (final work in works.values)
        if (work.result[F.deleted] == false && !(work.isNew && work.frozen))
          work.id,
    }..removeAll(removed);
    final childrenOf = <String, List<String>>{};
    for (final id in live) {
      if (_finalParent(id) case final parent?) {
        childrenOf.putIfAbsent(parent, () => []).add(id);
      }
    }
    for (final work in works.values) {
      if (!work.written.contains(F.parent)) continue;
      final parent = work.result[F.parent] as String?;
      if (parent == null) continue;
      if (parent == work.id ||
          _finalParent(parent) != null ||
          childrenOf.containsKey(work.id)) {
        _error(
          work.key,
          'parent',
          '넣고 나면 하위 할 일이 두 단계가 돼요.',
          'parent를 빼거나 맨 위 할 일로 바꿔요. wtd의 지금 모양은 get_plan으로 봐요.',
        );
      }
    }
    for (final id in removed) {
      final children = childrenOf[id];
      if (children == null) continue;
      _error(
        _nameOf(id),
        'remove',
        '아래에 남는 하위 할 일이 있어요: ${children.map(_nameOf).join(', ')}',
        '하위도 remove에 넣거나 parent를 null로 옮겨요. key가 없는 것은 사용자에게 물어봐요.',
      );
    }
  }

  // ---- 빼기 ----

  void _removeTasks() {
    for (final key in input.remove) {
      final link = links[(LinkKind.task, key)]!;
      final row = snapshot.tasks[link.wtdId];
      if (row == null || row.isDeleted) continue;
      final work = _Work(WtdEntity.task, key, row.id, row: row, link: link);
      if (row.isRecurring) {
        _warn(key, '반복 할 일이라 휴지통으로 보내지 않았어요.');
      } else if (link.last[F.deleted] == true) {
        // 전에 뺐는데 사용자가 되살린 것이에요.
        _keep(work, F.deleted, true, KeptReason.userChanged);
      } else {
        removed.add(row.id);
        work.last[F.deleted] = true;
        rows.add(RowChange(WtdEntity.task, row.id, RowAction.trash));
        _saveLink(work, LinkKind.task);
        counts.update('tasks_trashed', (n) => n + 1);
        details.add({
          'kind': 'task',
          'key': key,
          'title': row.title,
          'action': 'trash',
        });
      }
    }
  }

  // ---- 순서 ----

  /// 넣고 난 뒤의 순서를 (앞, 뒤, 간격)으로 돌려줘요.
  List<(String, String, int)> _mergeDependencies() {
    final live = {
      for (final row in snapshot.dependencies.values)
        if (!row.isDeleted) row.id: row,
    };
    final added = <(String, String)>[];

    WtdRow? between(String before, String after) => live.values
        .where(
          (row) =>
              row.text('predecessor_id') == before &&
              row.text('successor_id') == after,
        )
        .firstOrNull;

    void drop(PlanLink link, WtdRow? row, String before, String after) {
      if (row != null) {
        live.remove(row.id);
        dependencyRows.add(
          RowChange(WtdEntity.dependency, row.id, RowAction.trash),
        );
        counts.update('dependencies_removed', (n) => n + 1);
        details.add({
          'kind': 'dependency',
          'before': before,
          'after': after,
          'action': 'remove',
        });
      }
      links.remove((LinkKind.dependency, link.key));
      linkChanges.add(LinkChange(before: link));
    }

    for (final task in input.tasks) {
      final wanted = task.after;
      final work = works[task.key]!;
      if (wanted == null) continue;
      if (work.frozen) {
        if (work.isRecurring && wanted.isNotEmpty) {
          _warn(task.key, '반복 할 일이라 순서를 잇지 않았어요.');
        }
        continue;
      }

      final ours = [
        for (final link in links.values.toList())
          if (link.kind == LinkKind.dependency &&
              link.dependencyEnds.$2 == task.key)
            link,
      ];
      for (final link in ours) {
        final before = link.dependencyEnds.$1;
        if (wanted.contains(before)) continue;
        final row = live[link.wtdId];
        if (row != null && row.lagDays != link.last['lag_days']) {
          kept.add({
            'key': task.key,
            'field': 'after',
            'current': before,
            'plan': null,
            'reason': KeptReason.bothChanged.code,
          });
          continue;
        }
        drop(link, row, before, task.key);
      }

      for (final before in wanted) {
        final target = works[before];
        final beforeId = target?.id ?? links[(LinkKind.task, before)]!.wtdId;
        final beforeRow = snapshot.tasks[beforeId];
        final linkKey = PlanLink.dependencyKey(before, task.key);
        final link = links[(LinkKind.dependency, linkKey)];
        if (link != null) {
          final row = snapshot.dependencies[link.wtdId];
          final sameEnds =
              row == null ||
              row.text('predecessor_id') == beforeId &&
                  row.text('successor_id') == work.id;
          if (sameEnds) {
            if ((row == null || row.isDeleted) &&
                between(beforeId, work.id) == null) {
              // 사용자가 끊은 순서예요. 다시 잇지 않아요.
              kept.add({
                'key': task.key,
                'field': 'after',
                'current': null,
                'plan': before,
                'reason': KeptReason.userChanged.code,
              });
            }
            continue;
          }
          // id를 바꿔 이어서, 예전 할 일에 걸린 우리 순서예요.
          drop(link, live[row.id], before, task.key);
        }
        if (between(beforeId, work.id) != null) continue;
        final gone =
            target != null && (target.result[F.deleted] == true) ||
            target == null && (beforeRow == null || beforeRow.isDeleted) ||
            target != null && target.isNew && target.frozen;
        if (gone) {
          _warn(task.key, '앞 할 일 "$before"가 휴지통에 있어서 순서를 잇지 않았어요.');
          continue;
        }
        if (beforeRow != null && beforeRow.isRecurring) {
          _warn(task.key, '앞 할 일 "$before"가 반복 할 일이라 순서를 잇지 않았어요.');
          continue;
        }
        final id = newId();
        dependencyRows.add(
          RowChange(
            WtdEntity.dependency,
            id,
            RowAction.create,
            newDependencyColumns(beforeId, work.id),
          ),
        );
        linkChanges.add(
          LinkChange(
            after: PlanLink(
              sourceKey: input.sourceKey,
              kind: LinkKind.dependency,
              key: linkKey,
              wtdId: id,
              last: const {'lag_days': defaultLagDays},
            ),
          ),
        );
        counts.update('dependencies_added', (n) => n + 1);
        details.add({
          'kind': 'dependency',
          'before': before,
          'after': task.key,
          'action': 'add',
        });
        added.add((beforeId, work.id));
      }
    }

    final edges = [
      for (final row in live.values)
        (row.text('predecessor_id')!, row.text('successor_id')!, row.lagDays),
      for (final (before, after) in added) (before, after, defaultLagDays),
    ];
    if (added.isNotEmpty) _checkCycle(edges, added);
    return edges;
  }

  /// 사용자가 이은 순서까지 합쳐서 고리가 생기는지 봐요.
  void _checkCycle(
    List<(String, String, int)> edges,
    List<(String, String)> added,
  ) {
    final next = <String, Set<String>>{};
    for (final (from, to, _) in edges) {
      next.putIfAbsent(from, () => {}).add(to);
    }
    // 새로 잇는 순서가 낀 고리만 봐요. 전부터 있던 것은 우리 탓이 아니에요.
    List<String>? cycle;
    for (final (before, after) in added) {
      final cameFrom = <String, String?>{after: null};
      final queue = [after];
      while (queue.isNotEmpty && !cameFrom.containsKey(before)) {
        final node = queue.removeLast();
        for (final to in next[node] ?? const <String>{}) {
          if (cameFrom.containsKey(to)) continue;
          cameFrom[to] = node;
          queue.add(to);
        }
      }
      if (!cameFrom.containsKey(before)) continue;
      final path = <String>[before];
      for (var at = cameFrom[before]; at != null; at = cameFrom[at]) {
        path.add(at);
      }
      cycle = [before, ...path.reversed];
      break;
    }
    if (cycle == null) return;
    final names = cycle.map(_nameOf).toList();
    _error(
      names.first,
      'after',
      'wtd에 이미 있는 순서와 합치면 고리가 돼요: ${names.join(' → ')}',
      '이 가운데 하나의 after에서 앞 할 일을 빼요. 사용자가 이은 순서면 사용자에게 물어봐요.',
    );
  }

  // ---- 알려 주기 ----

  Object? _finalValue(String taskId, String field) {
    for (final work in works.values) {
      if (work.id == taskId) return work.result[field];
    }
    final row = snapshot.tasks[taskId];
    return row == null ? null : planViewOf(row)[field];
  }

  void _warnOverlaps(List<(String, String, int)> edges) {
    final planned = {
      for (final work in works.values)
        if (!work.frozen) work.id: work,
    };
    for (final (before, after, lag) in edges) {
      final work = planned[after];
      if (work == null || removed.contains(before)) continue;
      if (_finalValue(before, F.deleted) != false) continue;
      final start = work.result[F.start] as String?;
      final due = _finalValue(before, F.due) as String?;
      if (start == null || due == null) continue;
      if (isBefore(start, addDays(due, lag))) {
        _warn(
          work.key,
          '앞 할 일 "${_nameOf(before)}"가 끝나기($due) 전에 시작해요($start).',
        );
      }
    }
  }

  void _warnSameTitles() {
    final seen = <String, String>{};
    for (final work in works.values) {
      if (!work.isNew || work.frozen) continue;
      final title = normalizeTitle(work.result[F.title]! as String);
      final first = seen.putIfAbsent(title, () => work.key);
      if (first != work.key) {
        _warn(work.key, '계획 안에서 "$first"와 제목이 같아요. 둘 다 만들어요.');
      }
    }
  }

  List<Map<String, Object?>> _notInPlan() {
    final planned = {for (final work in works.values) work.id, ...removed};
    return [
      for (final row in snapshot.tasks.values)
        if (!row.isDeleted &&
            row.text('project_id') == project.id &&
            !planned.contains(row.id))
          {
            'id': row.id,
            'key': ?_keyOfTask[row.id],
            'title': row.title,
            'status': planViewOf(row)[F.status],
          },
    ];
  }

  // ---- 변경 묶음 만들기 ----

  void _saveLink(_Work work, LinkKind kind) {
    final after = PlanLink(
      sourceKey: input.sourceKey,
      kind: kind,
      key: work.key,
      wtdId: work.id,
      last: work.last,
    );
    if (work.link != null && work.link!.sameAs(after)) return;
    linkChanges.add(LinkChange(before: work.link, after: after));
  }

  void _emitWork(_Work work, LinkKind kind, String counter) {
    if (work.frozen) {
      // 손대지 않지만, 처음 이은 반복 할 일은 연결만 남겨요.
      if (work.row != null && work.link?.wtdId != work.id) {
        _saveLink(work, kind);
      }
      return;
    }
    if (work.isNew) {
      rows.add(
        RowChange(work.entity, work.id, RowAction.create, {
          if (work.entity != WtdEntity.project) 'project_id': project.id,
          if (work.entity == WtdEntity.project)
            ...newProjectColumns(work.result[F.title]! as String)
          else
            ...columnsOf(work.entity, work.result),
        }),
      );
      counts.update('${counter}_created', (n) => n + 1);
    } else {
      if (work.restore) {
        rows.add(RowChange(work.entity, work.id, RowAction.restore));
        counts.update('tasks_restored', (n) => n + 1);
      }
      if (work.written.isNotEmpty) {
        rows.add(
          RowChange(
            work.entity,
            work.id,
            RowAction.update,
            columnsOf(work.entity, {
              for (final field in work.written) field: work.result[field],
            }),
          ),
        );
        if (!work.restore) counts.update('${counter}_updated', (n) => n + 1);
      }
    }
    _saveLink(work, kind);

    if (!work.isNew && !work.restore && work.written.isEmpty) return;
    details.add({
      'kind': work.entity.name,
      if (work.entity != WtdEntity.project) 'key': work.key,
      if (!work.isNew) 'id': work.id,
      'title': work.result[F.title],
      'action': work.isNew
          ? 'create'
          : work.restore
          ? 'restore'
          : 'update',
      'fields': {
        for (final field in work.written)
          field: {
            if (!work.isNew) 'from': _show(field, work.current[field]),
            'to': _show(field, work.result[field]),
          },
      },
    });
  }

  void _emit() {
    final trash = [...rows];
    rows.clear();
    _emitWork(project, LinkKind.project, 'projects');
    rows.addAll(headingRows);
    // 부모를 먼저 만들어야 하위가 가리킬 수 있어요.
    final ordered = [
      ...works.values.where((w) => w.result[F.parent] == null),
      ...works.values.where((w) => w.result[F.parent] != null),
    ];
    for (final work in ordered) {
      _emitWork(work, LinkKind.task, 'tasks');
    }
    for (final work in milestones.values) {
      _emitWork(work, LinkKind.milestone, 'milestones');
    }
    rows
      ..addAll(dependencyRows)
      ..addAll(trash);
  }
}
