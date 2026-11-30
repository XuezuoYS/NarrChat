import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/screens/debug_files_screen.dart';
import 'package:narrchat/screens/debug_screen.dart';
import 'package:narrchat/services/debug_database_service.dart';
import 'package:narrchat/services/debug_file_service.dart';
import 'package:narrchat/services/update_check_service.dart';
import 'package:narrchat/theme/app_theme.dart';

import 'helpers/fakes.dart';
import 'helpers/notice_harness.dart';

const GitHubRelease _release = GitHubRelease(
  tagVersion: 'v1.4.0',
  displayName: 'NarrChat 1.4.0',
  pageUrl: 'https://github.com/XuezuoYS/NarrChat/releases/tag/v1.4.0',
  notes: '## 更新内容\n- 新功能',
  publishedAt: '2026-01-01T00:00:00Z',
);

const String _probeItemLabel = '触发检查到更新的提示框（即使版本相同或更旧也触发）';

/// R3 起版本是"按库逐个看"，不再有单一数据库版本入口。
const String _versionItemLabel = '查看各数据库版本';

/// 模拟真实启动拦截的调试入口（进入后无法返回）。
const String _blockItemLabel =
    '模拟数据库 major 版本过新拦截（无法返回，只能退出程序 / 手动重启）';

/// 读版本就抛错的服务替身（模拟库被占用 / 损坏）。
class _ThrowingDebugDatabaseService extends FakeDebugDatabaseService {
  @override
  Future<List<DebugDbInfo>> listDatabases() async {
    throw StateError('数据库已被占用');
  }
}

Future<void> _pumpDebugScreen(
  WidgetTester tester,
  FakeUpdateCheckService service, {
  DebugDatabaseService? dbService,
  DebugFileService? fileService,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: NarrChatTheme.light,
      builder: floatingNoticeBuilder(),
      home: DebugScreen(
        updateService: service,
        databaseService: dbService ?? FakeDebugDatabaseService(),
        fileService: fileService ?? FakeDebugFileService(),
      ),
    ),
  );
}

