@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

/// 진짜 서버 프로세스와, 거기에 붙은 MCP 클라이언트예요.
class _Running {
  _Running._(this.process, this.server, this.stdoutLines, this.stderrText);

  final Process process;
  final ServerConnection server;
  final List<String> stdoutLines;
  final StringBuffer stderrText;

  static Future<_Running> start(String db, {bool canWrite = true}) async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/wtd_plan_mcp.dart',
      '--db',
      db,
      if (canWrite) ...['--mode', 'read-write'],
    ]);
    final lines = <String>[];
    final errors = StringBuffer();
    process.stderr.transform(utf8.decoder).listen(errors.write);
    final output = process.stdout.map((chunk) {
      lines.add(utf8.decode(chunk, allowMalformed: true));
      return chunk;
    });
    final client = MCPClient(Implementation(name: 'test', version: '1'));
    final server = client.connectServer(
      stdioChannel(input: output, output: process.stdin),
    );
    await server.initialize(
      InitializeRequest(
        protocolVersion: ProtocolVersion.latestSupported,
        capabilities: client.capabilities,
        clientInfo: client.implementation,
      ),
    );
    server.notifyInitialized();
    return _Running._(process, server, lines, errors);
  }

  Future<(Json, bool)> call(String name, Json arguments) async {
    final result = await server.callTool(
      CallToolRequest(name: name, arguments: arguments),
    );
    final text = (result.content.single as TextContent).text;
    expect(jsonDecode(text), result.structuredContent);
    return (result.structuredContent!, result.isError ?? false);
  }

  Future<Json> ok(String name, Json arguments) async {
    final (result, isError) = await call(name, arguments);
    expect(isError, isFalse, reason: '$result');
    return result;
  }

  /// 연결을 끊으면 서버가 스스로 꺼져야 해요.
  Future<void> stop() async {
    await server.shutdown();
    expect(
      await process.exitCode.timeout(const Duration(seconds: 20)),
      0,
      reason: '$stderrText',
    );
    final all = const LineSplitter().convert(stdoutLines.join());
    for (final line in all.where((line) => line.isNotEmpty)) {
      expect(jsonDecode(line), containsPair('jsonrpc', '2.0'));
    }
    for (final secret in ['기획서', '첫 버전', '비밀 메모']) {
      expect('$stderrText', isNot(contains(secret)));
    }
  }
}

void main() {
  late Directory dir;
  late String db;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('wtd_plan_process');
    db = '${dir.path}/wtd.sqlite';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('목록, 미리 보기, 적용, 읽기, 되돌리기를 끝까지 해요', () async {
    var run = await _Running.start(db);
    final tools = (await run.server.listTools(ListToolsRequest())).tools;
    expect(
      {for (final tool in tools) tool.name: tool.toolAnnotations?.readOnlyHint},
      {
        'preview_plan': true,
        'apply_plan': false,
        'get_plan': true,
        'undo_plan': false,
      },
    );
    for (final tool in tools) {
      final hints = tool.toolAnnotations!;
      expect(hints.destructiveHint, isNotNull);
      expect(hints.idempotentHint, isNotNull);
      expect(hints.openWorldHint, isFalse);
    }

    final plan = examplePlan();
    taskIn(plan, 'spec')['note'] = '비밀 메모';
    final preview = await run.ok('preview_plan', plan);
    expect(preview['can_apply'], isTrue);
    final applied = await run.ok('apply_plan', {
      'preview_id': preview['preview_id'],
    });

    // 껐다 켜도 이어져요.
    await run.stop();
    run = await _Running.start(db);
    final read = await run.ok('get_plan', {'source_key': 'wtd-mcp'});
    expect(tasksOf(read), hasLength(3));
    expect('$read', isNot(contains('비밀 메모')));
    expect(total(await run.ok('preview_plan', plan)), 0);

    // 틀린 계획은 도구 오류로, 어느 key인지와 함께 나와요.
    final bad = examplePlan();
    taskIn(bad, 'mac')['after'] = ['ghost'];
    final (refused, isError) = await run.call('preview_plan', bad);
    expect(isError, isTrue);
    expect(listOf(refused, 'errors').single['key'], 'mac');

    await run.ok('undo_plan', {'batch_id': applied['batch_id']});
    final (gone, isGone) = await run.call('get_plan', {
      'source_key': 'wtd-mcp',
    });
    expect(isGone, isTrue, reason: '$gone');
    await run.stop();
  });

  test('읽기 전용(기본값)으로 켜면 쓰기를 거절해요', () async {
    final writer = await _Running.start(db);
    final preview = await writer.ok('preview_plan', examplePlan());
    final applied = await writer.ok('apply_plan', {
      'preview_id': preview['preview_id'],
    });
    await writer.stop();

    final before = dumpOf(db);
    final reader = await _Running.start(db, canWrite: false);
    final next = examplePlan();
    taskIn(next, 'cloud')['status'] = 'done';
    final look = await reader.ok('preview_plan', next);
    expect(look['can_apply'], isFalse);
    for (final (name, arguments) in [
      ('apply_plan', {'preview_id': look['preview_id']}),
      ('undo_plan', {'batch_id': applied['batch_id']}),
    ]) {
      final (result, isError) = await reader.call(name, arguments);
      expect(isError, isTrue);
      expect('$result', contains('읽기 전용'));
    }
    await reader.stop();
    expect(dumpOf(db), before);
  });
}
