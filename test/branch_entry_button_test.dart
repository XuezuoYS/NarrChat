import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/branch_entry_button.dart';

/// 顶栏分支入口 `BranchEntryButton` 的宽度自决逻辑：
/// - 宽上限足够时显示「图标 + 分支名」（长名单行省略）；
/// - 连分支名前两个字都放不开时收成方形图标按钮，完整名称放 Tooltip；
/// - 判定看的是**标签实际可用宽度**（上限扣掉图标 / 间距 / 内边距），
///   长名还要留出省略号的位置，保证文字形态至少露出两个真实字符。
void main() {
  const entryKey = ValueKey('branch-entry-under-test');

  /// 用给定宽度上限 pump 入口（模拟顶栏 `titleTrailing` 的 ConstrainedBox）。
  Future<void> pumpEntry(
    WidgetTester tester, {
    required String label,
    required double maxWidth,
    VoidCallback? onPressed,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: NarrChatTheme.light,
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: BranchEntryButton(
                key: entryKey,
                label: label,
                onPressed: onPressed ?? () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('宽上限：显示分支名，点击触发回调', (tester) async {
    var taps = 0;
    await pumpEntry(
      tester,
      label: '如果线',
      maxWidth: 300,
      onPressed: () => taps++,
    );

    expect(find.text('如果线'), findsOneWidget);
    expect(find.byKey(BranchEntryButton.compactIconKey), findsNothing);
    expect(
      tester.getSize(find.byKey(entryKey)).width,
      lessThan(300),
      reason: '短名按内容定宽，不占满上限',
    );

    await tester.tap(find.byKey(entryKey));
    expect(taps, 1);
  });

  testWidgets('连两个字都放不开：收成方形图标按钮，Tooltip 显示完整名', (tester) async {
    var taps = 0;
    await pumpEntry(
      tester,
      label: '如果线',
      maxWidth: 80,
      onPressed: () => taps++,
    );

    final size = tester.getSize(find.byKey(entryKey));
    expect(find.byKey(BranchEntryButton.compactIconKey), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(entryKey), matching: find.byType(Text)),
      findsNothing,
      reason: '不再保留显示不出字的文字区',
    );
    expect(
      size.width,
      closeTo(size.height, 0.5),
      reason: '是正方形（实际 ${size.width}×${size.height}）',
    );
    expect(size.width, lessThan(80), reason: '把省下的宽度还给书名');
    expect(find.byTooltip('如果线'), findsOneWidget);

    await tester.tap(find.byKey(entryKey));
    expect(taps, 1);
  });

  testWidgets('刚好放得下两个字：保留文字，不误收', (tester) async {
    await pumpEntry(tester, label: '主线', maxWidth: 84);

    expect(find.text('主线'), findsOneWidget);
    expect(find.byKey(BranchEntryButton.compactIconKey), findsNothing);
  });

  testWidgets('长名：按「前两个字 + 省略号」判断，仍放不下就收成图标', (tester) async {
    // 标签区 36dp：两个字放得下，但长名还要留省略号的位置，因此收成图标。
    await pumpEntry(tester, label: '如果线很长很长', maxWidth: 90);

    expect(find.byKey(BranchEntryButton.compactIconKey), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(entryKey), matching: find.byType(Text)),
      findsNothing,
    );
  });
}
