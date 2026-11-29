import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/round.dart';
import 'package:narrchat/widgets/body_char_stats_card.dart';
import 'package:narrchat/widgets/token_usage_bubble.dart';
import 'package:narrchat/widgets/token_usage_pill.dart';

/// 「正文字数统计」卡：点击 Token 栏后与 Token 卡一起弹出、叠在它上方，
/// 每次打开都按当时的正文现算（不落库）。
///
/// 正文用混排文本，四个指标各不相同：
/// - 汉字 9（他推开门 / 风灌了进来）；
/// - 英文单词 4（Welcome / home / she / said）；
/// - 标点 6（，。 以及引号、逗号、句点）；
/// - 总字数 37（含空格与换行）。
const _narrative = '他推开门，风灌了进来。\n"Welcome home," she said.';

Round _round({String narrative = _narrative, bool subagent = false}) => Round(
  bookUuid: 'b1',
  roundIndex: 1,
  modelName: 'deepseek-flash',
  tokensIn: 100,
  cachedTokensIn: 50,
  tokensOut: 30,
  aiNarrative: narrative,
  subagentModelName: subagent ? 'deepseek-v4-pro' : '',
);

String _textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

/// 单独 pump 字数卡：不需要任何 Provider / 数据库，证明它只吃 [Round]。
Future<void> _pumpCard(WidgetTester tester, Round round) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(child: BodyCharStatsCard(round: round)),
      ),
    ),
  );
}

/// 以左下角放置 Token 栏（弹卡默认在它上方，视口内放得下）。
Future<void> _pumpPill(WidgetTester tester, Round round) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomLeft,
          child: TokenUsagePill(round: round),
        ),
      ),
    ),
  );
}

Future<void> _openPopup(WidgetTester tester, Round round) async {
  await _pumpPill(tester, round);
  await tester.tap(find.byType(TokenUsagePill));
  await tester.pumpAndSettle();
}

void main() {
  group('正文字数统计卡：数值', () {
    testWidgets('四个指标按正文各自计算', (tester) async {
      await _pumpCard(tester, _round());

      expect(find.text('正文字数统计'), findsOneWidget);
      expect(_textOf(tester, 'body_char_stats_total'), '37');
      expect(_textOf(tester, 'body_char_stats_chinese'), '9');
      expect(_textOf(tester, 'body_char_stats_words'), '4');
      expect(_textOf(tester, 'body_char_stats_punctuation'), '6');
    });

    testWidgets('总字数带千分位（长文本读数直观）', (tester) async {
      await _pumpCard(tester, _round(narrative: '一' * 1234));

      expect(_textOf(tester, 'body_char_stats_total'), '1,234');
      expect(_textOf(tester, 'body_char_stats_chinese'), '1,234');
      expect(_textOf(tester, 'body_char_stats_words'), '0');
      expect(_textOf(tester, 'body_char_stats_punctuation'), '0');
    });

    testWidgets('正文为空：四个指标都是 0', (tester) async {
      await _pumpCard(tester, _round(narrative: ''));

      expect(_textOf(tester, 'body_char_stats_total'), '0');
      expect(_textOf(tester, 'body_char_stats_chinese'), '0');
      expect(_textOf(tester, 'body_char_stats_words'), '0');
      expect(_textOf(tester, 'body_char_stats_punctuation'), '0');
    });
  });

  group('正文字数统计卡：在弹层里的位置与选中', () {
    testWidgets('打开 Token 栏：字数卡叠在 Token 卡上方，左右对齐同宽', (tester) async {
      await _openPopup(tester, _round());

      final statsCard = find.byType(BodyCharStatsCard);
      final tokenCard = find.byType(TokenUsageBubble);
      expect(statsCard, findsOneWidget);
      expect(tokenCard, findsOneWidget);

      final statsRect = tester.getRect(statsCard);
      final tokenRect = tester.getRect(tokenCard);
      expect(statsRect.bottom, lessThanOrEqualTo(tokenRect.top));
      expect(statsRect.left, moreOrLessEquals(tokenRect.left, epsilon: 0.01));
      expect(statsRect.width, moreOrLessEquals(tokenRect.width, epsilon: 0.01));
    });

    testWidgets('启用子模型的两张卡同样等宽（宽版）', (tester) async {
      await _openPopup(tester, _round(subagent: true));

      final statsRect = tester.getRect(find.byType(BodyCharStatsCard));
      final tokenRect = tester.getRect(find.byType(TokenUsageBubble));
      expect(statsRect.width, moreOrLessEquals(tokenRect.width, epsilon: 0.01));
      expect(statsRect.width, greaterThan(300));
    });

    testWidgets('两张卡共用一个选中区（跨卡选中、共用复制工具条）', (tester) async {
      await _openPopup(tester, _round());

      // 整个弹层只有一处 SelectionArea：字数卡与 Token 卡都在里面。
      expect(find.byType(SelectionArea), findsOneWidget);
      final area = find.byType(SelectionArea);
      expect(
        find.descendant(of: area, matching: find.byType(BodyCharStatsCard)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: area, matching: find.byType(TokenUsageBubble)),
        findsOneWidget,
      );
    });

    testWidgets('点两张卡之间的缝隙不会关掉弹层（卡外才关）', (tester) async {
      await _openPopup(tester, _round());

      final statsRect = tester.getRect(find.byType(BodyCharStatsCard));
      // 间隙 8dp，取正中间那一点。
      await tester.tapAt(Offset(statsRect.center.dx, statsRect.bottom + 4));
      await tester.pumpAndSettle();
      expect(find.byType(BodyCharStatsCard), findsOneWidget);
      expect(find.byType(TokenUsageBubble), findsOneWidget);

      await tester.tapAt(const Offset(790, 5));
      await tester.pumpAndSettle();
      expect(find.byType(BodyCharStatsCard), findsNothing);
    });
  });

  group('正文字数统计卡：每次打开都现算', () {
    testWidgets('正文改过后重新打开，数字随之变化（不入库、无缓存）', (tester) async {
      var round = _round(narrative: '一二三');
      late StateSetter rebuildPill;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuildPill = setState;
                return Align(
                  alignment: Alignment.bottomLeft,
                  child: TokenUsagePill(round: round),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byType(TokenUsagePill));
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'body_char_stats_total'), '3');

      // 点卡外关闭弹层，改正文后重新打开。
      await tester.tapAt(const Offset(790, 5));
      await tester.pumpAndSettle();
      expect(find.byType(BodyCharStatsCard), findsNothing);

      rebuildPill(() => round = _round(narrative: '一二三四五六'));
      await tester.pump();

      await tester.tap(find.byType(TokenUsagePill));
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'body_char_stats_total'), '6');
      expect(_textOf(tester, 'body_char_stats_chinese'), '6');
    });
  });
}
