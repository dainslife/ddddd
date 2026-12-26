import '../wtd_rules.dart';
import 'snapshot.dart';

enum RowAction { create, update, trash, restore }

/// wtd 한 줄에 할 일이에요. 휴지통 시각은 저장소가 쓰는 순간에 적어요.
class RowChange {
  const RowChange(this.entity, this.id, this.action, [this.set = const {}]);

  final WtdEntity entity;
  final String id;
  final RowAction action;

  /// 바꿀 wtd 칸. create에서 빠진 칸은 비어 있는 것으로 만들어요.
  final Map<String, Object?> set;
}

/// 연결 하나의 앞뒤예요. [after]가 없으면 연결을 지워요.
class LinkChange {
  const LinkChange({this.before, this.after});

  final PlanLink? before;
  final PlanLink? after;
}

/// 한 트랜잭션으로 쓸 변경 묶음이에요. [rows]는 적힌 순서대로 쓰면 돼요.
class ChangeSet {
  const ChangeSet({
    required this.sourceKey,
    required this.projectId,
    required this.rows,
    required this.links,
    required this.counts,
  });

  final String sourceKey;
  final String projectId;
  final List<RowChange> rows;
  final List<LinkChange> links;
  final Map<String, int> counts;

  bool get isEmpty => rows.isEmpty && links.isEmpty;
}
