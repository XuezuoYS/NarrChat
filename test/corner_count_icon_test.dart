import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/corner_count_icon.dart';

/// 通用「图标 + 右下角数字角标」：偏移量、位数上限、描边宽度、颜色等接口。
void main() {
  Future<void> pump(
    WidgetTester tester, {
    required int count,
    Widget? icon,
    double iconSize = CornerCountIcon.defaultIconSize,
    double leftOffset = CornerCountIcon.defaultLeftOffset,
    double upOffset = CornerCountIcon.defaultUpOffset,
    int maxDigits = CornerCountIcon.defaultMaxDigits,
    double outlineWidth = CornerCountIcon.defaultOutlineWidth,
    double fontSize = CornerCountIcon.defaultFontSize,
    Color? numberColor,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: NarrChatTheme.light,
        home: Scaffold(
          body: Center(
            child: CornerCountIcon(
              icon: icon ?? const Icon(Icons.star_border),
              count: count,
              iconSize: iconSize,
              leftOffset: leftOffset,
              upOffset: upOffset,
              maxDigits: maxDigits,
              outlineWidth: outlineWidth,
              fontSize: fontSize,
              numberColor: numberColor,
            ),
          ),
        ),
      ),
    );
  }

  Finder maskOfIcon() => find.descendant(
    of: find.byType(CornerCountIcon),
    matching: find.byType(GlyphNotchMask),
  );

  testWidgets('任意图标可接入：默认 24dp，iconSize 可改', (tester) async {
    await pump(tester, count: 1);
    expect(find.byIcon(Icons.star_border), findsOneWidget);
    expect(tester.getSize(find.byType(Icon)), const Size(24, 24));

    await pump(tester, count: 1, iconSize: 32);
    expect(tester.getSize(find.byType(Icon)), const Size(32, 32));
  });

  testWidgets('单字中心按向左 / 向上偏移量定位', (tester) async {
    await pump(tester, count: 1, leftOffset: 10, upOffset: 8);
    final iconRect = tester.getRect(find.byType(Icon));
    final textCenter = tester.getCenter(find.text('1'));
    expect(textCenter.dx, closeTo(iconRect.right - 10, 1.0));
    expect(textCenter.dy, closeTo(iconRect.bottom - 8, 1.0));

    // 换成默认偏移：单字中心仍在图标右下角的默认内缩点。
    await pump(tester, count: 1);
    final defaultIconRect = tester.getRect(find.byType(Icon));
    final defaultCenter = tester.getCenter(find.text('1'));
    expect(
      defaultCenter.dx,
      closeTo(defaultIconRect.right - CornerCountIcon.defaultLeftOffset, 1.0),
    );
    expect(
      defaultCenter.dy,
      closeTo(defaultIconRect.bottom - CornerCountIcon.defaultUpOffset, 1.0),
    );
  });

  testWidgets('数字最大长度：超出时显示全 9 + 加号', (tester) async {
    await pump(tester, count: 9, maxDigits: 1);
    expect(find.text('9'), findsOneWidget);

    await pump(tester, count: 10, maxDigits: 1);
    expect(find.text('9+'), findsOneWidget);

    await pump(tester, count: 999, maxDigits: 3);
    expect(find.text('999'), findsOneWidget);

    await pump(tester, count: 1000, maxDigits: 3);
    expect(find.text('999+'), findsOneWidget);

    await pump(tester, count: 10000);
    expect(find.text('9999+'), findsOneWidget);
  });

  testWidgets('0 不画角标；数字颜色默认跟随 IconTheme，可显式覆盖', (tester) async {
    await pump(tester, count: 0);
    expect(find.byType(Text), findsNothing);
    expect(maskOfIcon(), findsNothing);

    await pump(tester, count: 2, numberColor: const Color(0xFF123456));
    expect(
      tester.widget<Text>(find.text('2')).style!.color,
      const Color(0xFF123456),
    );

    await pump(tester, count: 2);
    final iconElement = tester.element(find.byIcon(Icons.star_border));
    final expectedColor =
        IconTheme.of(iconElement).color ??
        Theme.of(iconElement).iconTheme.color ??
        const Color(0xFF000000);
    expect(tester.widget<Text>(find.text('2')).style!.color, expectedColor);
  });

  testWidgets('数字描边宽度进入字形挖洞的描边画笔', (tester) async {
    await pump(tester, count: 5, outlineWidth: 7.5);
    final mask = tester.widget<GlyphNotchMask>(maskOfIcon());
    expect(mask.fillPainter.plainText, '5');
    expect(mask.strokePainter.plainText, '5');
    final span = mask.strokePainter.text as TextSpan;
    final paint = span.style!.foreground!;
    expect(paint.style, PaintingStyle.stroke);
    expect(paint.strokeWidth, closeTo(7.5, 0.001));
  });

  testWidgets('数字字号可调', (tester) async {
    await pump(tester, count: 5, fontSize: 12);
    expect(tester.widget<Text>(find.text('5')).style!.fontSize, 12);
  });
}
