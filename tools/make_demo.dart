import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:wtd_plan/sqlite_store.dart';
import 'package:wtd_plan/wtd_plan.dart';

/// 예제 계획을 진짜 도구로 넣고, 저장된 결과를 읽어 `docs/demo/gantt.html`을
/// 그려요. `--check`를 주면 쓰지 않고 지금 파일과 같은지만 봐요.
Future<void> main(List<String> args) async {
  final dir = Directory.systemTemp.createTempSync('wtd_plan_demo');
  try {
    final page = await _build('${dir.path}/demo.sqlite');
    final file = File('docs/demo/gantt.html');
    if (args.contains('--check')) {
      if (!file.existsSync() || file.readAsStringSync() != page) {
        stderr.writeln('간트가 낡았어요. dart run tools/make_demo.dart로 다시 만들어요.');
        exitCode = 1;
      }
    } else {
      file.writeAsStringSync(page);
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}

typedef _Json = Map<String, Object?>;

List<_Json> _list(_Json json, String field) =>
    (json[field]! as List<Object?>).cast<_Json>();

Future<String> _build(String path) async {
  final ids = Uuid7(now: () => DateTime.utc(2026, 12, 26), random: Random(1));
  final store = SqliteStore.open(path, ids: ids);
  final service = PlanService(
    store: store,
    now: ids.now,
    newId: ids.next,
    canWrite: true,
  );
  final plan =
      jsonDecode(File('docs/demo/plan.json').readAsStringSync()) as _Json;
  Future<_Json> put() async {
    final preview = await service.preview(plan);
    await service.apply({'preview_id': preview['preview_id']});
    return preview;
  }

  Future<_Json> read() => service.get({'source_key': plan['source_key']});

  final firstPreview = await put();
  final first = await read();

  // 사용자가 wtd에서 마일스톤을 이틀 미뤄요.
  store.userWrite(
    RowChange(
      WtdEntity.milestone,
      _list(first, 'milestones').single['id']! as String,
      RowAction.update,
      {'date': '2027-01-02'},
    ),
  );
  // AI는 진행 상황과 새 할 일을 더해서 같은 계획을 다시 보내요.
  final tasks = _list(plan, 'tasks');
  tasks.singleWhere((task) => task['key'] == 'cloud')['status'] = 'done';
  tasks.singleWhere((task) => task['key'] == 'mac')['status'] = 'doing';
  plan['tasks'] = [
    ...tasks,
    {
      'key': 'polish',
      'title': '써 보며 고치기',
      'section': '만들기',
      'days': 2,
      'after': ['mac'],
    },
  ];
  final secondPreview = await put();
  final second = await read();
  final third = await service.preview(plan);
  await store.close();

  int count(_Json preview, String name) =>
      (preview['summary']! as _Json)[name]! as int;
  if (count(third, 'total_changes') != 0 ||
      _list(secondPreview, 'kept_user_edits').length != 1) {
    throw StateError('예제 결과가 설명과 달라요.');
  }

  return _page(
    first: _chart(first, 'first'),
    firstText:
        '할 일 ${count(firstPreview, 'tasks_created')}개, '
        '순서 ${count(firstPreview, 'dependencies_added')}개, '
        '마일스톤 ${count(firstPreview, 'milestones_created')}개가 생겼어요.',
    second: _chart(second, 'second'),
    secondText:
        '새로 생긴 할 일 ${count(secondPreview, 'tasks_created')}개, '
        '상태만 바뀐 할 일 ${count(secondPreview, 'tasks_updated')}개예요. '
        '두 벌이 된 할 일은 없어요.',
    table: _table(first, second),
  );
}

const _statusNames = {'todo': '할 일', 'doing': '하는 중', 'done': '완료'};
const _firstDay = '2026-12-26';
const _days = 8;
const _dayWidth = 43.0;
const _width = _days * _dayWidth;

String _esc(Object? text) => const HtmlEscape().convert('$text');

int _dayOf(Object? date) =>
    DateTime.parse('${date}T00:00:00Z')
        .difference(DateTime.parse('${_firstDay}T00:00:00Z'))
        .inDays;

String _short(Object? date) {
  final parts = '$date'.split('-');
  return '${int.parse(parts[1])}/${int.parse(parts[2])}';
}

String _chart(_Json plan, String id) {
  const top = 28.0;
  const rowHeight = 52.0;
  const barHeight = 18.0;
  final tasks = _list(plan, 'tasks');
  final milestones = _list(plan, 'milestones');
  final height = top + rowHeight * (tasks.length + milestones.length) + 6;
  final out = StringBuffer(
    '<svg viewBox="0 0 $_width $height" role="img" aria-labelledby="$id-h">',
  );
  for (var day = 0; day < _days; day++) {
    final date = DateTime.utc(2026, 12, 26 + day);
    final x = day * _dayWidth;
    out.write(
      '<line class="grid" x1="$x" x2="$x" y1="20" y2="$height"/>'
      '<text class="axis" x="${x + _dayWidth / 2}" y="13" '
      'text-anchor="middle">${date.month}/${date.day}</text>',
    );
  }

  final bars = <String, (double left, double right, double y)>{};
  for (final (index, task) in tasks.indexed) {
    final left = _dayOf(task['start']) * _dayWidth + 1;
    final right = (_dayOf(task['due']) + 1) * _dayWidth - 1;
    bars[task['key']! as String] = (left, right, top + index * rowHeight + 24);
  }
  for (final task in tasks) {
    final (left, right, y) = bars[task['key']]!;
    final status = task['status']! as String;
    final words =
        '${task['title']}: ${_short(task['start'])}~${_short(task['due'])}, '
        '${_statusNames[status]}';
    out.write(
      '<g class="mark" tabindex="0" data-tip="${_esc(words)}">'
      '<rect class="hit" x="$left" y="${y - 22}" '
      'width="${max(right - left, 150)}" height="${barHeight + 26}"/>'
      '<text class="name" x="${left + 14}" y="${y - 7}">'
      '${_esc(task['title'])}<tspan class="state"> · '
      '${_statusNames[status]}</tspan></text>'
      '<rect class="$status" x="$left" y="$y" rx="4" '
      'width="${right - left}" height="$barHeight"/></g>',
    );
  }
  for (final task in tasks) {
    final (left, _, y) = bars[task['key']]!;
    for (final before in (task['after'] as List<Object?>?) ?? const []) {
      final (fromLeft, fromRight, fromY) = bars[before]!;
      final x = left + 6;
      final from = x.clamp(fromLeft + 6, fromRight - 6);
      final bottom = fromY + barHeight;
      out.write(
        '<path class="flow" d="M$from ${bottom}V${bottom + 6}H${x}V${y - 5}"/>'
        '<path class="tip" d="M${x - 4} ${y - 6}h8l-4 5z"/>',
      );
    }
  }
  for (final (index, item) in milestones.indexed) {
    final x = (_dayOf(item['date']) + 0.5) * _dayWidth;
    final y = top + (tasks.length + index) * rowHeight + 28;
    final isRight = x > _width / 2;
    final words = '${item['title']}: ${_short(item['date'])}, 마일스톤';
    out.write(
      '<g class="mark" tabindex="0" data-tip="${_esc(words)}">'
      '<rect class="hit" x="${isRight ? x - 130 : x - 20}" y="${y - 20}" '
      'width="150" height="40"/>'
      '<path class="goal" d="M$x ${y - 9}l9 9l-9 9l-9 -9z"/>'
      '<text class="name" x="${isRight ? x - 16 : x + 16}" y="${y + 5}" '
      'text-anchor="${isRight ? 'end' : 'start'}">'
      '${_esc(item['title'])}</text></g>',
    );
  }
  out.write('</svg>');
  return '$out';
}

String _table(_Json first, _Json second) {
  final out = StringBuffer(
    '<table><thead><tr><th>이름</th><th>처음</th><th>다시 넣은 뒤</th></tr></thead><tbody>',
  );
  String cell(_Json? item) {
    if (item == null) return '없음';
    if (item['date'] != null) return _short(item['date']);
    return '${_short(item['start'])}~${_short(item['due'])}<br>'
        '${_statusNames[item['status']]}';
  }

  for (final field in ['tasks', 'milestones']) {
    final before = {for (final item in _list(first, field)) item['id']: item};
    for (final item in _list(second, field)) {
      out.write(
        '<tr><th scope="row">${_esc(item['title'])}</th>'
        '<td>${cell(before[item['id']])}</td><td>${cell(item)}</td></tr>',
      );
    }
  }
  out.write('</tbody></table>');
  return '$out';
}

String _page({
  required String first,
  required String firstText,
  required String second,
  required String secondText,
  required String table,
}) =>
    '''
<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>계획 넣기 예제 간트</title>
<!-- tools/make_demo.dart가 만든 파일이에요. 직접 고치지 않아요. -->
<style>
:root {
  color-scheme: light dark;
  --surface: light-dark(#ffffff, #191919);
  --ink: light-dark(#191919, #efefef);
  --muted: light-dark(#666666, #9c9c9c);
  --line: light-dark(#e6e6e6, #333333);
  --todo: light-dark(#257de0, #338ced);
  --doing: light-dark(#f47230, #e76624);
  --done: light-dark(#00b894, #00a888);
}
body { margin: 0; background: var(--surface); color: var(--ink);
  font: 16px/1.55 system-ui, -apple-system, "Apple SD Gothic Neo", "Noto Sans KR", sans-serif;
  word-break: keep-all; }
main { max-width: 560px; margin: 0 auto; padding: 24px 16px 48px; }
h1 { font-size: 24px; line-height: 1.3; margin: 0 0 8px; }
h2 { font-size: 18px; margin: 36px 0 4px; }
p { margin: 0 0 12px; }
ul { margin: 0 0 12px; padding-left: 20px; }
.legend { display: flex; flex-wrap: wrap; gap: 4px 16px; margin: 16px 0 0;
  padding: 0; list-style: none; color: var(--muted); font-size: 14px; }
.legend i { display: inline-block; width: 12px; height: 12px; margin-right: 6px;
  border-radius: 3px; vertical-align: -1px; }
.legend i.goal { transform: rotate(45deg) scale(.8); border-radius: 0; background: var(--ink); }
i.todo { background: var(--todo); } i.doing { background: var(--doing); } i.done { background: var(--done); }
svg { display: block; width: 100%; height: auto; }
.grid { stroke: var(--line); }
.axis { fill: var(--muted); font-size: 12px; }
.name { fill: var(--ink); font-size: 13px; }
.state { fill: var(--muted); }
.hit { fill: transparent; }
rect.todo { fill: var(--todo); } rect.doing { fill: var(--doing); } rect.done { fill: var(--done); }
path.goal { fill: var(--ink); }
.flow { fill: none; stroke: var(--muted); stroke-width: 1.5; }
.tip { fill: var(--muted); }
.mark { cursor: pointer; }
.mark:focus { outline: none; }
.mark:focus-visible .hit { stroke: var(--muted); }
#tip { position: fixed; z-index: 1; max-width: 260px; padding: 6px 10px; border-radius: 6px;
  background: var(--ink); color: var(--surface); font-size: 14px; pointer-events: none; }
summary { margin-top: 36px; cursor: pointer; padding: 8px 0; }
table { width: 100%; border-collapse: collapse; font-size: 14px; }
th, td { text-align: left; vertical-align: top; padding: 8px 8px 8px 0; border-top: 1px solid var(--line); font-weight: 400; }
thead th { color: var(--muted); border-top: 0; }
</style>
</head>
<body>
<main>
<h1>같은 계획을 다시 넣어도 두 벌이 되지 않아요</h1>
<p>예제 계획을 시험용 저장소에 진짜로 넣고, 저장된 값을 읽어서 그렸어요. 실제 wtd 화면은 아니에요.</p>
<ul class="legend"><li><i class="todo"></i>할 일</li><li><i class="doing"></i>하는 중</li><li><i class="done"></i>완료</li><li><i class="goal"></i>마일스톤</li></ul>

<h2 id="first-h">1. 처음 넣은 모습</h2>
<p>$firstText</p>
$first

<h2 id="second-h">2. 다시 넣은 모습</h2>
<p>그사이 두 가지가 있었어요.</p>
<ul>
<li>사용자가 마일스톤을 12/31에서 1/2로 옮겼어요.</li>
<li>AI가 진행 상황과 새 할 일 하나를 더해 같은 계획을 다시 넣었어요. 계획 속 마일스톤 날짜는 아직 12/31이에요.</li>
</ul>
<p>$secondText 마일스톤은 사용자가 옮긴 1/2에 그대로 있어요.</p>
$second
<p>이 상태에서 한 번 더 넣으면 바뀌는 것이 0개예요.</p>

<details><summary>표로 보기</summary>
$table
</details>
</main>
<div id="tip" role="status" hidden></div>
<script>
const tip = document.getElementById('tip');
const show = (mark) => {
  tip.textContent = mark.dataset.tip;
  tip.hidden = false;
  const at = mark.getBoundingClientRect();
  const left = Math.min(Math.max(8, at.left), innerWidth - tip.offsetWidth - 8);
  tip.style.left = left + 'px';
  tip.style.top = Math.max(8, at.top - tip.offsetHeight - 4) + 'px';
};
const hide = () => { tip.hidden = true; };
for (const mark of document.querySelectorAll('.mark')) {
  mark.addEventListener('pointerenter', () => show(mark));
  mark.addEventListener('pointerleave', hide);
  mark.addEventListener('focus', () => show(mark));
  mark.addEventListener('blur', hide);
}
addEventListener('scroll', hide, { passive: true });
</script>
</body>
</html>
''';
