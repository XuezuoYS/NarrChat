import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/book.dart';
import 'package:narrchat/providers/round_provider.dart';
import 'package:narrchat/services/ai_service.dart';
import 'package:narrchat/widgets/chat_bubble.dart';
import 'package:narrchat/widgets/markdown_preview.dart';
import 'package:narrchat/widgets/streaming_markdown.dart';

import 'helpers/chat_harness.dart';
import 'helpers/fakes.dart';

/// 对话消息列表最外层（ListView 自带）的滚动状态。
ScrollableState chatScrollable(WidgetTester tester) {
  return tester.state<ScrollableState>(
    find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
}

/// 对话消息列表的滚动偏移。
double chatOffset(WidgetTester tester) => chatScrollable(tester).position.pixels;

/// 距**底部**的距离（0 = 贴底）。
///
/// 消息列 `reverse: true`（底部锚定）：offset 0 即底部
/// （[ScrollPosition.minScrollExtent]），因此该值就是 `pixels` 本身。
/// 旧实现是正向列表，底部为 `maxScrollExtent`，且 `maxScrollExtent` 在懒加载
/// 列表里是**估算值**——那时「滚到底部」要靠 `jumpTo(估算值)` 再逐帧补滚，
/// 估算偏大时会先冲过头再回弹（实测 45/80 帧越界、最大 390.7px）。
double chatBottomGap(WidgetTester tester) {
  final pos = chatScrollable(tester).position;
  return pos.pixels - pos.minScrollExtent;
}

/// 用慢速手势把对话列表滚动到底部（无惯性甩动，便于确定性断言）。
///
/// 手势方向与列表方向无关：向上拖动 = 揭示**更新**的内容（= 朝底部，
/// `pixels` 减小到 `minScrollExtent`）；向下拖动 = 揭示**更旧**的内容。
Future<void> scrollChatToBottom(WidgetTester tester) async {
  final start = tester.getCenter(find.byType(ListView));
  final gesture = await tester.startGesture(start);
  for (var i = 0; i < 8; i++) {
    await gesture.moveBy(const Offset(0, -300));
    await tester.pump();
  }
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// 自动跟随滚动：流式生成期间内容增长不得把正在上翻阅读的用户拉回底部。
///
/// 「结束流式并等待 sendRound 完成」用 `helpers/chat_harness.dart` 的
/// [finishStream]（发送按钮的无限转圈动画使 pumpAndSettle 无法直接使用）。
void main() {
  const book = Book(uuid: kHarnessBookUuid, title: '测试书');

  /// 构造「前短后长」轮次并 pump 对话页：前 [shortCount] 轮短正文 + 末 [longCount] 轮长正文。
  ///
  /// 播种全部在 `pumpChatScreen` **之前**、并包在 `tester.runAsync` 里：
  /// 首帧的 `loadRounds` 要做真库 I/O，fake-async 区域里等不到，会永久挂起。
  /// （`createBook` 对已存在的 uuid 是幂等的，所以先播种再 pump 是安全的。）
  Future<RoundProvider> pumpUnevenRounds(
    WidgetTester tester, {
    int shortCount = 24,
    int longCount = 3,
    AiService? ai,
  }) async {
    final stack = (await tester.runAsync(TestStack.create))!;
    addTearDown(() => tester.runAsync(stack.dispose));
    await tester.runAsync(() async {
      await stack.seedBook(uuid: kHarnessBookUuid, title: '测试书');
      for (var i = 1; i <= shortCount + longCount; i++) {
        final isLong = i > shortCount;
        final seeded = await stack.seedRound(
          kHarnessBookUuid,
          roundIndex: i,
          userInput: '第 $i 轮的用户输入',
          aiNarrative: isLong ? '尾部剧情。' * 200 : '好。',
        );
        await stack.repos.rounds.updateContent(
          bookUuid: kHarnessBookUuid,
          generationUuid: seeded.uuid,
          fields: const {'current_time': '第一天 午时'},
        );
      }
    });
    final provider = await pumpChatScreen(tester, stack: stack, ai: ai);
    await settle(tester);
    return provider;
  }

  testWidgets('打开内容不均的多轮次书籍：首帧即位于底部且稳定', (tester) async {
    await pumpUnevenRounds(tester);

    expect(
      chatBottomGap(tester),
      closeTo(0, 1),
      reason: 'reverse 底部锚定：offset 0 就是真实底部，无需跳转与逐帧收敛',
    );
    // 稳定：再 settle 一次位置不变（旧实现要 68 帧 / 1306ms 才收敛）。
    final offsetAfterFirst = chatScrollable(tester).position.pixels;
    await settle(tester);
    expect(chatScrollable(tester).position.pixels, closeTo(offsetAfterFirst, 0.5));
    expect(chatBottomGap(tester), closeTo(0, 1));
  });

  testWidgets('打开单轮书籍：位于底部', (tester) async {
    await pumpChatScreen(tester, seedRounds: 1);

    expect(chatBottomGap(tester), closeTo(0, 1));
  });

  testWidgets('贴底生成：连续增量不改变滚动偏移（无越界、无脚本补滚）', (tester) async {
    final ai = FakeStreamingAiService();
    final provider = await pumpChatScreen(
      tester,
      ai: ai,
      seedRounds: 6,
      seedBodyRepeats: 200,
    );
    expect(chatBottomGap(tester), closeTo(0, 1), reason: '起始即底部');

    final sendFuture = provider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();

    final offsets = <double>[];
    for (var i = 0; i < 24; i++) {
      ai.emit('流式增量内容第 $i 段，用来让正文继续长高。');
      await tester.pump(const Duration(milliseconds: 16));
      final pos = chatScrollable(tester).position;
      offsets.add(pos.pixels);
      expect(
        pos.pixels,
        inInclusiveRange(pos.minScrollExtent - 0.5, pos.maxScrollExtent + 0.5),
        reason: '贴底生成期间不得越界（旧实现：越界帧 45/80、最大 390.7px）',
      );
    }

    expect(
      offsets.every((p) => p == 0),
      isTrue,
      reason: 'reverse 列表在坐标起点插入新内容不改变 pixels（无需任何脚本 jumpTo）：$offsets',
    );
    expect(await finishStream(tester, ai, provider, sendFuture), isTrue);
  });

  testWidgets('流式输出时触屏按住下滑（上翻阅读），不会被自动滚动拉回底部', (tester) async {
    final ai = FakeStreamingAiService();
    final roundProvider = await pumpChatScreen(tester, ai: ai, seedRounds: 6);

    // 滚动到底部。
    await scrollChatToBottom(tester);
    expect(chatBottomGap(tester), closeTo(0, 1));

    // 开始流式生成并推送首个增量（自动跟随已接管）。
    final sendFuture = roundProvider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();
    ai.emit('第一段内容');
    await tester.pump();
    expect(chatBottomGap(tester), closeTo(0, 1));

    // 用户触屏按住并向下滑动（内容下移、offset 增大 → 离开底部），手指不松开。
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(ListView)));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    final posAfterDrag = chatOffset(tester);
    // 已离开底部（但仍在 80px 阈值内——旧实现正是此处被拉回）。
    expect(chatBottomGap(tester), greaterThan(0));

    // 流式继续输出新内容（触发 rebuild）：手指按住期间不得被拉回底部。
    ai.emit('第二段内容');
    await tester.pump();
    expect(chatOffset(tester), closeTo(posAfterDrag, 1));

    // 松手，结束流式。
    await gesture.up();
    await tester.pump();
    expect(await finishStream(tester, ai, roundProvider, sendFuture), isTrue);
  });

  testWidgets('上翻暂停自动跟随，回到底部后恢复跟随', (tester) async {
    final ai = FakeStreamingAiService();
    final roundProvider = await pumpChatScreen(tester, ai: ai, seedRounds: 6);

    await scrollChatToBottom(tester);
    expect(chatBottomGap(tester), closeTo(0, 1));

    final sendFuture = roundProvider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();
    ai.emit('第一段内容');
    await tester.pump();

    // 用户上翻一段距离后松手：之后流式内容不得再把它拉回底部。
    final up = await tester.startGesture(tester.getCenter(find.byType(ListView)));
    await up.moveBy(const Offset(0, 150));
    await tester.pump();
    await up.moveBy(const Offset(0, 300));
    await tester.pump();
    await up.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final gapAway = chatBottomGap(tester);
    expect(gapAway, greaterThan(100));

    ai.emit('上翻后的内容');
    await tester.pump();
    // 不得被拉回底部（阅读位置补偿只会让它离底部更远，见
    // [ReadingAnchorScrollPhysics]；旧实现此处会被 jumpTo 拉回）。
    expect(chatBottomGap(tester), greaterThanOrEqualTo(gapAway - 1));

    // 用户拖回到底部并松手 → 自动跟随恢复。
    await scrollChatToBottom(tester);
    expect(chatBottomGap(tester), closeTo(0, 1));

    ai.emit('回到底部后的内容');
    await tester.pump();
    expect(chatBottomGap(tester), closeTo(0, 1));

    expect(await finishStream(tester, ai, roundProvider, sendFuture), isTrue);
  });

  testWidgets('离底阅读时流式新内容不推走已读内容（阅读位置保持）', (tester) async {
    final ai = FakeStreamingAiService();
    final roundProvider = await pumpChatScreen(
      tester,
      ai: ai,
      seedRounds: 6,
      seedBodyRepeats: 200,
    );
    final sendFuture = roundProvider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();

    // 先贴底推一段，让流式气泡长高（离开底部后它仍在视口下方/边缘并被构建）。
    for (var i = 0; i < 6; i++) {
      ai.emit('开篇正文第 $i 段，用来把气泡撑高。' * 3);
      await tester.pump();
    }

    // 离开底部（向下拖动 = 揭示更旧内容）。
    await tester.drag(find.byType(ListView), const Offset(0, 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final gapBefore = chatBottomGap(tester);
    expect(gapBefore, greaterThan(100), reason: '前提：已离开底部');

    // 参考部件：待定用户气泡（在流式气泡**上方**，已构建）。它若被推走，
    // 说明「视口下方长高」把可视内容整体上移了 —— 正是要避免的现象。
    final reference = find.text('继续剧情');
    expect(reference, findsOneWidget, reason: '前提：参考条目已构建');
    final referenceTopBefore = tester.getTopLeft(reference).dy;

    for (var i = 0; i < 5; i++) {
      ai.emit('更多正文第 $i 段，继续撑高气泡。' * 4);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
    }

    final referenceTopAfter = tester.getTopLeft(reference).dy;
    expect(
      (referenceTopAfter - referenceTopBefore).abs(),
      lessThan(2),
      reason: '离底阅读时可视内容不得被推动（当前位移 '
          '${(referenceTopAfter - referenceTopBefore).toStringAsFixed(1)}px）',
    );
    expect(
      chatBottomGap(tester),
      greaterThan(gapBefore + 1),
      reason: '阅读位置由滚动偏移补偿：内容长高多少，就离底部远多少',
    );

    ai.complete();
    await waitSendDone(tester, roundProvider);
    expect(await sendFuture, isTrue);
  });

  testWidgets('离底阅读流式正文：完成落库后正文不跑出半屏', (tester) async {
    const marker = '正文交接锚点';
    final narrative = List.generate(
      36,
      (i) => '第 $i 段正文，用于撑起足够长的阅读内容。',
    ).join('\n\n');
    final statusTail = List.generate(
      180,
      (i) => '- 状态变化 $i：落库后不会出现在正文气泡里。',
    ).join('\n');
    final raw = '## 剧情演绎\n$marker\n\n$narrative\n\n'
        '## 推荐行动\n\n继续。\n\n'
        '## 当前时间\n第三天 清晨\n\n'
        '## 世界状态\n$statusTail\n\n'
        '## 角色状态\n\n## 记忆总结\n';
    final ai = FakeStreamingAiService(finalContent: raw);
    final provider = await pumpChatScreen(tester, ai: ai, seedRounds: 2);

    final sendFuture = provider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();
    ai.emit(raw);
    await tester.pump();

    // 让流式正文完整排版，滚动到正文段落附近，再用真实手势离开底部。
    await tester.pump(const Duration(milliseconds: 100));
    final streaming = find.byWidgetPredicate(
      (widget) => widget is StreamingMarkdown && widget.data.contains(marker),
    );
    expect(streaming, findsOneWidget, reason: '前提：流式正文已上屏');
    final streamingMarker = find.textContaining(marker, findRichText: true);
    expect(streamingMarker, findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(streamingMarker),
      alignment: 0.4,
      duration: Duration.zero,
    );
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 200));
    expect(chatBottomGap(tester), greaterThan(100), reason: '前提：读者已离开底部');
    final beforeTop = tester.getTopLeft(streaming).dy;

    expect(await finishStream(tester, ai, provider, sendFuture), isTrue);
    await tester.pumpAndSettle();

    final finalNarrative = find.descendant(
      of: find.byType(ChatBubble),
      matching: find.byWidgetPredicate(
        (widget) => widget is MarkdownPreview && widget.data.contains(marker),
      ),
    );
    expect(finalNarrative, findsOneWidget, reason: '落库正文应已替换流式插槽');
    final afterTop = tester.getTopLeft(finalNarrative).dy;
    expect(
      (afterTop - beforeTop).abs(),
      lessThan(450),
      reason: '生成结束后正文应留在半屏内，'
          '实际差 ${(afterTop - beforeTop).abs().toStringAsFixed(1)}px',
    );
    expect(
      chatBottomGap(tester),
      greaterThan(100),
      reason: '读者已离开底部，交接校准不得顺手把他拉回底部',
    );
  });

  testWidgets('生成结束时仍在滚动：落库后仍跳到阅读处', (tester) async {
    const marker = '滚动中交接锚点';
    final narrative = List.generate(
      36,
      (i) => '第 $i 段正文，用于撑起足够长的阅读内容。',
    ).join('\n\n');
    final raw = '## 剧情演绎\n$marker\n\n$narrative\n\n'
        '## 推荐行动\n\n继续。\n\n'
        '## 当前时间\n第三天 清晨\n\n'
        '## 世界状态\n${List.generate(120, (i) => '- 状态变化 $i').join('\n')}\n\n'
        '## 角色状态\n\n## 记忆总结\n';
    final ai = FakeStreamingAiService(finalContent: raw);
    final provider = await pumpChatScreen(tester, ai: ai, seedRounds: 2);

    final sendFuture = provider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();
    ai.emit(raw);
    await tester.pump(const Duration(milliseconds: 100));

    final streaming = find.byWidgetPredicate(
      (widget) => widget is StreamingMarkdown && widget.data.contains(marker),
    );
    expect(streaming, findsOneWidget);
    final streamingMarker = find.textContaining(marker, findRichText: true);
    await Scrollable.ensureVisible(
      tester.element(streamingMarker),
      alignment: 0.4,
      duration: Duration.zero,
    );
    await tester.pump();

    // 手指按住并持续滚动，生成在此过程中结束。
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ListView)),
    );
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 100));
    expect(chatBottomGap(tester), greaterThan(100));
    final beforeTop = tester.getTopLeft(streaming).dy;

    ai.complete();
    await waitSendDone(tester, provider);
    await gesture.up();
    await tester.pumpAndSettle();

    final finalNarrative = find.descendant(
      of: find.byType(ChatBubble),
      matching: find.byWidgetPredicate(
        (widget) => widget is MarkdownPreview && widget.data.contains(marker),
      ),
    );
    expect(finalNarrative, findsOneWidget, reason: '滚动中结束生成也必须留下正文');
    expect(await sendFuture, isTrue);
    final afterTop = tester.getTopLeft(finalNarrative).dy;
    expect(
      (afterTop - beforeTop).abs(),
      lessThan(450),
      reason: '生成结束时正在滚动也不能取消交接，'
          '实际差 ${(afterTop - beforeTop).abs().toStringAsFixed(1)}px',
    );
    expect(
      chatBottomGap(tester),
      greaterThan(100),
      reason: '跳转目标应是阅读处，而不是被生成结束顺手拉回底部',
    );
  });

  testWidgets('展开思考框离底阅读时结束生成：不跳到本轮头部、不来回跳', (tester) async {
    final ai = FakeStreamingAiService();
    final provider = await pumpChatScreen(
      tester,
      ai: ai,
      seedRounds: 4,
      seedBodyRepeats: 40,
    );

    final sendFuture = provider.sendRound(userInput: '继续剧情', book: book);
    await tester.pump();
    // 思考链够长：展开后思考框高于整屏，读者可以边流式边往上翻着读。
    for (var i = 0; i < 60; i++) {
      ai.emitReasoning('第 $i 行思考内容，用来把思考框撑得足够高。\n');
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('思考中'), findsOneWidget, reason: '前提：思考框已上屏');
    await tester.tap(find.text('思考中'));
    await tester.pump();

    // 读者上翻读思考框：正文此时在视口下方（屏幕之外）。
    chatScrollable(tester).position.jumpTo(1200);
    await tester.pump();
    ai.emit('## 剧情演绎\n正文第一段。\n');
    await tester.pump(const Duration(milliseconds: 16));
    final beforeFinish = chatOffset(tester);
    expect(beforeFinish, greaterThan(600), reason: '前提：读者已离底阅读');

    // 收尾期间逐帧记录偏移。旧实现会在这里为了「把正文放回原处」和列表边界
    // 对拉：先跳到本轮头部附近，再被弹回去，于是上下横跳。
    ai.complete();
    final offsets = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 16));
      offsets.add(chatOffset(tester));
      if (!provider.isSending && i > 20) break;
    }
    expect(await sendFuture, isTrue);
    await tester.pumpAndSettle();

    // 1) 不得来回横跳：滚动方向不得反复翻转（同一方向连续滑几帧是允许的）。
    var reversals = 0;
    for (var i = 2; i < offsets.length; i++) {
      final previous = offsets[i - 1] - offsets[i - 2];
      final next = offsets[i] - offsets[i - 1];
      if (previous.abs() > 1 && next.abs() > 1 && previous.sign != next.sign) {
        reversals++;
      }
    }
    expect(reversals, 0, reason: '收尾期间滚动方向反复翻转：$offsets');

    // 2) 不得被甩到本轮头部：落点仍在读者原来读的那一段附近。
    final settled = chatOffset(tester);
    expect(
      (settled - beforeFinish).abs(),
      lessThan(400),
      reason: '落点离原阅读位置太远：$beforeFinish → $settled',
    );

    // 3) 落定后不再自己动。
    await tester.pump(const Duration(milliseconds: 100));
    expect(chatOffset(tester), closeTo(settled, 0.5));
  });

  testWidgets('长列表生成完成后仍贴在底部', (tester) async {
    final ai = FakeStreamingAiService();
    final roundProvider = await pumpUnevenRounds(tester, ai: ai);
    expect(chatBottomGap(tester), closeTo(0, 1));

    // 通过 UI 发送（走生产 _send → _startGeneration / _endGeneration 收尾，
    // 而非直接调 provider，确保生成结束的底部滚动路径被覆盖）。
    await tester.enterText(find.byType(TextField).first, '继续剧情');
    await tester.pump(); // 让发送按钮随输入文本重建（空输入时按钮为禁用态）。
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pump();
    ai.emit('后续内容');
    await tester.pump();

    // 结束流式（isSending 期间不能 pumpAndSettle：发送按钮有无限转圈动画）。
    ai.complete();
    await waitSendDone(tester, roundProvider);
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      chatBottomGap(tester),
      closeTo(0, 1),
      reason: '生成结束后应停在真实底部（reverse：offset 0 为精确边界）',
    );
  });
}
