import 'dart:convert';

import '../wtd_rules.dart';

enum LinkKind { project, section, task, milestone, dependency }

/// (`source_key`, `key`)가 wtd의 무엇인지와, 이 기능이 마지막에 넣은 값이에요.
class PlanLink {
  const PlanLink({
    required this.sourceKey,
    required this.kind,
    required this.key,
    required this.wtdId,
    required this.last,
  });

  final String sourceKey;
  final LinkKind kind;

  /// project는 빈 글자, section은 구획 제목, dependency는 [dependencyKey]예요.
  final String key;
  final String wtdId;
  final Map<String, Object?> last;

  static String dependencyKey(String before, String after) =>
      jsonEncode([before, after]);

  (String before, String after) get dependencyEnds {
    final ends = (jsonDecode(key) as List<Object?>).cast<String>();
    return (ends[0], ends[1]);
  }

  Map<String, Object?> toJson() => {
    'source_key': sourceKey,
    'kind': kind.name,
    'key': key,
    'wtd_id': wtdId,
    'last': last,
  };

  static PlanLink fromJson(Map<String, Object?> json) => PlanLink(
    sourceKey: json['source_key']! as String,
    kind: LinkKind.values.byName(json['kind']! as String),
    key: json['key']! as String,
    wtdId: json['wtd_id']! as String,
    last: (json['last']! as Map<Object?, Object?>).cast<String, Object?>(),
  );

  bool sameAs(PlanLink other) =>
      jsonEncode(toJson()) == jsonEncode(other.toJson());
}

/// 저장소에서 무엇을 읽을지예요.
class PlanScope {
  const PlanScope({
    this.sourceKey,
    this.projectId,
    this.projectTitle,
    this.ids = const {},
  });

  final String? sourceKey;

  /// 있으면 이 프로젝트를, 없으면 [sourceKey]에 연결된 프로젝트를 읽어요.
  final String? projectId;

  /// 있으면 제목이 같은 열린 프로젝트를 함께 찾아요.
  final String? projectTitle;

  /// 계획에 `id`로 적힌 할 일과 마일스톤이에요. 어디에 있든 읽어요.
  final Set<String> ids;
}

/// 한순간의 wtd 상태예요. 계획 계산은 이것만 보고 해요.
class PlanSnapshot {
  PlanSnapshot({
    this.project,
    this.sameTitleProjects = const [],
    this.projectSourceKeys = const [],
    this.links = const [],
    Iterable<WtdRow> headings = const [],
    Iterable<WtdRow> tasks = const [],
    Iterable<WtdRow> dependencies = const [],
    Iterable<WtdRow> milestones = const [],
  }) : headings = {for (final row in headings) row.id: row},
       tasks = {for (final row in tasks) row.id: row},
       dependencies = {for (final row in dependencies) row.id: row},
       milestones = {for (final row in milestones) row.id: row};

  final WtdRow? project;
  final List<WtdRow> sameTitleProjects;

  /// 이 프로젝트에 연결된 source_key 전부예요.
  final List<String> projectSourceKeys;
  final List<PlanLink> links;

  // 살아 있는 것은 모두, 휴지통에 있는 것은 연결됐거나 id로 물은 것만 담아요.
  final Map<String, WtdRow> headings;
  final Map<String, WtdRow> tasks;

  /// 위 할 일에서 순서를 따라 닿는 것까지 모두 담아요. 고리를 찾는 데 필요해요.
  final Map<String, WtdRow> dependencies;
  final Map<String, WtdRow> milestones;

  /// 상태 지문이에요. 하나라도 바뀌면 달라져요. 제목과 메모가 들어 있으니
  /// 로그나 결과에 내보내지 않아요.
  late final String fingerprint = jsonEncode([
    [?project, ...sameTitleProjects].map(_row).toList(),
    for (final group in [headings, tasks, dependencies, milestones])
      [for (final id in group.keys.toList()..sort()) _row(group[id]!)],
    links.map((link) => jsonEncode(link.toJson())).toList()..sort(),
  ]);

  static List<Object?> _row(WtdRow row) => [
    row.id,
    for (final column in wtdColumns[row.entity]!.keys) row.fields[column],
  ];
}

/// 같은 제목인지 볼 때 쓰는 모양이에요. 띄어쓰기 수와 대소문자는 무시해요.
String normalizeTitle(String title) =>
    title.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
