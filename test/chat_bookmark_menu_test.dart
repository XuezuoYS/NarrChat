import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/chat_harness.dart';
import 'helpers/fakes.dart';
import 'helpers/notice_harness.dart';

/// 对话页书签入口：右键 / 长按菜单、顶栏入口、跳转定位。
void main() {
  Finder menuValues(String value) => find.byWidgetPredicate(
    (widget) => widget is PopupMenuItem<String> && widget.value == value,
  );

  testWidgets('AI 气泡右键首项是「添加书签」；已加后变「编辑书签」', (tester) async {
    final stack = (await tester.runAsync(TestStack.create))!;
    addTearDown(() => tester.runAsync(stack.dispose));
    await tester.runAsync(() async {
      await stack.seedBook(uuid: kHarnessBookUuid, title: '测试书');
      await stack.seedRounds(kHarnessBookUuid, count: 2, bodyRepeats: 1);
    });
    await pumpChatScreen(tester, stack: stack);

    // 顶栏三个图标的视觉尺寸必须一致（书签不能比书籍设置 / 通用设置小）。
    final bookmarkIconSize = tester.getSize(
      find.descendant(
        of: find.byKey(const ValueKey('chat-bookmark-entry')),
        matching: find.byType(Icon),
      ),
    );
    final bookSettingsIconSize = tester.getSize(
      find.descendant(of: find.byTooltip('书籍设置'), matching: find.byType(Icon)),
    );
    final appSettingsIconSize = tester.getSize(
      find.descendant(of: find.byTooltip('设置'), matching: find.byType(Icon)),
    );
    expect(bookmarkIconSize, const Size(24, 24));
    expect(bookmarkIconSize, bookSettingsIconSize);
    expect(bookmarkIconSize, appSettingsIconSize);

    await tester.longPress(find.text('第 2 轮的剧情正文。'));
    await tester.pumpAndSettle();

    final items = tester
        .widgetList<PopupMenuItem<String>>(find.byType(PopupMenuItem<String>))
        .toList();
    expect(items.first.value, 'bookmark', reason: '书签必须是右键菜单第一项');
    expect(find.text('添加书签'), findsOneWidget);

    await tester.tap(find.text('添加书签'));
    await tester.pumpAndSettle();
    expect(find.text('添加书签（第 2 轮）'), findsOneWidget);

    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '这段很好');
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('保存')),
    );
    await settle(tester);

    final rows = await tester.runAsync(
      () => stack.repos.bookmark.list(kHarnessBookUuid),
    );
    expect(rows!.single.description, '这段很好');
    expect(rows.single.uuid, isNotEmpty);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chat-bookmark-entry')),
        matching: find.text('1'),
      ),
      findsOneWidget,
      reason: '顶栏书签角标显示数量',
    );
    await settleNoticeEnter(tester);
    expect(find.text('已添加书签'), findsOneWidget);
    await flushNotices(tester);

    // 再开：首项变「编辑书签」，且预填原描述。
    await tester.longPress(find.text('第 2 轮的剧情正文。'));
    await tester.pumpAndSettle();
    expect(find.text('编辑书签'), findsOneWidget);
    await tester.tap(find.text('编辑书签'));
    await tester.pumpAndSettle();
    expect(find.text('这段很好'), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('取消')),
    );
    await tester.pumpAndSettle();
    await flushNotices(tester);
  });

  testWidgets('用户气泡菜单没有书签项', (tester) async {
    await pumpChatScreen(tester, seedRounds: 1, seedBodyRepeats: 1);

    await tester.longPress(find.text('第 1 轮的用户输入'));
    await tester.pumpAndSettle();

    expect(menuValues('bookmark'), findsNothing);
    expect(find.text('添加书签'), findsNothing);
    expect(find.text('编辑书签'), findsNothing);
  });

  testWidgets('错误代菜单没有书签项（没有 AI 回复可收藏）', (tester) async {
    final stack = (await tester.runAsync(TestStack.create))!;
    addTearDown(() => tester.runAsync(stack.dispose));
    await tester.runAsync(() async {
      await stack.seedBook(uuid: kHarnessBookUuid, title: '测试书');
      await stack.seedRound(
        kHarnessBookUuid,
        roundIndex: 1,
        uuid: 'err',
        aiNarrative: '',
        messageStatus: 'error',
        message: '模拟失败',
      );
    });
    await pumpChatScreen(tester, stack: stack);

    await tester.longPress(find.text('模拟失败'));
    await tester.pumpAndSettle();

    expect(menuValues('bookmark'), findsNothing);
    expect(find.text('添加书签'), findsNothing);
  });

  testWidgets('顶栏书签图标打开书签页；跳到活动链上的书签会定位到那一轮', (tester) async {
    final stack = (await tester.runAsync(TestStack.create))!;
    addTearDown(() => tester.runAsync(stack.dispose));
    await tester.runAsync(() async {
      await stack.seedBook(uuid: kHarnessBookUuid, title: '测试书');
      final seeded = await stack.seedRounds(
        kHarnessBookUuid,
        count: 20,
        bodyRepeats: 40,
      );
      await stack.seedBookmark(
        kHarnessBookUuid,
        generationUuid: seeded.first.uuid,
        description: '开头那一段',
      );
    });
    await pumpChatScreen(tester, stack: stack, seedRounds: 0);

    await tester.tap(find.byKey(const ValueKey('chat-bookmark-entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await settle(tester);

    expect(find.textContaining('开头那一段'), findsOneWidget);
    expect(find.text('跳转'), findsOneWidget);

    await tester.tap(find.text('跳转'));
    await settle(tester);
    await tester.pumpAndSettle();

    // 已回到对话页，并定位到第 1 轮（用户气泡与正文都可见）。
    expect(find.text('第 1 轮的用户输入'), findsOneWidget);
    expect(find.textContaining('第 1 轮的剧情正文。'), findsWidgets);
    await flushNotices(tester);
  });
}
