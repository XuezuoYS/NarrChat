import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/book.dart';
import 'package:narrchat/providers/round_provider.dart';

import 'helpers/chat_harness.dart';
import 'helpers/fakes.dart';

/// 生成结束的落点：读者收尾时在读流式气泡的哪一段，决定落库后停在哪。
///
/// 流式气泡落库后会换成另一个气泡，三段各有不同的去向：
/// - **思考框**（上方）：思考内容落库后不存在 → 落到本轮的**开头**；
/// - **正文**：落到读者正在读的那一段（正文交接锚点，`_NarrativeHandoffAnchor`）；
/// - **正文之后的状态区块**（推荐行动 / 当前时间 / 世界状态 / 角色状态 / 记忆总结）：
///   这些区块落库后被解析走，气泡里不再有 → 落到**最底部**看最新结果。
///
/// 判据在收尾那一帧（流式气泡还在树上）量：视口中间那一行落在哪一段。

const _book = Book(uuid: kHarnessBookUuid, title: '测试书');

/// 一份完整的流式输出：正文 + 正文之后的各区块（后四栏落库后不再显示）。
String _streamRaw(String marker) {
  final body = List.generate(40, (i) => '第 $i 段正文，用来撑起足够长的阅读内容。')
      .join('\n\n');
  final state = List.generate(60, (i) => '- 世界变化 $i：风起于青萍之末。').join('\n');
  return '## 剧情演绎\n$marker\n\n$body\n\n'
      '## 推荐行动\n继续调查。\n\n'
      '## 当前时间\n第三天 清晨\n\n'
      '## 世界状态\n$state\n\n'
      '## 角色状态\n\n## 记忆总结\n';
}

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
        .first)
    .position;

double _listTop(WidgetTester tester) =>
    tester.getTopLeft(find.byType(ListView)).dy;

/// 距列表底部的距离（0 = 贴底；消息列 `reverse: true`，offset 0 即最新一端）。
double _bottomGap(WidgetTester tester) {
  final position = _position(tester);
  return position.pixels - position.minScrollExtent;
}

/// 把 [finder] 的顶边挪到视口内距列表顶 [offset] 处。
///
/// 用真实坐标反推偏移（`reverse` 下 `pixels` 增大 = 内容下移），不依赖
/// `Scrollable.ensureVisible`：懒加载的估算边界会把它的落点带偏。
Future<void> _placeAt(WidgetTester tester, Finder finder, double offset) async {
  final position = _position(tester);
  final current = tester.getTopLeft(finder.first).dy;
  position.jumpTo(position.pixels + (_listTop(tester) + offset - current));
  await tester.pump();
}

/// 开一轮生成，返回流式替身与发送 future。
Future<({FakeStreamingAiService ai, RoundProvider provider, Future<bool> send})>
    _startStreaming(WidgetTester tester, {int seedRounds = 12}) async {
  final ai = FakeStreamingAiService(finalContent: _streamRaw('正文标记行'));
  final provider = await pumpChatScreen(tester, ai: ai, seedRounds: seedRounds);
  final send = provider.sendRound(userInput: '继续剧情', book: _book);
  await tester.pump();
  return (ai: ai, provider: provider, send: send);
}

