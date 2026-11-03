import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/mcp/agent_access.dart';
import 'package:coriander_player/mcp/mcp_server.dart';
import 'package:coriander_player/storage/safe_json.dart';
import 'mcp_server_test.dart' show RpcClient;

Future<int> freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  late Directory folder;
  late AgentAccess access;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('coriander-agent-');
    access = AgentAccess(
        directory: () async => folder.path,
        tools: () => [
              McpTool('read', 'read', {}, (_) => {'ok': true}),
              McpTool('control', 'control', {}, (_) => {'ok': true},
                  readOnly: false),
            ]);
    await access.initialize();
  });
  tearDown(() async {
    await access.close();
    access.dispose();
    await folder.delete(recursive: true);
  });
  test(
      'default off, read-only enable, permission change, token rotation and disable',
      () async {
    expect(access.enabled, false);
    expect(access.running, false);
    expect(access.token, isEmpty);
    await access.configure(enabled: true, port: await freePort());
    expect(access.running, true);
    expect(access.allowControl, false);
    final client = RpcClient(access.port, access.token);
    await client.initialize();
    expect(((await client.rpc('tools/list'))['result']['tools'] as List).length,
        1);
    await access.configure(allowControl: true);
    expect(
        (await client.request({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}))
            .$1,
        404);
    client.session = null;
    await client.initialize();
    expect(((await client.rpc('tools/list'))['result']['tools'] as List).length,
        2);
    final previous = access.token;
    await access.configure(rotateToken: true);
    expect(access.token, isNot(previous));
    expect(
        (await client.request({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'}))
            .$1,
        401);
    final backup =
        await readJsonSafely('${folder.path}/agent_access.json.bak', {}) as Map;
    expect(backup['token'], access.token);
    await access.configure(enabled: false);
    expect(access.running, false);
    final saved = jsonDecode(
        await File('${folder.path}/agent_access.json').readAsString());
    final savedBackup = jsonDecode(
        await File('${folder.path}/agent_access.json.bak').readAsString());
    expect(saved['enabled'], false);
    expect(savedBackup['enabled'], false);
    client.close();
  });
  test('occupied port stays stopped and can be retried without crashing',
      () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    await access.configure(enabled: true, port: socket.port);
    expect(access.running, false);
    expect(access.error, isNotNull);
    await socket.close();
    await access.configure(enabled: true);
    expect(access.running, true);
    expect(
        jsonDecode(access.httpConfiguration)['mcpServers']['coriander-player']
            ['url'],
        access.endpoint);
    expect(access.codexConfiguration, isNot(contains(access.token)));
  });
  test('invalid settings fail closed and do not leak stored credentials',
      () async {
    await File('${folder.path}/agent_access.json').writeAsString('{invalid');
    final broken = AgentAccess(directory: () async => folder.path);
    await broken.initialize();
    expect(broken.enabled, false);
    expect(broken.running, false);
    expect(broken.error, isNotNull);
    await broken.close();
    broken.dispose();
  });
}
