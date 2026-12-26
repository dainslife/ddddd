import '../core/changes.dart';
import '../core/snapshot.dart';

/// 이미 쓴 묶음의 영수증이에요.
class BatchReceipt {
  const BatchReceipt({
    required this.batchId,
    required this.projectId,
    required this.counts,
    this.isUndone = false,
  });

  final String batchId;
  final String projectId;
  final Map<String, int> counts;
  final bool isUndone;
}

/// 미리 본 뒤에 데이터가 바뀌어서 쓰지 않았어요.
class StaleSnapshotException implements Exception {
  const StaleSnapshotException();
}

/// 되돌릴 수 없는 이유예요. 이때는 아무것도 되돌리지 않아요.
class UndoRefusedException implements Exception {
  const UndoRefusedException(this.reason, {this.conflicts = const []});

  final UndoRefusal reason;

  /// 그 뒤에 바뀐 것들이에요. 제목과 메모 내용은 담지 않아요.
  final List<Map<String, Object?>> conflicts;
}

enum UndoRefusal { notFound, notOurs, changedSince }

/// `wtd_plan`이 wtd와 닿는 유일한 자리예요.
///
/// 맥에서는 이 인터페이스를 wtd의 저장소와 명령으로 구현하면 돼요.
/// 지켜야 할 약속은 `docs/integration-guide.md`에 정리해 뒀어요.
abstract interface class PlanStore {
  /// 프로젝트, 제목이 같은 열린 프로젝트, 연결을 한순간의 모습으로 읽어요.
  Future<PlanSnapshot> read(PlanScope scope);

  /// [scope]의 상태 지문이에요. `(await read(scope)).fingerprint`와 같아요.
  Future<String> fingerprint(PlanScope scope);

  /// [changes]를 한 트랜잭션으로 써요. 하나라도 실패하면 모두 없던 일이 돼요.
  ///
  /// 같은 트랜잭션 안에서 먼저 두 가지를 봐요.
  /// - [requestId]로 이미 쓴 묶음이 있으면 쓰지 않고 그 영수증을 돌려줘요.
  /// - 지문이 [expectedFingerprint]와 다르면 [StaleSnapshotException]을 던져요.
  Future<BatchReceipt> writeBatch(
    ChangeSet changes, {
    required String requestId,
    required PlanScope scope,
    required String expectedFingerprint,
  });

  /// [requestId]로 쓴 묶음을 찾아요. 서버를 껐다 켜도 남아 있어야 해요.
  Future<BatchReceipt?> findBatch(String requestId);

  /// [writeBatch]가 쓴 묶음을 연결까지 통째로 되돌려요. 이미 되돌렸으면
  /// 아무것도 하지 않고 영수증을 돌려줘요. 못 하면 [UndoRefusedException].
  Future<BatchReceipt> undoBatch(String batchId);

  Future<void> close();
}
