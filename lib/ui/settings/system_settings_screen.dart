import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/storage.dart';
import '../../core/theme.dart';
import '../../services/hermes_gateway_service.dart';
import 'agent_workspace_screen.dart';
import 'app_update_screen.dart';
import 'gateway_cluster_dialog.dart';
import 'gateway_management_screen.dart';
import 'gateway_settings_dialog.dart';
import '../projects/projects_kanban_screen.dart';
import 'usage_spend_screen.dart';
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
                            Navigator.pop(ctx);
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
    return Scaffold(
      backgroundColor: context.hermes.background,
      appBar: AppBar(
        title: const Text('系统设置与控制中枢', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        backgroundColor: context.hermes.surfaceGlass,
        elevation: 0,
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 14, top: 12, bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: context.hermes.accent.withOpacity(0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.hermes.accent.withOpacity(0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bolt_rounded, size: 14, color: context.hermes.accent),
                const SizedBox(width: 4),
                Text('系统就绪', style: TextStyle(fontSize: 11, color: context.hermes.accent, fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: context.hermes.primary))
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
              children: [
                if (HermesAppearance.maybeOf(context) case final HermesAppearance appearance) ...[
                  _buildCard([
                    ListTile(
                      leading: const Icon(Icons.palette_outlined),
                      title: const Text('外观'),
                      subtitle: Text(_appearanceLabel(appearance.mode)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _chooseAppearance(appearance),
                    ),
                  ]),
                  const SizedBox(height: 16),
                ],
                // 1. 网络与网关集群中枢
                _buildSectionHeader(Icons.hub_rounded, '网络与网关中枢', '管理远程 Linux 特工网关与多节点集群'),
                _buildActiveGatewayCard(),
                const SizedBox(height: 16),

                // 2. 特工与工作区管控
                _buildSectionHeader(Icons.smart_toy_rounded, '特工与工作区管控', '项目看板、定时计划任务、外部推送与安全审批'),
                _buildCard([
                  _buildNavTile(
                    icon: Icons.dashboard_customize_outlined,
                    title: '项目与特工任务看板',
                    subtitle: '多特工流水线任务进度、待办排期与已完成归档',
                    badge: '企业看板',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ProjectsKanbanScreen(
                            gateway: widget.gatewayService,
                          ),
                        ),
                      );
                    },
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.query_stats_rounded,
                    title: 'Token 用量与开销大盘',
                    subtitle: '累计 Token 消耗分布、各模型占比与预估费用',
                    badge: '算力分析',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const UsageSpendScreen(),
                        ),
                      );
                    },
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.terminal_rounded,
                    title: 'Agent 特工工作台',
                    subtitle: '查看 Linux 系统常驻任务、Cron 定时脚本与技能',
                    badge: '调度中枢',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => AgentWorkspaceScreen(
                            gateway: widget.gatewayService,
                            sessionId: 'workspace-main',
                          ),
                        ),
                      );
                    },
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.webhook_rounded,
                    title: 'Routines 跨平台 Webhook 推送',
                    subtitle: '定时自动化任务结果直推 Telegram / Discord / Slack',
                    badge: '外部协同',
                    onTap: _showWebhookSettingsDialog,
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildSwitchTile(
                    icon: Icons.shield_rounded,
                    title: '高危命令安全审批',
                    subtitle: '特工执行 rm -rf / 重启 / 端口变更等操作时弹出审批卡片',
                    value: _highRiskApprovalEnabled,
                    onChanged: _toggleApproval,
                  ),
                ]),
                const SizedBox(height: 16),

                // 3. 桌面级交互与偏好设置
                _buildSectionHeader(Icons.desktop_windows_rounded, '桌面级交互偏好', '横向多会话标签栏、触觉震动与通知感知'),
                _buildCard([
                  _buildSwitchTile(
                    icon: Icons.tab_rounded,
                    title: '桌面级横向标签栏',
                    subtitle: '在聊天顶栏显示多会话横向标签栏，支持多任务秒级切换',
                    value: _tabStripEnabled,
                    onChanged: _toggleTabStrip,
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildSwitchTile(
                    icon: Icons.vibration_rounded,
                    title: '触觉震动反馈',
                    subtitle: '长耗时任务执行完成、收到审批卡片时触发轻量触觉感知',
                    value: _hapticEnabled,
                    onChanged: _toggleHaptic,
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildSwitchTile(
                    icon: Icons.notifications_active_rounded,
                    title: '系统级审批与完成通知',
                    subtitle: '后台长耗时脚本与命令审批即时拉起 Android 原生状态栏通知',
                    value: _notificationsEnabled,
                    onChanged: _toggleNotifications,
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.send_to_mobile_rounded,
                    title: '测试系统通知与触觉震动',
                    subtitle: '即时下发一条测试通知，验证状态栏横幅与振动通道是否畅通',
                    onTap: _sendTestNotification,
                  ),
                ]),
                const SizedBox(height: 16),

                // 4. 存储、安全与运维清理
                _buildSectionHeader(Icons.storage_rounded, '存储、安全与运维', '安全 PIN 码锁、凭证隔离与本地缓存释放'),
                _buildCard([
                  _buildNavTile(
                    icon: Icons.lock_outline_rounded,
                    title: '安全 PIN 码凭证防护',
                    subtitle: _hasSecurityPin ? '已开启 PIN 码防护（点击可修改或关闭）' : '未开启，建议为网关敏感令牌配置 PIN 保护',
                    badge: _hasSecurityPin ? '已保护' : '未设置',
                    badgeColor: _hasSecurityPin ? context.hermes.accent : context.hermes.warning,
                    onTap: _manageSecurityPin,
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.cleaning_services_rounded,
                    title: '清理本地临时缓存与安装包',
                    subtitle: '安全释放下载的 APK 固件包与图片预览缓存',
                    onTap: _clearCache,
                  ),
                ]),
                const SizedBox(height: 16),

                // 5. 固件在线更新与关于
                _buildSectionHeader(Icons.info_outline_rounded, '系统固件与关于', '在线 OTA 平滑更新与开源工程信息'),
                _buildCard([
                  _buildNavTile(
                    icon: Icons.system_update_alt_rounded,
                    title: 'App 固件与在线更新',
                    subtitle: '当前已就绪版本: $_currentVersion',
                    badge: '检查新版',
                    badgeColor: context.hermes.primaryLight,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const AppUpdateScreen()),
                      );
                    },
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.code_rounded,
                    title: 'GitHub 开源工程仓库',
                    subtitle: 'github.com/xiaoze-hub/hermes-mobile',
                    onTap: () {
                      Clipboard.setData(
                        const ClipboardData(text: 'https://github.com/xiaoze-hub/hermes-mobile'),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制 GitHub 仓库地址至剪贴板')),
                      );
                    },
                  ),
                  Divider(color: context.hermes.borderSubtle, height: 1),
                  _buildNavTile(
                    icon: Icons.terminal_outlined,
                    title: '关于 Hermes Mobile 桌面特工',
                    subtitle: '面向 Linux Hermes Agent 的移动端全功能桌面级客户端',
                    onTap: () {
                      showAboutDialog(
                        context: context,
                        applicationName: 'Hermes Mobile',
                        applicationVersion: _currentVersion,
                        applicationLegalese: 'Copyright © 2026 Hermes Team.\nOpen source under MIT License.',
                        children: const [
                          SizedBox(height: 10),
                          Text('全功能对齐桌面端 Agent 特工控制台，支持横向多任务标签、终端直连控制、工作区文件树与会话工件归纳。'),
                        ],
                      );
                    },
                  ),
                ]),
              ],
            ),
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

  Widget _buildSectionHeader(IconData icon, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: context.hermes.primaryLight),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: context.hermes.textMain,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(subtitle, style: TextStyle(fontSize: 10.5, color: context.hermes.textDim)),
        ],
      ),
    );
  }

  Widget _buildCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: context.hermes.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.hermes.border),
      ),
      child: Column(children: children),
    );
  }

  Widget _buildActiveGatewayCard() {
    final url = _config?.serverUrl ?? '未配置';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            context.hermes.surfaceLight,
            context.hermes.surface,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.hermes.primary.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  gradient: context.hermes.userBubbleGradient,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.dns_rounded, color: context.hermes.textMain, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _activeProfileName,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: context.hermes.textMain),
                    ),
                    Text(
                      url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: context.hermes.textMuted),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: context.hermes.accent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: context.hermes.accent.withOpacity(0.3)),
                ),
                child: Text('集群: $_clusterNodeCount 个节点',
                    style: TextStyle(fontSize: 10, color: context.hermes.accent)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: context.hermes.borderSubtle, height: 1),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              TextButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => GatewayClusterDialog(
                      gatewayService: widget.gatewayService,
                      onSwitched: () {
                        _loadSettings();
                        widget.onConfigChanged?.call();
                      },
                    ),
                  );
                },
                icon: Icon(Icons.hub_rounded, size: 15, color: context.hermes.accent),
                label: Text('秒级切换节点', style: TextStyle(fontSize: 12, color: context.hermes.accent)),
              ),
              Container(width: 1, height: 16, color: context.hermes.borderSubtle),
              TextButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => GatewaySettingsDialog(
                      gatewayService: widget.gatewayService,
                      onSaved: () {
                        _loadSettings();
                        widget.onConfigChanged?.call();
                      },
                    ),
                  );
                },
                icon: Icon(Icons.edit_note_rounded, size: 16, color: context.hermes.primaryLight),
                label: Text('参数配置', style: TextStyle(fontSize: 12, color: context.hermes.primaryLight)),
              ),
              Container(width: 1, height: 16, color: context.hermes.borderSubtle),
              TextButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GatewayManagementScreen(gateway: widget.gatewayService),
                    ),
                  ).then((_) => _loadSettings());
                },
                icon: Icon(Icons.manage_accounts_rounded, size: 16, color: context.hermes.textMuted),
                label: Text('节点管理', style: TextStyle(fontSize: 12, color: context.hermes.textMuted)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNavTile({
    required IconData icon,
    required String title,
    required String subtitle,
    String? badge,
    Color? badgeColor,
    required VoidCallback onTap,
  }) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: Icon(icon, size: 20, color: context.hermes.primaryLight),
      title: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.hermes.textMain)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 11, color: context.hermes.textDim)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (badge != null)
            Container(
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: (badgeColor ?? context.hermes.primary).withOpacity(0.15),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: (badgeColor ?? context.hermes.primary).withOpacity(0.4)),
              ),
              child: Text(badge, style: TextStyle(fontSize: 10, color: badgeColor ?? context.hermes.primaryLight)),
            ),
          Icon(Icons.chevron_right_rounded, size: 18, color: context.hermes.textDim),
        ],
      ),
      onTap: onTap,
    );
  }

  Widget _buildSwitchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      secondary: Icon(icon, size: 20, color: context.hermes.primaryLight),
      title: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.hermes.textMain)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 11, color: context.hermes.textDim)),
      value: value,
      activeColor: context.hermes.accent,
      onChanged: onChanged,
    );
  }
}
