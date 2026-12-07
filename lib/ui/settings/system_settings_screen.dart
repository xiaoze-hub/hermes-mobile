import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/storage.dart';
import '../../core/theme.dart';
import '../../services/hermes_gateway_service.dart';
import '../hermes_sheet.dart';
import 'app_update_screen.dart';
import 'gateway_cluster_dialog.dart';
import 'gateway_management_screen.dart';
import 'gateway_settings_dialog.dart';
import '../../services/webhook_service.dart';

class SystemSettingsScreen extends StatefulWidget {
  final HermesGatewayService gatewayService;
  final VoidCallback? onConfigChanged;

  const SystemSettingsScreen({
    super.key,
    required this.gatewayService,
    this.onConfigChanged,
  });

  @override
  State<SystemSettingsScreen> createState() => _SystemSettingsScreenState();
}

class _SystemSettingsScreenState extends State<SystemSettingsScreen> {
  final HermesStorage _storage = HermesStorage();

  // 状态变量
  GatewayConfig? _config;
  String _activeProfileName = '默认主节点';
  int _clusterNodeCount = 1;

  bool _tabStripEnabled = true;
  bool _hapticEnabled = true;
  bool _notificationsEnabled = true;
  bool _highRiskApprovalEnabled = true;
  bool _hasSecurityPin = false;

  String _currentVersion = '1.4.0+9';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final cfg = await _storage.loadConfig();
    final profiles = await _storage.getGatewayProfiles();
    final tabStrip = await _storage.getTabStripEnabled();
    final haptic = await _storage.getHapticFeedbackEnabled();
    final notifs = await _storage.getNotificationsEnabled();
    final approval = await _storage.getHighRiskApprovalEnabled();
    final pin = await _storage.getSecurityPin();

    String profileName = '主指令网关';
    for (final p in profiles) {
      if (p.serverUrl == cfg.serverUrl) {
        profileName = p.name;
        break;
      }
    }