/// 点击「触发检查到更新的提示框」入口。
Future<void> _tapProbeItem(WidgetTester tester) async {
  final target = find.text(_probeItemLabel);
  expect(target, findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// 点击「查看各数据库版本」入口。
Future<void> _tapVersionItem(WidgetTester tester) async {
  final target = find.text(_versionItemLabel);
  expect(target, findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// 点击「模拟数据库 major 版本过新拦截」入口。
Future<void> _tapBlockItem(WidgetTester tester) async {
  final target = find.text(_blockItemLabel);
  expect(target, findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('强制触发：以 forceShow 发起检查并弹出「发现新版本」对话框', (tester) async {
    final service = FakeUpdateCheckService([UpdateAvailable(_release)]);
    await _pumpDebugScreen(tester, service);

    await _tapProbeItem(tester);

    // 调试入口必须绕过版本比较：无论本地版本比远端新/旧都强制展示。
    expect(service.calls, 1);
    expect(service.forceShowValues, [true]);
    expect(service.checkedVersions, hasLength(1));
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.textContaining('v1.4.0 已发布'), findsOneWidget);
    expect(find.textContaining('当前版本'), findsOneWidget);
  });

  testWidgets('检查失败：悬浮通知提示原因，不弹对话框', (tester) async {
    final service = FakeUpdateCheckService([const CheckFailed('网络请求失败：boom')]);
    await _pumpDebugScreen(tester, service);

    await _tapProbeItem(tester);

    expect(service.forceShowValues, [true]);
    expect(find.text('发现新版本'), findsNothing);
    expect(find.text('检查更新失败：网络请求失败：boom'), findsOneWidget);
    await flushNotices(tester);
  });

  testWidgets('仓库无发布：悬浮通知提示未获取到发布信息', (tester) async {
    final service = FakeUpdateCheckService([const NoRelease()]);
    await _pumpDebugScreen(tester, service);

    await _tapProbeItem(tester);

    expect(service.forceShowValues, [true]);
    expect(find.text('发现新版本'), findsNothing);
    expect(find.text('未获取到 GitHub 发布信息'), findsOneWidget);
    await flushNotices(tester);
  });

  testWidgets('查看数据库版本：按库列出实际版本，版本不符时标出期望值', (tester) async {
    final service = FakeUpdateCheckService([const NoRelease()]);
    final dbService = FakeDebugDatabaseService()
      ..databases = const [
        DebugDbInfo(
          id: 'library',
          label: '书籍目录库',
          path: '/x/narrchat_library.db',
          expectedVersion: 30005,
          actualVersion: 30005,
          sizeBytes: 10,
          exists: true,
        ),
        DebugDbInfo(
          id: 'book:b1',
          label: '书 b1',
          path: '/x/books/narrbook_b1.db',
          expectedVersion: 30005,
          actualVersion: 30003,
          sizeBytes: 20,
          exists: true,
        ),
        DebugDbInfo(
          id: 'sync',
          label: '本地同步库',
          path: '/x/local_db/sync.db',
          expectedVersion: 30000,
          actualVersion: 0,
          sizeBytes: 0,
          exists: false,
        ),
      ];
    await _pumpDebugScreen(tester, service, dbService: dbService);

    await _tapVersionItem(tester);

    expect(find.text('数据库版本'), findsOneWidget);
    expect(find.textContaining('3.0 起数据分成多个库文件'), findsOneWidget);
    // 版本一致：只显示实际版本（编码 + 人读形式）。
    expect(find.text('书籍目录库：3.5（30005）'), findsOneWidget);
    // 版本落后：标出期望值。
    expect(find.text('书 b1：3.3（30003）（期望 3.5（30005））'), findsOneWidget);
    // 文件不存在的库不展示。
    expect(find.textContaining('本地同步库'), findsNothing);
  });

  testWidgets('读取数据库版本失败：悬浮通知提示，不弹对话框', (tester) async {
    final service = FakeUpdateCheckService([const NoRelease()]);
    await _pumpDebugScreen(
      tester,
      service,
      dbService: _ThrowingDebugDatabaseService(),
    );

    await _tapVersionItem(tester);

    expect(find.text('数据库版本'), findsNothing);
    expect(find.text('读取数据库版本失败：Bad state: 数据库已被占用'), findsOneWidget);
    await flushNotices(tester);
  });

  testWidgets('模拟数据版本过新：进入真实拦截页，路由栈清空、无任何返回出口', (tester) async {
    final service = FakeUpdateCheckService([const NoRelease()]);
    await _pumpDebugScreen(tester, service);

    await _tapBlockItem(tester);

    // 与真实启动拦截同一套界面：版本、涉及数据、两个动作。
    expect(find.text('需要更新 NarrChat'), findsOneWidget);
    expect(
      find.text('999.9999（9999999）'),
      findsOneWidget,
      reason: '数据版本取两段式最大值，真实版本短时间内追不平',
    );
    expect(find.text('3.5（30005）'), findsOneWidget, reason: '程序支持');
    expect(find.text('退出程序'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);

    // 必须手动重启：调试页连同整条路由栈都已被移除，没有任何退回去的路。
    expect(find.byType(DebugScreen), findsNothing);
    expect(find.byType(BackButton), findsNothing);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
      isFalse,
      reason: '路由栈已清空，页面内无法返回',
    );

    // 遮罩不可点穿。
    await tester.tapAt(const Offset(6, 6));
    await tester.pump();
    expect(find.text('需要更新 NarrChat'), findsOneWidget);
  });

  testWidgets('模拟数据版本过新：检查更新走注入服务，且不给「跳过此版本」', (tester) async {
    final service = FakeUpdateCheckService([const UpdateAvailable(_release)]);
    await _pumpDebugScreen(tester, service);

    await _tapBlockItem(tester);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(service.calls, 1);
    expect(service.includePrereleaseValues.single, isTrue, reason: '强制含预发布');
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('跳过此版本'), findsNothing, reason: '唯一能救数据的版本不许跳过');
    await flushNotices(tester);
  });

  testWidgets('查看全部数据文件：进入只读文件浏览页并列出根目录', (tester) async {
    final service = FakeUpdateCheckService([const NoRelease()]);
    final fileService = FakeDebugFileService(
      directories: {
        '': [
          debugFileEntry('user_data', isDirectory: true),
          debugFileEntry('local_config', isDirectory: true),
        ],
      },
    );
    await _pumpDebugScreen(tester, service, fileService: fileService);

    await tester.tap(find.text('查看全部数据文件（只读）'));
    await tester.pumpAndSettle();

    expect(find.byType(DebugFilesScreen), findsOneWidget);
    expect(fileService.listedPaths, ['']);
    expect(find.text('user_data'), findsOneWidget);
    expect(find.text('local_config'), findsOneWidget);
    // 旧的数据库结构入口已被替换，不应当还能看到。
    expect(find.text('查看数据库结构、内容和表（可切换库）'), findsNothing);
  });
}
