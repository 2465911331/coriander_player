import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../mcp/agent_access.dart';

class AgentSettings extends StatelessWidget {
  const AgentSettings({super.key, this.access});
  final AgentAccess? access;
  @override
  Widget build(BuildContext context) {
    final service = access ?? AgentAccess.instance;
    return ListenableBuilder(
        listenable: service,
        builder: (context, _) =>
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许 AI Agent 连接（MCP）'),
                  subtitle: const Text('连接本机 Agent，查询音乐库、歌单、队列和听歌记录。播放器需保持运行。'),
                  value: service.enabled,
                  onChanged: service.busy
                      ? null
                      : (value) => service.configure(enabled: value)),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许播放控制与创建歌单'),
                  subtitle: const Text(
                      '授权后 Agent 可播放、暂停、切歌、调整音量和队列，以及新建或添加歌单歌曲。不会删除音乐文件或歌单。'),
                  value: service.allowControl,
                  onChanged: service.busy || !service.enabled
                      ? null
                      : (value) => service.configure(allowControl: value)),
              const SizedBox(height: 12),
              Text(
                  service.busy
                      ? '正在更新连接…'
                      : service.running
                          ? '服务已启动 · ${service.allowControl ? '可控制播放' : '仅查询'}'
                          : '服务未启动',
                  style: Theme.of(context).textTheme.titleMedium),
              if (service.error != null)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(service.error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error))),
              const SizedBox(height: 12),
              SelectableText(service.endpoint),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                    icon: const Icon(Icons.copy),
                    label: const Text('复制连接地址'),
                    onPressed: () => Clipboard.setData(
                        ClipboardData(text: service.endpoint))),
                OutlinedButton.icon(
                    icon: const Icon(Icons.key),
                    label: const Text('复制连接密钥'),
                    onPressed: service.token.isEmpty || service.busy
                        ? null
                        : () => Clipboard.setData(
                            ClipboardData(text: service.token))),
                OutlinedButton.icon(
                    icon: const Icon(Icons.data_object),
                    label: const Text('复制 HTTP 配置'),
                    onPressed: service.token.isEmpty || service.busy
                        ? null
                        : () => Clipboard.setData(
                            ClipboardData(text: service.httpConfiguration))),
                OutlinedButton.icon(
                    icon: const Icon(Icons.code),
                    label: const Text('复制 Codex 配置'),
                    onPressed: () => Clipboard.setData(
                        ClipboardData(text: service.codexConfiguration))),
                OutlinedButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: const Text('复制 stdio 配置'),
                    onPressed: service.token.isEmpty || service.busy
                        ? null
                        : () => Clipboard.setData(
                            ClipboardData(text: service.stdioConfiguration))),
                OutlinedButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: const Text('更换连接密钥'),
                    onPressed: service.busy || service.token.isEmpty
                        ? null
                        : () async {
                            final replace = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                        title: const Text('更换连接密钥？'),
                                        content: const Text(
                                            '现有连接会立即失效，之后需要更新 Agent 中保存的密钥。'),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, false),
                                              child: const Text('取消')),
                                          FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, true),
                                              child: const Text('更换'))
                                        ]));
                            if (replace == true)
                              await service.configure(rotateToken: true);
                          }),
                OutlinedButton.icon(
                    icon: const Icon(Icons.settings_ethernet),
                    label: const Text('修改端口'),
                    onPressed: service.busy
                        ? null
                        : () async {
                            var input = '${service.port}';
                            final form = GlobalKey<FormState>();
                            final value = await showDialog<int>(
                                context: context,
                                builder: (context) => AlertDialog(
                                        title: const Text('本机连接端口'),
                                        content: Form(
                                            key: form,
                                            child: TextFormField(
                                                initialValue: input,
                                                onChanged: (value) =>
                                                    input = value,
                                                validator: (value) {
                                                  final number =
                                                      int.tryParse(value ?? '');
                                                  return number != null &&
                                                          number >= 1024 &&
                                                          number <= 65535
                                                      ? null
                                                      : '请输入1024至65535之间的整数';
                                                },
                                                keyboardType:
                                                    TextInputType.number,
                                                decoration:
                                                    const InputDecoration(
                                                        labelText:
                                                            '端口（1024—65535）'))),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context),
                                              child: const Text('取消')),
                                          FilledButton(
                                              onPressed: () {
                                                if (form.currentState!
                                                    .validate()) {
                                                  Navigator.pop(context,
                                                      int.parse(input));
                                                }
                                              },
                                              child: const Text('保存'))
                                        ]));
                            if (value != null)
                              await service.configure(port: value);
                          }),
              ]),
              const SizedBox(height: 16),
              const Text(
                  '连接密钥仅保存在本机，复制的 HTTP 配置包含密钥，请勿公开。Codex 使用 CORIANDER_MCP_TOKEN 环境变量保存密钥。修改权限后，请让 Agent 重新连接。'),
              const SizedBox(height: 8),
              const Text(
                  'stdio 接入需要 Node.js 20 或更新版本；配置中的桥接脚本随安装包提供。仅支持本机连接，未发布到 ChatGPT 插件商店。'),
              const SizedBox(height: 12),
              const Text(
                  '支持：音乐搜索、当前播放、队列、歌单、听歌记录；授权控制后可播放/暂停/切歌/跳转、调整音量、插队、排序和创建歌单。'),
              if (service.lastCall != null)
                Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                        '最近调用：${service.lastCall} · ${service.lastCallSucceeded == true ? '成功' : '失败'} · ${service.lastCallAt?.toLocal().toString().split('.').first}')),
            ]));
  }
}