    try {
      final info = await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<Map>('getAppUpdateInfo');
      if (info != null && mounted) {
        _currentVersion = '${info['version'] ?? '1.4.0'}+${info['buildNumber'] ?? '9'}';
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _config = cfg;
      _activeProfileName = profileName;
      _clusterNodeCount = profiles.isEmpty ? 1 : profiles.length;
      _tabStripEnabled = tabStrip;
      _hapticEnabled = haptic;
      _notificationsEnabled = notifs;
      _highRiskApprovalEnabled = approval;
      _hasSecurityPin = pin != null && pin.isNotEmpty;
      _loading = false;
    });
  }

  Future<void> _toggleTabStrip(bool val) async {
    setState(() => _tabStripEnabled = val);
    await _storage.setTabStripEnabled(val);
    widget.onConfigChanged?.call();
  }

  Future<void> _toggleHaptic(bool val) async {
    setState(() => _hapticEnabled = val);
    await _storage.setHapticFeedbackEnabled(val);
  }

  Future<void> _toggleNotifications(bool val) async {
    setState(() => _notificationsEnabled = val);
    await _storage.setNotificationsEnabled(val);
    if (val) {
      try {
        final granted = await const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<bool>('requestNotificationPermission');
        if (granted == false && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('已开启通知开关，若系统未弹出授权窗口，请在系统设置中允许 Hermes 通知'),
              action: SnackBarAction(
                label: '去设置',
                textColor: context.hermes.accent,
                onPressed: () {
                  const MethodChannel('com.hermes.mobile/files')
                      .invokeMethod('openNotificationSettings');
                },
              ),
            ),
          );
        }
      } catch (_) {}
    }
  }

  Future<void> _showWebhookSettingsDialog() async {
    final config = await _storage.getWebhookConfig();
    bool enabled = config['enabled'] == true;
    final tgToken = TextEditingController(text: config['telegramBotToken']?.toString() ?? '');
    final tgChatId = TextEditingController(text: config['telegramChatId']?.toString() ?? '');
    final discord = TextEditingController(text: config['discordWebhookUrl']?.toString() ?? '');
    final slack = TextEditingController(text: config['slackWebhookUrl']?.toString() ?? '');
    final custom = TextEditingController(text: config['customWebhookUrl']?.toString() ?? '');

    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.hermes.surfaceElevated,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(18, 12, 18, 20 + MediaQuery.of(ctx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(color: context.hermes.borderSubtle, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Routines 跨平台 Webhook', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: context.hermes.textMain)),
                      Switch(
                        value: enabled,
                        activeColor: context.hermes.accent,
                        onChanged: (val) => setModalState(() => enabled = val),
                      ),
                    ],
                  ),
                  Text('定时任务完成时，自动向外部团队协作平台广播执行简报。', style: TextStyle(fontSize: 11.5, color: context.hermes.textDim)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: tgToken,
                    style: TextStyle(fontSize: 12.5, color: context.hermes.textMain),
                    decoration: const InputDecoration(labelText: 'Telegram Bot Token', hintText: 'bot123456:ABC-DEF...'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: tgChatId,
                    style: TextStyle(fontSize: 12.5, color: context.hermes.textMain),
                    decoration: const InputDecoration(labelText: 'Telegram Chat ID', hintText: '-100xxxxxxxxx 或用户 ID'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: discord,
                    style: TextStyle(fontSize: 12.5, color: context.hermes.textMain),
                    decoration: const InputDecoration(labelText: 'Discord Webhook URL', hintText: 'https://discord.com/api/webhooks/...'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: slack,
                    style: TextStyle(fontSize: 12.5, color: context.hermes.textMain),
                    decoration: const InputDecoration(labelText: 'Slack Webhook URL', hintText: 'https://hooks.slack.com/services/...'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: custom,
                    style: TextStyle(fontSize: 12.5, color: context.hermes.textMain),
                    decoration: const InputDecoration(labelText: '通用自定义 Webhook URL', hintText: 'https://your-server.com/api/webhook'),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            await WebhookService().dispatchTaskNotification(
                              title: '测试自动化巡检任务',
                              status: 'success',
                              details: 'CPU: 12% | 内存: 3.2G/16G | 容器全部正常运行',
                            );
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('测试 Webhook 已下发')));
                          },
                          child: const Text('发送测试通知'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () async {
                            await _storage.saveWebhookConfig({
                              'enabled': enabled,
                              'telegramBotToken': tgToken.text.trim(),
                              'telegramChatId': tgChatId.text.trim(),
                              'discordWebhookUrl': discord.text.trim(),
                              'slackWebhookUrl': slack.text.trim(),
                              'customWebhookUrl': custom.text.trim(),
                            });
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Webhook 配置已保存')));
                          },
                          style: FilledButton.styleFrom(backgroundColor: context.hermes.primary),
                          child: const Text('保存配置'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _sendTestNotification() async {
    try {
      await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<void>('requestNotificationPermission');
      await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<void>('vibrate', {'durationMs': 150});
      await const MethodChannel('com.hermes.mobile/files').invokeMethod<void>('showNotification', {
        'title': '✅ Hermes 任务通知通道正常',
        'content': '这是一条测试通知。长耗时脚本、协同特工及命令执行完毕时，将在此处收到即时通知提醒。',
        'id': 9999,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已发送测试通知与触觉震动，请查看手机顶部状态栏与通知中心'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('发送测试通知失败: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _toggleApproval(bool val) async {
    setState(() => _highRiskApprovalEnabled = val);
    await _storage.setHighRiskApprovalEnabled(val);
  }

  Future<void> _manageSecurityPin() async {
    final pinCtrl = TextEditingController();
    final hasPin = _hasSecurityPin;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.hermes.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.security_rounded, color: context.hermes.accent, size: 20),
            const SizedBox(width: 8),
            Text(hasPin ? '管理安全 PIN 锁' : '设置安全 PIN 锁',
                style: TextStyle(fontSize: 16, color: context.hermes.textMain)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hasPin ? '当前已设置启动与凭证保护 PIN 码。您可以修改或清除：' : '设置 4-6 位数字 PIN 码以保护网关令牌与敏感配置：',
              style: TextStyle(fontSize: 12, color: context.hermes.textMuted),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: pinCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              style: TextStyle(
                  letterSpacing: 6, fontSize: 18, color: context.hermes.textMain, fontWeight: FontWeight.bold),
              decoration: InputDecoration(
                hintText: hasPin ? '输入新 PIN 码' : '设置 PIN 码',
                hintStyle: const TextStyle(letterSpacing: 1, fontSize: 13),
                filled: true,
                fillColor: context.hermes.surfaceLight,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: context.hermes.borderSubtle),
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (hasPin)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'clear'),
              child: Text('清除 PIN', style: TextStyle(color: context.hermes.danger)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text('取消', style: TextStyle(color: context.hermes.textDim)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: context.hermes.primary),
            onPressed: () => Navigator.pop(ctx, pinCtrl.text.trim()),
            child: const Text('确定保存'),
          ),
        ],
      ),
    );

    if (action == 'clear') {
      await _storage.setSecurityPin(null);
      setState(() => _hasSecurityPin = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已清除安全 PIN 锁保护')));
      }
    } else if (action != null && action.isNotEmpty) {
      if (action.length < 4) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PIN 码至少需要 4 位数字')));
        }
        return;
      }
      await _storage.setSecurityPin(action);
      setState(() => _hasSecurityPin = true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已成功设置安全 PIN 锁保护')));
      }
    }
  }

  Future<void> _clearCache() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.hermes.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('清理本地缓存', style: TextStyle(fontSize: 16, color: context.hermes.textMain)),
        content: Text(
          '将清理临时下载目录中的 APK 安装包文件、会话草稿与图片预览缓存。不会影响远端特工与聊天记录。',
          style: TextStyle(fontSize: 13, color: context.hermes.textMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: context.hermes.textDim)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: context.hermes.primary),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('立即清理'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    int freedBytes = 0;
    try {
      final info = await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<Map>('getAppUpdateInfo');
      if (info != null && info['updateDirectory'] != null) {
        final dir = Directory(info['updateDirectory'].toString());
        if (await dir.exists()) {
          await for (final file in dir.list(recursive: true)) {
            if (file is File) {
              freedBytes += await file.length();
              await file.delete();
            }
          }
        }
      }
    } catch (_) {}

    final mb = (freedBytes / (1024 * 1024)).toStringAsFixed(1);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('本地清理完成，共释放 $mb MB 存储空间')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final appearance = HermesAppearance.maybeOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                _buildCard([
                  if (appearance != null)
                    _buildNavTile(
                      icon: Icons.palette_outlined,
                      title: '外观',
                      subtitle: _appearanceLabel(appearance.mode),
                      onTap: () => _chooseAppearance(appearance),
                    ),
                  _buildNavTile(
                    icon: Icons.dns_outlined,
                    title: '网关',
                    subtitle: _activeProfileName,
                    onTap: _showGatewayOptions,
                  ),
                  SwitchListTile(
                    secondary: const Icon(Icons.notifications_outlined),
                    title: const Text('通知'),
                    subtitle: const Text('接收审批请求和任务完成通知'),
                    value: _notificationsEnabled,
                    onChanged: _toggleNotifications,
                  ),
                  _buildNavTile(
                    icon: Icons.system_update_outlined,
                    title: '检查更新',
                    subtitle: '当前版本 $_currentVersion',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AppUpdateScreen()),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                _buildCard([
                  ExpansionTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: const Text('交互与安全'),
                    children: [
                      SwitchListTile(
                        secondary: const Icon(Icons.tab_rounded),
                        title: const Text('多会话标签栏'),
                        value: _tabStripEnabled,
                        onChanged: _toggleTabStrip,
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.vibration_rounded),
                        title: const Text('振动反馈'),
                        value: _hapticEnabled,
                        onChanged: _toggleHaptic,
                      ),
                      _buildNavTile(
                        icon: Icons.send_to_mobile_outlined,
                        title: '测试通知与振动',
                        onTap: _sendTestNotification,
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.shield_outlined),
                        title: const Text('高风险操作审批'),
                        subtitle: const Text('执行高风险操作前请求确认'),
                        value: _highRiskApprovalEnabled,
                        onChanged: _toggleApproval,
                      ),
                      _buildNavTile(
                        icon: Icons.lock_outline_rounded,
                        title: '安全 PIN',
                        subtitle: _hasSecurityPin ? '已设置' : '未设置',
                        onTap: _manageSecurityPin,
                      ),
                      _buildNavTile(
                        icon: Icons.webhook_outlined,
                        title: 'Webhook 推送',
                        subtitle: '将定时任务结果发送到外部服务',
                        onTap: _showWebhookSettingsDialog,
                      ),
                      _buildNavTile(
                        icon: Icons.cleaning_services_outlined,
                        title: '清理缓存',
                        onTap: _clearCache,
                      ),
                    ],
                  ),
                  _buildNavTile(
                    icon: Icons.info_outline_rounded,
                    title: '关于',
                    onTap: _showAbout,
                  ),
                ]),
              ],
            ),
    );
  }

  Future<void> _showGatewayOptions() async {
    final action = await showHermesSheet<String>(
      context,
      (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(_activeProfileName),
                subtitle: Text([
                  if (_config?.serverUrl case final String url) url,
                  '$_clusterNodeCount 个节点',
                ].join('\n')),
              ),
              _buildNavTile(
                icon: Icons.hub_outlined,
                title: '切换节点',
                onTap: () => Navigator.pop(sheetContext, 'switch'),
              ),
              _buildNavTile(
                icon: Icons.edit_outlined,
                title: '编辑网关',
                onTap: () => Navigator.pop(sheetContext, 'edit'),
              ),
              _buildNavTile(
                icon: Icons.settings_outlined,
                title: '节点管理',
                onTap: () => Navigator.pop(sheetContext, 'manage'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;

    void refreshGateway() {
      if (!mounted) return;
      _loadSettings();
      widget.onConfigChanged?.call();
    }

    switch (action) {
      case 'switch':
        await showDialog<void>(
          context: context,
          builder: (_) => GatewayClusterDialog(
            gatewayService: widget.gatewayService,
            onSwitched: refreshGateway,
          ),
        );
      case 'edit':
        await showDialog<void>(
          context: context,
          builder: (_) => GatewaySettingsDialog(
            gatewayService: widget.gatewayService,
            onSaved: refreshGateway,
          ),
        );
      case 'manage':
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => GatewayManagementScreen(gateway: widget.gatewayService),
          ),
        );
        if (mounted) _loadSettings();
    }
  }

  void _showAbout() {
    showAboutDialog(
      context: context,
      applicationName: 'Hermes Mobile',
      applicationVersion: _currentVersion,
      applicationLegalese: 'Copyright © 2026 Hermes Team.\nMIT License.',
      children: [
        TextButton(
          onPressed: () {
            Clipboard.setData(const ClipboardData(
              text: 'https://github.com/xiaoze-hub/hermes-mobile',
            ));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已复制 GitHub 仓库地址')),
            );
          },
          child: const Text('复制 GitHub 仓库地址'),
        ),
      ],
    );
  }

  // --- UI 构建组件 ---
  String _appearanceLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.dark => '暖石深色',
        ThemeMode.light => '暖白浅色',
        ThemeMode.system => '跟随系统',
      };

  Future<void> _chooseAppearance(HermesAppearance appearance) async {
    final selected = await showDialog<ThemeMode>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('外观'),
        children: [
          for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system])
            RadioListTile<ThemeMode>(
              title: Text(_appearanceLabel(mode)),
              value: mode,
              groupValue: appearance.mode,
              onChanged: (value) => Navigator.pop(dialogContext, value),
            ),
        ],
      ),
    );
    if (!mounted || selected == null || selected == appearance.mode) return;
    try {
      await appearance.onChanged(selected);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法保存外观设置，请重试')),
        );
      }
    }
  }

  Widget _buildCard(List<Widget> children) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _buildNavTile({
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}
