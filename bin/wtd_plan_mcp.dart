import 'dart:io';
import 'dart:math';

import 'package:dart_mcp/stdio.dart';
import 'package:wtd_plan/sqlite_store.dart';
import 'package:wtd_plan/wtd_plan.dart';

const _usage =
    '사용법: wtd_plan_mcp --db <파일> [--mode read-only|read-write]\n'
    '  --db    시험용 SQLite 파일. read-write면 없을 때 새로 만들어요.\n'
    '  --mode  기본은 read-only예요.';

/// stdout에는 MCP 메시지만 나가요. 사람이 볼 것은 모두 stderr로 보내요.
Future<void> main(List<String> args) async {
  final (:db, :canWrite) = _parse(args);
  final ids = Uuid7(now: DateTime.now, random: Random.secure());

  final SqliteStore store;
  try {
    store = SqliteStore.open(db, ids: ids, readOnly: !canWrite);
  } on NotATestStoreException {
    _quit('이 파일은 wtd_plan의 시험용 저장소가 아니라서 열지 않았어요.');
  } catch (error) {
    _quit(
      'DB를 열 수 없어요(${error.runtimeType}). '
      '${canWrite ? '경로를 확인해요.' : '처음이면 --mode read-write로 한 번 켜서 만들어요.'}',
    );
  }

  final server = PlanServer(
    stdioChannel(input: stdin, output: stdout),
    PlanService(
      store: store,
      now: DateTime.now,
      newId: ids.next,
      canWrite: canWrite,
    ),
    log: (line) => stderr.writeln('[wtd_plan] $line'),
  );
  stderr.writeln(
    '[wtd_plan] ready mode=${canWrite ? 'read-write' : 'read-only'}',
  );
  await server.done;
  await store.close();
}

({String db, bool canWrite}) _parse(List<String> args) {
  String? db;
  var mode = 'read-only';
  for (var i = 0; i < args.length; i += 2) {
    if (args[i] == '--help' || i + 1 >= args.length) _quit(_usage);
    switch (args[i]) {
      case '--db':
        db = args[i + 1];
      case '--mode':
        mode = args[i + 1];
      default:
        _quit(_usage);
    }
  }
  if (db == null || (mode != 'read-only' && mode != 'read-write')) {
    _quit(_usage);
  }
  return (db: db, canWrite: mode == 'read-write');
}

Never _quit(String message) {
  stderr.writeln(message);
  exit(64);
}
