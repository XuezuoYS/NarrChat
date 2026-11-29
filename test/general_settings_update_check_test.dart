import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/providers/ai_settings_provider.dart';
import 'package:narrchat/providers/cloud_sync_provider.dart';
import 'package:narrchat/providers/experimental_settings_provider.dart';
import 'package:narrchat/providers/prompt_settings_provider.dart';
import 'package:narrchat/providers/ui_settings_provider.dart';
import 'package:narrchat/screens/settings_screen.dart';
import 'package:narrchat/services/local_config_service.dart';
import 'package:narrchat/services/system_fonts_service.dart';
import 'package:narrchat/services/update_check_flow.dart';
import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/settings/settings_kit.dart';
import 'package:provider/provider.dart';

/// 真实 LocalConfigService 的文件 IO 在 testWidgets 的 fake zone 中不会自行
/// 完成：每次 IO 步骤的完成回调会排入 fake 微任务队列，需「真实事件循环让步
/// （runAsync）+ 假时钟泵微任务（pump）」交替推进才可落定。循环多轮直至配置
/// 读写全部完成（读失败也会落定为默认值，不会死循环）。
Future<void> flushConfig(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'narrchat_general_update_',
    );
    LocalConfigService.testRootOverride = tempRoot.path;
    // 上个 testWidgets 的 fake zone 拆解后，静态互斥队列可能残留死链，
    // 重置以隔离用例间状态。
    LocalConfigService.resetForTest();
  });

  tearDown(() async {
    LocalConfigService.testRootOverride = null;
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Widget buildSettings() {
    return ChangeNotifierProvider(
      create: (_) => AiSettingsProvider(),
      child: ChangeNotifierProvider(
        create: (_) => ExperimentalSettingsProvider(),
        child: ChangeNotifierProvider(
          // 通用设置页「会话工作模式」末尾的角色状态栏开关。
          create: (_) => PromptSettingsProvider(),
          child: ChangeNotifierProvider(
            create: (_) => CloudSyncProvider(),
            child: ChangeNotifierProvider(
              create: (_) => UiSettingsProvider(),
              child: MaterialApp(
                theme: NarrChatTheme.light,
                home: const SettingsScreen(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// pump 设置页并落定（预扫描系统字体，避免字体扫描真实 IO 挂起）。
  Future<void> pumpSettings(WidgetTester tester) async {
    // 预扫描系统字体：字体扫描是真实 IO，在 fake zone 中永不完成，
    // 会让 UiSettingsForm 一直显示转圈动画，导致 pumpAndSettle 超时。
    await tester.runAsync(() => SystemFontsService.instance.scan());
    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
  }

  /// 打开「通用设置」面板（设置页首页即是；检查更新开关位于其
  /// 「其它设置」子分区），并让 initState 中的真实配置读取完成。
  Future<void> openGeneralSettings(WidgetTester tester) async {
    await pumpSettings(tester);
    await flushConfig(tester);
  }

  Switch switchWidget(WidgetTester tester) => tester.widget<Switch>(
        find.byKey(const ValueKey('other_update_check_switch')),
      );

  Switch prereleaseSwitchWidget(WidgetTester tester) => tester.widget<Switch>(
        find.byKey(const ValueKey('other_update_check_prerelease_switch')),
      );

  testWidgets('无配置时开关默认开启', (tester) async {
    await openGeneralSettings(tester);

    expect(switchWidget(tester).value, isTrue);
  });

  testWidgets('预置 updateCheckEnabled:false 时开关为关', (tester) async {
    await tester.runAsync(
      () => LocalConfigService.update(
        {UpdateCheckFlow.keyUpdateCheckEnabled: false},
      ),
    );

    await openGeneralSettings(tester);

    expect(switchWidget(tester).value, isFalse);
  });

  testWidgets('点击开关生效并落盘（可再次切回）', (tester) async {
    await openGeneralSettings(tester);
    expect(switchWidget(tester).value, isTrue);

    await tester.tap(find.byKey(const ValueKey('other_update_check_switch')));
    await tester.pump();
    expect(switchWidget(tester).value, isFalse);
    await flushConfig(tester);
    var config = await tester.runAsync(LocalConfigService.read);
    expect(config![UpdateCheckFlow.keyUpdateCheckEnabled], isFalse);

    await tester.tap(find.byKey(const ValueKey('other_update_check_switch')));
    await tester.pump();
    expect(switchWidget(tester).value, isTrue);
    await flushConfig(tester);
    config = await tester.runAsync(LocalConfigService.read);
    expect(config![UpdateCheckFlow.keyUpdateCheckEnabled], isTrue);
  });

  testWidgets('点副标题整行切换并落盘', (tester) async {
    await openGeneralSettings(tester);
    expect(switchWidget(tester).value, isTrue);

    // 点击副标题（远离右侧开关）也能切换整行，并同步持久化。
    await tester.tap(find.text('启动时检查新版本（每天最多一次）'));
    await tester.pump();
    expect(switchWidget(tester).value, isFalse);

    await flushConfig(tester);
    final config = await tester.runAsync(LocalConfigService.read);
    expect(config![UpdateCheckFlow.keyUpdateCheckEnabled], isFalse);
  });

  testWidgets('设置页首页即「通用设置」（无需切换面板）', (tester) async {
    await openGeneralSettings(tester);

    // 默认落在通用面板：其「其它设置」子分区的开关直接可见，无需任何点按。
    expect(find.byKey(const ValueKey('other_update_check_switch')), findsOneWidget);
    // 左侧导航第一项也是「通用设置」（导航项 + 面板标题共两处同名文本）。
    expect(find.text('通用设置'), findsNWidgets(2));
  });

  testWidgets('「其它设置」在检查更新开关下方提供「立即检查更新」入口', (tester) async {
    await openGeneralSettings(tester);

    final switchRow = find.byKey(const ValueKey('other_update_check_switch'));
    final checkNow = find.byKey(const ValueKey('other_update_check_now'));
    expect(checkNow, findsOneWidget);
    expect(find.text('立即检查更新'), findsOneWidget);

    // 与开关同一张卡片，且在开关下方。
    final card = find.ancestor(
      of: checkNow,
      matching: find.byType(SettingsCard),
    );
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: switchRow), findsOneWidget);
    expect(
      tester.getRect(checkNow).top,
      greaterThan(tester.getRect(switchRow).bottom),
    );
  });

  testWidgets('「关于」面板不再显示检查更新开关（已迁移）', (tester) async {
    await pumpSettings(tester);
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('other_update_check_switch')),
      findsNothing,
    );
    expect(find.text('检查更新'), findsNothing);
  });

  testWidgets('无配置时「包含预发布版本」默认关闭', (tester) async {
    await openGeneralSettings(tester);

    expect(prereleaseSwitchWidget(tester).value, isFalse);
  });

  testWidgets('预置 updateCheckIncludePrerelease:true 时预发布开关为开', (tester) async {
    await tester.runAsync(
      () => LocalConfigService.update({
        UpdateCheckFlow.keyUpdateCheckIncludePrerelease: true,
      }),
    );

    await openGeneralSettings(tester);

    expect(prereleaseSwitchWidget(tester).value, isTrue);
  });

  testWidgets('切换「包含预发布版本」生效并落盘', (tester) async {
    await openGeneralSettings(tester);
    final betaSwitch = find.byKey(
      const ValueKey('other_update_check_prerelease_switch'),
    );
    expect(prereleaseSwitchWidget(tester).value, isFalse);

    await tester.ensureVisible(betaSwitch);
    await tester.pumpAndSettle();
    await tester.tap(betaSwitch);
    await tester.pump();
    expect(prereleaseSwitchWidget(tester).value, isTrue);

    await flushConfig(tester);
    final config = await tester.runAsync(LocalConfigService.read);
    expect(config![UpdateCheckFlow.keyUpdateCheckIncludePrerelease], isTrue);
  });

  testWidgets('「包含预发布版本」位于检查更新与立即检查更新之间', (tester) async {
    await openGeneralSettings(tester);

    final updateCheck = find.byKey(const ValueKey('other_update_check_switch'));
    final prerelease = find.byKey(
      const ValueKey('other_update_check_prerelease_switch'),
    );
    final checkNow = find.byKey(const ValueKey('other_update_check_now'));

    expect(prerelease, findsOneWidget);
    expect(find.text('包含预发布版本'), findsOneWidget);
    expect(
      tester.getRect(prerelease).top,
      greaterThan(tester.getRect(updateCheck).bottom),
    );
    expect(
      tester.getRect(checkNow).top,
      greaterThan(tester.getRect(prerelease).bottom),
    );
  });
}
