/// 계획의 어디가 왜 틀렸고 어떻게 고치면 되는지예요.
class PlanIssue {
  const PlanIssue({
    this.key,
    this.field,
    required this.problem,
    required this.fix,
  });

  /// 틀린 할 일이나 마일스톤의 key. 계획 전체의 문제면 비어 있어요.
  final String? key;
  final String? field;
  final String problem;
  final String fix;

  Map<String, Object?> toJson() => {
    'key': ?key,
    'field': ?field,
    'problem': problem,
    'fix': fix,
  };

  @override
  String toString() => toJson().toString();
}

/// 요청을 그대로 받을 수 없을 때 던져요. 이때는 아무것도 쓰지 않아요.
class PlanException implements Exception {
  PlanException(this.issues);

  PlanException.single(String problem, String fix, {String? key, String? field})
    : issues = [PlanIssue(key: key, field: field, problem: problem, fix: fix)];

  final List<PlanIssue> issues;

  @override
  String toString() => 'PlanException($issues)';
}
