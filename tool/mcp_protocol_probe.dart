import 'dart:convert';
import 'dart:io';
import 'package:coriander_player/mcp/mcp_server.dart';

/// Headless test fixture for official MCP SDK interoperability; no real player.
Future<void> main() async {
  var playing = false;
  final server = McpHttpServer(token: Platform.environment['CORIANDER_MCP_TEST_TOKEN']!,
    version: 'test', allowControl: true, tools: [
      McpTool('get_player_state', 'Get the test playback state.', {}, (_) => {'playing': playing}),
      McpTool('pause_playback', 'Pause the test playback state.', {}, (_) { playing = false; return {'playing': playing}; }, readOnly: false),
      McpTool('resume_playback', 'Resume the test playback state.', {}, (_) { playing = true; return {'playing': playing}; }, readOnly: false),
    ]);
  await server.start(0);
  stdout.writeln(jsonEncode({'port': server.port}));
  await stdin.drain<void>();
  await server.close();
}
