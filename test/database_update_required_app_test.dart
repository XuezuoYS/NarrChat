import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/db_version_scan.dart';
import 'package:narrchat/screens/database_update_required_app.dart';
import 'package:narrchat/services/update_check_service.dart';

import 'helpers/fakes.dart';
import 'helpers/notice_harness.dart';

/// 数据 major 比程序新时的启动阻断界面。
///
/// 这一屏在开库之前决定，只给「检查更新（含预发布）」和「退出程序」两个出口；
/// 系统返回键退出程序，遮罩点击无效。
void main() {
  const block = DbVersionBlock(
    appVersion: 30005,
    newestDbVersion: 40006,
    labels: ['书籍目录库', '2 本书库'],
  );

  const release = GitHubRelease(
    tagVersion: 'v4.0.0',
    displayName: 'v4.0.0',
    pageUrl: 'https://example.com/releases/v4.0.0',
    notes: '支持新的数据库格式',
  );

  Future<void> pumpGate(
    WidgetTester tester, {
    UpdateCheckService? service,
    VoidCallback? onExit,
    String currentVersion = '3.2.0-beta.1',
  }) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      DatabaseUpdateRequiredApp(
        block: block,
        updateService: service,
        currentVersion: currentVersion,
        exitApp: onExit,
      ),
    );
    await tester.pump();
  }

  testWidgets('阻断卡片：版本 / 涉及数据 / 两个动作，没有关闭入口', (tester) async {
    await pumpGate(tester);

    expect(find.text('需要更新 NarrChat'), findsOneWidget);
    expect(find.text('4.6（40006）'), findsOneWidget, reason: '数据版本');
    expect(find.text('3.5（30005）'), findsOneWidget, reason: '程序支持');
    expect(find.text('书籍目录库、2 本书库'), findsOneWidget);
    expect(find.text('退出程序'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);
    expect(find.text('以后再说'), findsNothing);
    expect(find.text('跳过此版本'), findsNothing);
  });

  testWidgets('点遮罩不关闭；系统返回键退出程序', (tester) async {
    var exits = 0;
    await pumpGate(tester, onExit: () => exits++);

    // 卡片居中，左上角一定落在遮罩上。
    await tester.tapAt(const Offset(6, 6));
    await tester.pump();
    expect(find.text('需要更新 NarrChat'), findsOneWidget);
    expect(exits, 0, reason: '遮罩不可关闭');

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(exits, 1, reason: '系统返回关闭程序，不是关窗口');
  });

  testWidgets('退出程序按钮触发退出', (tester) async {
    var exits = 0;
    await pumpGate(tester, onExit: () => exits++);
    await tester.tap(find.text('退出程序'));
    await tester.pump();
    expect(exits, 1);
  });

  testWidgets('检查更新：强制含预发布；发现更新弹对话框且不给「跳过」', (tester) async {
    final service = FakeUpdateCheckService([const UpdateAvailable(release)]);
    await pumpGate(tester, service: service, currentVersion: '3.2.0-beta.1');

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(service.calls, 1);
    expect(service.checkedVersions.single, '3.2.0-beta.1');
    expect(service.includePrereleaseValues.single, isTrue, reason: '要连实验性更新一起查');
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.textContaining('v4.0.0'), findsWidgets);
    expect(find.text('跳过此版本'), findsNothing, reason: '唯一能救数据的版本不许跳过');
    await flushNotices(tester);
  });

  testWidgets('检查更新：没有新版本时提示去发布页手动下载', (tester) async {
    final service = FakeUpdateCheckService([const UpToDate()]);
    await pumpGate(tester, service: service);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(find.textContaining('没有找到可用的新版本'), findsOneWidget);
    await flushNotices(tester);
  });

  testWidgets('检查更新失败：提示原因', (tester) async {
    final service = FakeUpdateCheckService([const CheckFailed('网络请求超时')]);
    await pumpGate(tester, service: service);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(find.text('检查更新失败：网络请求超时'), findsOneWidget);
    await flushNotices(tester);
  });
}
