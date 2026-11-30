import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../config/app_config.dart';
import '../database/db_version.dart';
import '../database/db_version_scan.dart';
import '../services/update_check_service.dart';
import '../theme/app_theme.dart';
import '../utils/external_link.dart';
import '../utils/release_info.dart';
import '../widgets/app_notice_overlay.dart';
import '../widgets/update_available_dialog.dart';

/// 数据版本过新（major 比程序高）时的启动界面，**取代**正常首页。
///
/// 这一屏在 `AppRepositories.initialize()` 之前决定：此时一个库都还没打开，
/// 也只允许做「检查更新」和「退出程序」两件事，避免旧程序碰坏新数据。
///
/// 不复用 [NarrChatApp]：那套 Provider 依赖已初始化的仓储，而这里恰恰不能初始化。
class DatabaseUpdateRequiredApp extends StatelessWidget {
  const DatabaseUpdateRequiredApp({
    super.key,
    required this.block,
    this.updateService,
    this.currentVersion,
    this.exitApp,
    this.openLink,
  });

  /// 启动闸门给出的结论（版本、涉及的库）。
  final DbVersionBlock block;

  /// 检查更新服务（测试注入替身）。
  final UpdateCheckService? updateService;

  /// 当前应用版本（测试注入；null 时读 `release.yaml`）。
  final String? currentVersion;

  /// 退出程序的实现（测试注入替身）；null 时按平台真退出。
  final VoidCallback? exitApp;

  /// 打开下载页的实现（测试注入替身）。
  final ExternalLinkOpener? openLink;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'NarrChat',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: NarrChatTheme.lightWithFont(null),
      darkTheme: NarrChatTheme.darkWithFont(null),
      themeMode: ThemeMode.system,
      // 通知宿主：版本检查失败 / 找不到新版本时用悬浮通知说明。
      builder: (context, child) =>
          AppNoticeOverlay(pinnedIsland: false, child: child ?? const SizedBox.shrink()),
      home: DatabaseUpdateRequiredPage(
        block: block,
        updateService: updateService,
        currentVersion: currentVersion,
        exitApp: exitApp,
        openLink: openLink,
      ),
    );
  }
}

/// 不可关闭的「需要更新」弹窗页。
///
/// 页面本身铺满、背景变暗，卡片是纯展示 + 两个动作；遮罩 `dismissible: false`，
/// 系统返回键直接退出程序（[PopScope]），不提供任何「稍后再说」的关闭入口。
class DatabaseUpdateRequiredPage extends StatefulWidget {
  const DatabaseUpdateRequiredPage({
    super.key,
    required this.block,
    this.updateService,
    this.currentVersion,
    this.exitApp,
    this.openLink,
  });

  final DbVersionBlock block;
  final UpdateCheckService? updateService;
  final String? currentVersion;
  final VoidCallback? exitApp;
  final ExternalLinkOpener? openLink;

  @override
  State<DatabaseUpdateRequiredPage> createState() =>
      _DatabaseUpdateRequiredPageState();
}

class _DatabaseUpdateRequiredPageState extends State<DatabaseUpdateRequiredPage> {
  bool _checking = false;

  /// 退出程序：移动端走系统返回，桌面直接结束进程。
  ///
  /// 这里没有可保存的状态（一个库都没打开），直接退不会丢东西。
  void _exitApp() {
    final custom = widget.exitApp;
    if (custom != null) {
      custom();
      return;
    }
    if (Platform.isAndroid || Platform.isIOS) {
      SystemNavigator.pop();
    } else {
      exit(0);
    }
  }

  /// 检查更新：**强制包含预发布**（数据可能来自 beta / rc），并绕过每日节流。
  Future<void> _checkForUpdate() async {
    if (_checking) return;
    final notices = context.notices;
    setState(() => _checking = true);
    final currentVersion = widget.currentVersion ?? await ReleaseInfo.version();
    final service = widget.updateService ?? UpdateCheckService();
    UpdateCheckResult result;
    try {
      result = await service.check(
        currentVersion: currentVersion,
        includePrerelease: true,
      );
    } catch (error) {
      result = CheckFailed('$error');
    }
    // 先落「不在检查中」再弹窗：转圈动画不能和对话框一起挂着。
    if (!mounted) return;
    setState(() => _checking = false);
    switch (result) {
      case UpdateAvailable(:final release):
        await showUpdateAvailableDialog(
          context,
          release: release,
          currentVersion: currentVersion,
          allowSkip: false,
          openLink: widget.openLink ?? openExternalLink,
        );
      case UpToDate() || NoRelease():
        notices.warning(
          '没有找到可用的新版本。若数据来自预发布版本，请到发布页手动下载：'
          '${AppConfig.githubReleasesUrl}',
        );
      case CheckFailed(:final reason):
        notices.error('检查更新失败：$reason');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.narrColors;
    return PopScope(
      // 系统返回指令关闭**程序**，而不是关这个窗口。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _exitApp();
      },
      child: Scaffold(
        backgroundColor: colors.background,
        body: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: colors.background)),
            // 遮罩不可点穿、不可关闭：其余部分只负责变暗。
            Positioned.fill(
              child: ModalBarrier(
                dismissible: false,
                color: Colors.black.withValues(alpha: 0.45),
              ),
            ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: _buildCard(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(BuildContext context) {
    final colors = context.narrColors;
    final block = widget.block;
    return Material(
      key: const ValueKey('database_update_required_card'),
      color: colors.surface,
      elevation: 18,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: NarrChatTheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.system_update_alt,
                      size: 20,
                      color: NarrChatTheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '需要更新 NarrChat',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '这份数据是由更新版本的 NarrChat 保存的，当前程序读不懂它。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 14),
              _VersionRow(
                label: '数据版本',
                value: dbVersionLabel(block.newestDbVersion),
              ),
              _VersionRow(
                label: '程序支持',
                value: dbVersionLabel(block.appVersion),
              ),
              _VersionRow(label: '涉及数据', value: block.summary),
              const SizedBox(height: 14),
              Text(
                '为避免数据被旧版本写坏，程序本次没有打开任何数据库。'
                '请更新到最新版本后重新打开；如果检查不到新版本，'
                '数据可能来自预发布版本，可以到 GitHub 发布页手动下载：',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              SelectableText(
                AppConfig.githubReleasesUrl,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: NarrChatTheme.primary,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('database_update_required_exit'),
                    onPressed: _checking ? null : _exitApp,
                    child: const Text('退出程序'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('database_update_required_check'),
                    onPressed: _checking ? null : _checkForUpdate,
                    child: _checking
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text('正在检查…'),
                            ],
                          )
                        : const Text('检查更新'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 卡片里的一行「标签：值」。
class _VersionRow extends StatelessWidget {
  const _VersionRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.narrColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: colors.textSecondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
