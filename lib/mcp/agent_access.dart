import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import '../app_settings.dart';
import '../storage/safe_json.dart';
import 'mcp_server.dart';
import 'player_tools.dart';

class AgentAccess extends ChangeNotifier {
  AgentAccess(
      {Future<String> Function()? directory, List<McpTool> Function()? tools})
      : _directory = directory ?? (() async => (await getAppDataDir()).path),
        _tools = tools ?? (() => PlayerMcpTools().tools);
  static final instance = AgentAccess();
  final Future<String> Function() _directory;
  final List<McpTool> Function() _tools;
  McpHttpServer? _server;
  bool enabled = false, allowControl = false, busy = false;
  int port = 17683;
  String _token = '';
  String? error, lastCall;
  DateTime? lastCallAt;
  bool? lastCallSucceeded;
  bool get running => _server != null;
  String get endpoint => 'http://127.0.0.1:$port/mcp';
  String get token => _token;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final data =
          await readJsonSafely('${await _directory()}/agent_access.json', {})
              as Map;
      if (data.isNotEmpty) {
        if (data['version'] != 1 ||
            data['enabled'] is! bool ||
            data['allowControl'] is! bool ||
            data['port'] is! int ||
            (data['port'] as int) < 1024 ||
            (data['port'] as int) > 65535 ||
            data['token'] is! String ||
            ((data['token'] as String).isNotEmpty &&
                !RegExp(r'^[A-Za-z0-9_-]{43}$')
                    .hasMatch(data['token'] as String))) {
          throw const FormatException('Invalid agent settings');
        }
        enabled = data['enabled'] as bool;
        allowControl = data['allowControl'] as bool;
        port = data['port'] as int;
        _token = data['token'] as String;
        if (enabled && _token.isEmpty)
          throw const FormatException('Missing access token');
      }
      if (enabled) await _start();
    } catch (_) {
      enabled = false;
      error = 'AI Agent 接入未启动，请检查连接设置后重新开启。';
    }
    notifyListeners();
  }

  Future<void> _start() async {
    final server = McpHttpServer(
        token: _token,
        tools: _tools(),
        version: AppSettings.version,
        allowControl: allowControl,
        onCall: (name, success) {
          lastCall = name;
          lastCallAt = DateTime.now();
          lastCallSucceeded = success;
          notifyListeners();
        });
    try {
      await server.start(port);
      _server = server;
    } catch (_) {
      await server.close();
      error = '连接服务启动失败，该端口可能已被占用，请更换端口后重试。';
    }
  }

  Future<void> configure(
      {bool? enabled,
      bool? allowControl,
      int? port,
      bool rotateToken = false}) async {
    if (busy) return;
    if (port != null && (port < 1024 || port > 65535))
      throw ArgumentError('Invalid local port');
    busy = true;
    error = null;
    notifyListeners();
    final nextEnabled = enabled ?? this.enabled;
    final nextControl = allowControl ?? this.allowControl;
    final nextPort = port ?? this.port;
    final nextToken = rotateToken || _token.isEmpty ? newMcpToken() : _token;
    try {
      final settings = {
        'version': 1,
        'enabled': nextEnabled,
        'allowControl': nextControl,
        'port': nextPort,
        'token': nextToken,
      };
      final file = '${await _directory()}/agent_access.json';
      await writeJsonSafely(file, settings);
      // A backup must not resurrect a revoked token or previously enabled access.
      await writeJsonSafely(file, settings);
      final previous = _server;
      _server = null;
      await previous?.close();
      this.enabled = nextEnabled;
      this.allowControl = nextControl;
      this.port = nextPort;
      _token = nextToken;
      if (this.enabled) await _start();
    } catch (_) {
      error = 'AI Agent 设置保存失败，请检查磁盘空间和权限。';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  String get httpConfiguration => jsonEncode({
        'mcpServers': {
          'coriander-player': {
            'url': endpoint,
            'headers': {'Authorization': 'Bearer $_token'},
          }
        }
      });
  String get codexConfiguration => '''[mcp_servers.coriander_player]
url = "$endpoint"
bearer_token_env_var = "CORIANDER_MCP_TOKEN"
''';
  String get stdioConfiguration => jsonEncode({
        'mcpServers': {
          'coriander-player': {
            'command': 'node',
            'args': [
              path.join(path.dirname(Platform.resolvedExecutable), 'mcp',
                  'coriander-mcp-stdio.mjs')
            ],
            'env': {
              'CORIANDER_MCP_URL': endpoint,
              'CORIANDER_MCP_TOKEN': _token
            },
          }
        }
      });

  Future<void> close() async {
    final server = _server;
    _server = null;
    await server?.close();
  }
}
