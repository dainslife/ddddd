import 'changes.dart';

/// 사용자가 고친 값을 지킨 이유예요.
enum KeptReason {
  /// 계획은 그대로인데 사용자가 바꿨어요.
  userChanged('user_changed'),

  /// 계획과 사용자가 둘 다 바꿨어요.
  bothChanged('both_changed'),

  /// 닫힌 할 일은 다시 열지 않아요.
  notReopened('completed_not_reopened'),

  /// 사용자가 휴지통에 버렸어요.
  trashed('trashed_by_user'),

  /// 계획 값을 쓰면 사용자가 고친 날짜와 앞뒤가 뒤집혀요.
  wouldInvertDates('would_invert_dates');

  const KeptReason(this.code);
  final String code;
}

/// 계획 하나를 지금 상태에 대 본 결과예요. 아직 아무것도 쓰지 않았어요.
class PlanOutcome {
  const PlanOutcome({
    required this.changes,
    required this.details,
    required this.keptUserEdits,
    required this.possibleDuplicates,
    required this.notInPlan,
    required this.warnings,
  });

  final ChangeSet changes;

  // 아래는 도구 결과에 그대로 나가는 JSON이에요.
  final List<Map<String, Object?>> details;
  final List<Map<String, Object?>> keptUserEdits;
  final List<Map<String, Object?>> possibleDuplicates;
  final List<Map<String, Object?>> notInPlan;
  final List<Map<String, Object?>> warnings;
}
