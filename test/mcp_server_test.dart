import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/mcp/mcp_server.dart';

class RpcClient {
  RpcClient(this.port, this.token);
  final int port;
  String token;
  String? session;
  final client = HttpClient();
  int nextId = 0;
  Future<(int, dynamic, HttpHeaders)> request(Object? data,
      {String method = 'POST',
      Map<String, String> headers = const {},
      String route = '/mcp'}) async {
    final request =
        await client.openUrl(method, Uri.parse('http://127.0.0.1:$port$route'));
    request.headers.set('Authorization', 'Bearer $token');
    request.headers.set('Accept', 'application/json, text/event-stream');
    request.headers.set('Content-Type', 'application/json');
    if (session != null) {
      request.headers.set('Mcp-Session-Id', session!);
      request.headers.set('MCP-Protocol-Version', '2025-11-25');
    }
    headers.forEach(request.headers.set);
    if (method == 'POST')
      request.write(data is String ? data : jsonEncode(data));
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();
    return (
      response.statusCode,
      body.isEmpty ? null : jsonDecode(body),
      response.headers
    );
  }

  Future<dynamic> rpc(String method,
          [Map<String, dynamic> params = const {}]) async =>
      (await request({
        'jsonrpc': '2.0',
        'id': nextId++,
        'method': method,
        'params': params
      }))
          .$2;
  Future<void> initialize({bool finish = true}) async {
    final (_, message, headers) = await request({
      'jsonrpc': '2.0',
      'id': nextId++,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-11-25',
        'capabilities': {},
        'clientInfo': {'name': 'test', 'version': '1'}
      }
    });
    expect(message['result']['protocolVersion'], '2025-11-25');
    session = headers.value('Mcp-Session-Id');
    expect(session, isNotEmpty);
    if (finish)
      expect(
          (await request(
                  {'jsonrpc': '2.0', 'method': 'notifications/initialized'}))
              .$1,
          202);
  }

  void close() => client.close(force: true);
}

void main() {
  late McpHttpServer server;
  late RpcClient client;
  var writes = 0;
  Future<void> start({bool control = false}) async {
    server = McpHttpServer(
        token: newMcpToken(),
        version: 'test',
        allowControl: control,
        tools: [
          McpTool('read', 'read state', {}, (_) => {'value': writes}),
          McpTool('write', 'write state', {
            'amount': {'type': 'integer', 'minimum': 0, 'maximum': 100}
          }, (args) {
            writes += args['amount'] as int;
            return {'value': writes};
          }, required: ['amount'], readOnly: false)
        ]);
    await server.start(0);
    client = RpcClient(server.port, server.token);
  }

  setUp(() {
    writes = 0;
  });
  tearDown(() async {
    client.close();
    await server.close();
  });

  test('initialization, discovery, structured results and session deletion',
      () async {
    await start(control: true);
    await client.initialize();
    final tools = await client.rpc('tools/list');
    expect(tools['result']['tools'].length, 2);
    final reply = await client.rpc('tools/call', {
      'name': 'write',
      'arguments': {'amount': 3}
    });
    expect(reply['result']['structuredContent']['value'], 3);
    expect(jsonDecode(reply['result']['content'][0]['text'])['value'], 3);
    expect(reply['result']['isError'], false);
    expect((await client.request(null, method: 'DELETE')).$1, 200);
    expect(
        (await client.request({'jsonrpc': '2.0', 'id': 8, 'method': 'ping'}))
            .$1,
        404);
  });
  test('read-only mode both hides and denies control tools', () async {
    await start();
    await client.initialize();
    final tools = await client.rpc('tools/list');
    expect((tools['result']['tools'] as List).map((t) => t['name']), ['read']);
    final denied = await client.rpc('tools/call', {
      'name': 'write',
      'arguments': {'amount': 20}
    });
    expect(denied['result']['isError'], true);
    expect(writes, 0);
  });
  test('requires token and validates Host and Origin before processing',
      () async {
    await start();
    expect(
        (await client.request({}, headers: {'Authorization': 'Bearer wrong'}))
            .$1,
        401);
    expect(
        (await client.request({},
                headers: {'Host': 'attacker.example:${server.port}'}))
            .$1,
        403);
    expect(
        (await client
                .request({}, headers: {'Origin': 'https://attacker.example'}))
            .$1,
        403);
    expect((await client.request({}, headers: {'Origin': 'null'})).$1, 403);
    expect(writes, 0);
  });
  test('checks lifecycle, headers, methods, paths and body limits', () async {
    await start();
    await client.initialize(finish: false);
    expect((await client.rpc('tools/list'))['error']['code'], -32600);
    await client
        .request({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    expect(
        (await client.request({'jsonrpc': '2.0', 'id': 99, 'method': 'ping'},
                headers: {'MCP-Protocol-Version': 'unknown'}))
            .$1,
        400);
    expect(
        (await client.request({}, headers: {'Content-Type': 'text/plain'})).$1,
        415);
    expect(
        (await client.request({}, headers: {'Accept': 'text/plain'})).$1, 406);
    expect((await client.request(null, method: 'GET')).$1, 405);
    expect((await client.request({}, route: '/other')).$1, 404);
    expect((await client.request({}, route: '/mcp?token=bad')).$1, 404);
    try {
      expect((await client.request('x' * 65537)).$1, 413);
    } on HttpException {
      // Rejecting a chunked upload may close its socket before the response arrives.
      expect(writes, 0);
    }
    expect((await client.rpc('tools/call', {'name': 'read'}))['result']['isError'], false);
  });
  test(
      'rejects malformed JSON, batches, invalid IDs and invalid arguments without mutation',
      () async {
    await start(control: true);
    await client.initialize();
    expect((await client.request('{oops')).$2['error']['code'], -32700);
    expect((await client.request([])).$2['error']['code'], -32600);
    expect(
        (await client.request({'jsonrpc': '2.0', 'id': null, 'method': 'ping'}))
            .$2['error']['code'],
        -32600);
    for (final args in [
      {},
      {'amount': -1},
      {'amount': 101},
      {'amount': 1.5},
      {'amount': '5'},
      {'amount': 1, 'command': 'anything'}
    ]) {
      expect(
          (await client.rpc(
                  'tools/call', {'name': 'write', 'arguments': args}))['error']
              ['code'],
          -32602);
    }
    expect(
        (await client.rpc('tools/call', {'name': 'unknown'}))['error']['code'],
        -32602);
    expect((await client.rpc('unknown/method'))['error']['code'], -32601);
    expect(writes, 0);
  });
  test('session termination cancels queued operations', () async {
    final release = Completer<void>();
    var started = false;
    server = McpHttpServer(
        token: newMcpToken(),
        version: 'test',
        allowControl: true,
        tools: [
          McpTool('slow', 'slow operation', {}, (_) async {
            started = true;
            await release.future;
            writes++;
            return {'value': writes};
          }, readOnly: false)
        ]);
    await server.start(0);
    client = RpcClient(server.port, server.token);
    await client.initialize();
    final first = client.rpc('tools/call', {'name': 'slow'});
    while (!started) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final second = client.rpc('tools/call', {'name': 'slow'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await client.request(null, method: 'DELETE');
    release.complete();
    await first;
    expect((await second)['result']['isError'], true);
    expect(writes, 1);
  });
}
