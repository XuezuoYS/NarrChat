import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/branch.dart';
import 'package:narrchat/providers/bookmark_provider.dart';
import 'package:narrchat/providers/round_provider.dart';
import 'package:narrchat/screens/bookmarks_page.dart';
import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/collapsible_content.dart';
import 'package:provider/provider.dart';

import 'helpers/chat_harness.dart';
import 'helpers/fakes.dart';
import 'helpers/notice_harness.dart';

/// 已经灌好数据、装好 Provider、能从宿主页打开书签页的一套现场。
class _Harness {
  _Harness({
    required this.stack,
    required this.bookUuid,
    required this.rounds,
    required this.bookmarks,
  });

  final TestStack stack;
  final String bookUuid;
  final RoundProvider rounds;
  final BookmarkProvider bookmarks;

  /// 书签页 pop 回来的轮号。
  int? jumpedRound;
}

/// 书签页：列表展示、编辑 / 删除、跳转前的三种提示与激活。
void main() {
  Future<_Harness> prepare(
    WidgetTester tester, {
    required Future<void> Function(TestStack stack, String bookUuid) seed,
    RoundProvider Function(TestStack stack)? roundsBuilder,
    Size size = const Size(1100, 900),
  }) async {
    final stack = (await tester.runAsync(TestStack.create))!;
    addTearDown(() => tester.runAsync(stack.dispose));
    late String bookUuid;
    await tester.runAsync(() async {
      bookUuid = await stack.seedBook(uuid: 'book-1', title: '测试书');
      await seed(stack, bookUuid);
    });
    final rounds = roundsBuilder == null
        ? RoundProvider(rounds: stack.repos.rounds, books: stack.repos.books)
        : roundsBuilder(stack);
    final bookmarks = BookmarkProvider(repository: stack.repos.bookmark);
    await tester.runAsync(() => rounds.loadRounds(bookUuid));

    final harness = _Harness(
      stack: stack,
      bookUuid: bookUuid,
      rounds: rounds,
      bookmarks: bookmarks,
    );

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RoundProvider>.value(value: rounds),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ],
        child: MaterialApp(
          theme: NarrChatTheme.light,
          builder: floatingNoticeBuilder(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    harness.jumpedRound = await BookmarksPage.open(
                      context,
                      bookUuid: bookUuid,
                      bookTitle: '测试书',
                    );
                  },
                  child: const Text('打开书签'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return harness;
  }

  Future<void> openPage(WidgetTester tester) async {
    await tester.tap(find.text('打开书签'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    // 页面首帧后自己读详细列表：真库 I/O 要靠 settle 推。
    await settle(tester);
  }

  testWidgets('空态', (tester) async {
    await prepare(tester, seed: (_, _) async {});
    await openPage(tester);

    expect(find.textContaining('还没有书签'), findsOneWidget);
    expect(find.text('书签'), findsOneWidget, reason: '顶栏标题');
    await flushNotices(tester);
  });

  testWidgets('按轮次升序展示：轮次 / 代次 / 分支 / 描述 / 正文', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        final db = await stack.repos.bookPool.open(bookUuid);
        await db.branches.upsert(
          Branch(
            branchUuid: 'br1',
            branchName: '如果',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1',
          aiNarrative: '第一轮的正文',
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 2,
          uuid: 'g2',
          aiNarrative: '第二轮的正文',
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 3,
          uuid: 'g3',
          branchUuid: 'br1',
          aiNarrative: '分支上的正文',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g2',
          description: '第二轮备注',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g1',
          description: '第一轮备注',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g3',
          description: '分支备注',
        );
      },
    );
    await openPage(tester);

    expect(find.text('《测试书》 · 共 3 条 · 按轮次排序'), findsOneWidget);
    expect(find.text('第一轮备注'), findsOneWidget);
    expect(find.textContaining('第一轮的正文'), findsOneWidget);
    expect(find.text('第 1 轮'), findsOneWidget);
    expect(find.text('第 2 轮'), findsOneWidget);
    expect(find.text('第 3 轮'), findsOneWidget);
    expect(find.text('主线'), findsNWidgets(2));
    expect(find.text('如果'), findsOneWidget);

    // 顺序：第一轮卡片必须排在最上。
    final firstY = tester.getTopLeft(find.text('第一轮备注')).dy;
    final secondY = tester.getTopLeft(find.text('第二轮备注')).dy;
    final thirdY = tester.getTopLeft(find.text('分支备注')).dy;
    expect(firstY, lessThan(secondY));
    expect(secondY, lessThan(thirdY));
    expect(harness.jumpedRound, isNull);
    await flushNotices(tester);
  });

  testWidgets('正文预览收起不超过两行，可展开 / 再收起', (tester) async {
    await prepare(
      tester,
      seed: (stack, bookUuid) async {
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1',
          aiNarrative: '很长的正文。' * 200,
        );
        await stack.seedBookmark(bookUuid, generationUuid: 'g1');
      },
    );
    await openPage(tester);

    final content = find.byType(CollapsibleContent);
    expect(content, findsOneWidget);
    final collapsed = tester.renderObject<RenderCollapsibleContent>(content);
    final lineHeight = collapsed.lineHeight;
    expect(collapsed.needsCollapse, isTrue);
    expect(lineHeight, greaterThan(0));
    expect(
      collapsed.size.height,
      lessThanOrEqualTo(lineHeight * 2 + 1),
      reason: '收起时最多露出两行',
    );
    expect(find.text('展开全文'), findsOneWidget);

    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    final expanded = tester.renderObject<RenderCollapsibleContent>(content);
    expect(expanded.size.height, greaterThan(lineHeight * 2 + 1));
    expect(find.text('收起'), findsOneWidget);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    final recollapsed = tester.renderObject<RenderCollapsibleContent>(content);
    expect(recollapsed.size.height, lessThanOrEqualTo(lineHeight * 2 + 1));
    await flushNotices(tester);
  });

  testWidgets('编辑描述：写库并在列表立即生效', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1',
          aiNarrative: '正文',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g1',
          description: '旧备注',
        );
      },
    );
    await openPage(tester);

    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('编辑书签（第 1 轮）'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '新的备注');
    await tester.tap(find.text('保存'));
    await settle(tester);

    expect(find.text('新的备注'), findsOneWidget);
    expect(find.text('旧备注'), findsNothing);
    final rows = await tester.runAsync(
      () => harness.stack.repos.bookmark.list(harness.bookUuid),
    );
    expect(rows!.single.description, '新的备注');
    await flushNotices(tester);
  });

  testWidgets('删除书签：确认后从列表与库里消失', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1',
          aiNarrative: '正文',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g1',
          description: '要删的',
        );
      },
    );
    await openPage(tester);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await settle(tester);

    expect(find.text('要删的'), findsNothing);
    expect(find.textContaining('还没有书签'), findsOneWidget);
    final rows = await tester.runAsync(
      () => harness.stack.repos.bookmark.list(harness.bookUuid),
    );
    expect(rows, isEmpty);
    await flushNotices(tester);
  });

  testWidgets('行不存在：卡片提示 + 跳转弹「书签对应的行不存在」并可删除', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1',
          aiNarrative: '正文',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g1',
          description: '会被删掉行',
        );
        final db = await stack.repos.bookPool.open(bookUuid);
        await db.rounds.delete(const ['g1']);
      },
    );
    await openPage(tester);

    expect(find.text('书签对应的行不存在。'), findsOneWidget);

    await tester.tap(find.text('跳转'));
    await tester.pumpAndSettle();
    expect(find.text('无法跳转'), findsOneWidget);
    expect(find.text('书签对应的行不存在。'), findsNWidgets(2), reason: '卡片 + 对话框');

    await tester.tap(find.text('删除书签'));
    await settle(tester);
    expect(find.textContaining('还没有书签'), findsOneWidget);
    final rows = await tester.runAsync(
      () => harness.stack.repos.bookmark.list(harness.bookUuid),
    );
    expect(rows, isEmpty);
    await flushNotices(tester);
  });

  testWidgets('未激活：确认框逐条列出改动轮，确认后激活并带回轮号', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1a',
          aiNarrative: '第一代正文',
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1b',
          aiNarrative: '第二代正文',
          isUsing: false,
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g1b',
          description: '收藏第二代',
        );
      },
    );
    await openPage(tester);

    await tester.tap(find.text('跳转'));
    await tester.pumpAndSettle();
    expect(find.text('跳转并激活书签'), findsOneWidget);
    expect(find.textContaining('· 第 1 轮：当前为第 1 代，书签为第 2 代'), findsOneWidget);

    await tester.tap(find.text('激活并跳转'));
    await settle(tester);
    await tester.pumpAndSettle();

    expect(harness.jumpedRound, 1);
    expect(harness.rounds.rounds.single.uuid, 'g1b');
    expect(find.text('打开书签'), findsOneWidget, reason: '书签页已经关闭');
    await flushNotices(tester);
  });

  testWidgets('生成中：未激活书签不能激活，只给提示', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1a',
          aiNarrative: '第一代正文',
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1b',
          aiNarrative: '第二代正文',
          isUsing: false,
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'g1b',
          description: '收藏第二代',
        );
      },
      roundsBuilder: (stack) => _AlwaysSendingRounds(
        rounds: stack.repos.rounds,
        books: stack.repos.books,
      ),
    );
    await openPage(tester);

    await tester.tap(find.text('跳转'));
    await tester.pump();
    await settleNoticeEnter(tester);
    expect(find.textContaining('正在生成中，暂不可激活书签'), findsOneWidget);
    expect(find.text('跳转并激活书签'), findsNothing);
    expect(harness.jumpedRound, isNull);
    expect(harness.rounds.rounds.single.uuid, 'g1a');
    await flushNotices(tester);
  });

  testWidgets('跨分支：确认框说明分支切换，激活后回到被收藏的分支', (tester) async {
    final harness = await prepare(
      tester,
      seed: (stack, bookUuid) async {
        final db = await stack.repos.bookPool.open(bookUuid);
        await db.branches.upsert(
          Branch(
            branchUuid: 'br1',
            branchName: '如果',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 1,
          uuid: 'g1',
          aiNarrative: '主线正文',
        );
        await stack.seedRound(
          bookUuid,
          roundIndex: 2,
          uuid: 'h2',
          branchUuid: 'br1',
          aiNarrative: '如果线正文',
        );
        await stack.seedBookmark(
          bookUuid,
          generationUuid: 'h2',
          description: '如果线书签',
        );
      },
    );
    await openPage(tester);

    await tester.tap(find.text('跳转'));
    await tester.pumpAndSettle();
    expect(find.textContaining('书签位于分支「如果」，当前分支为「主线」'), findsOneWidget);
    await tester.tap(find.text('切换分支并跳转'));
    await settle(tester);
    await tester.pumpAndSettle();

    expect(harness.jumpedRound, 2);
    expect(harness.rounds.workingBranchUuid, 'br1');
    expect(harness.rounds.rounds.single.uuid, 'h2');
    await flushNotices(tester);
  });
}

/// 永远处于“生成中”的 RoundProvider：验证未激活书签在生成期间被拦下。
class _AlwaysSendingRounds extends RoundProvider {
  _AlwaysSendingRounds({required super.rounds, required super.books});

  @override
  bool get isSending => true;
}