/// 结束流式并把收尾（落库 / 落点跳转）推进到静止。
Future<void> _finishStreaming(
  WidgetTester tester, {
  required FakeStreamingAiService ai,
  required RoundProvider provider,
  required Future<bool> send,
}) async {
  ai.complete();
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 16));
    if (!provider.isSending && i > 20) break;
  }
  expect(await send, isTrue);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('收尾时在读思考框：落库后落到本轮开头', (tester) async {
    final (:ai, :provider, :send) = await _startStreaming(tester);

    // 思考链够长：展开后思考框高于整屏，读者能上翻着读。
    for (var i = 0; i < 60; i++) {
      ai.emitReasoning('第 $i 行思考内容，用来把思考框撑得足够高。\n');
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('思考中'), findsOneWidget, reason: '前提：思考框已上屏');
    await tester.tap(find.text('思考中'));
    await tester.pump();
    ai.emit(_streamRaw('正文标记行'));
    await tester.pump(const Duration(milliseconds: 100));

    // 让视口中间落在思考正文里（正文此时在屏幕下方）。
    await _placeAt(
      tester,
      find.textContaining('第 30 行思考内容', findRichText: true),
      200,
    );
    expect(_bottomGap(tester), greaterThan(600), reason: '前提：读者已离底');

    await _finishStreaming(tester, ai: ai, provider: provider, send: send);

    // 本轮的用户气泡贴住视口顶 = 落到本轮开头（允许气泡内边距的十几像素）。
    final userText = find.text('继续剧情');
    expect(userText, findsOneWidget, reason: '落点必须真的把本轮建出来');
    final offset = tester.getTopLeft(userText).dy - _listTop(tester);
    expect(offset, greaterThanOrEqualTo(-1));
    expect(
      offset,
      lessThanOrEqualTo(15),
      reason: '应落到本轮开头（实际偏差 ${offset.toStringAsFixed(1)}px）',
    );

    // 落定后不再自己动。
    final settled = _position(tester).pixels;
    await tester.pump(const Duration(milliseconds: 100));
    expect(_position(tester).pixels, closeTo(settled, 0.5));
  });

  // 正文不同位置的读者都该「原地不动」：不能因为落库把思考框 / 正文之后的区块
  // 拿掉，就把人甩回正文顶部（更早的行为正是这样）。
  for (final paragraph in [8, 20, 34]) {
    testWidgets('收尾时在读正文第 $paragraph 段：落库后留在原处', (tester) async {
      final (:ai, :provider, :send) = await _startStreaming(tester);

      ai.emit(_streamRaw('正文标记行'));
      await tester.pump(const Duration(milliseconds: 100));
      final marker = find.textContaining('第 $paragraph 段正文', findRichText: true);
      expect(marker, findsOneWidget, reason: '前提：流式正文已上屏');

      // 让正文这一行落在视口中间（视口中间那行在正文里，且离本轮开头足够远）。
      await _placeAt(tester, marker, 400);
      final beforeTop = tester.getTopLeft(marker.first).dy;
      expect(_bottomGap(tester), greaterThan(600), reason: '前提：读者已离底');

      await _finishStreaming(tester, ai: ai, provider: provider, send: send);

      expect(marker, findsOneWidget, reason: '落库后正文必须仍可见');
      final afterTop = tester.getTopLeft(marker.first).dy;
      expect(
        (afterTop - beforeTop).abs(),
        lessThan(150),
        reason: '正文应留在读者正在读的位置（流式正文的 `## 剧情演绎` 标题落库后'
            '不再渲染，允许这一段高度差），实际位移 '
            '${(afterTop - beforeTop).toStringAsFixed(1)}px',
      );
    });
  }

  testWidgets('收尾时在读正文之后的状态区块：落库后落到最底部', (tester) async {
    final (:ai, :provider, :send) = await _startStreaming(tester);

    ai.emit(_streamRaw('正文标记行'));
    await tester.pump(const Duration(milliseconds: 100));
    final stateLine = find.textContaining('世界变化 20', findRichText: true);
    expect(stateLine, findsOneWidget, reason: '前提：状态区块已上屏');

    // 视口中间落在「世界状态」里（正文早已滚出屏幕）。
    await _placeAt(tester, stateLine, 200);
    expect(_bottomGap(tester), greaterThan(600), reason: '前提：读者已离底');

    await _finishStreaming(tester, ai: ai, provider: provider, send: send);

    expect(
      _bottomGap(tester),
      closeTo(0, 1),
      reason: '读正文之后的状态区块时，收尾应落到最底部',
    );
  });
}
