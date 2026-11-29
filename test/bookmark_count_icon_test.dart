import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/bookmark_count_icon.dart';
import 'package:narrchat/widgets/corner_count_icon.dart';

/// 顶栏书签图标：图标尺寸与其它顶栏图标一致；数字角标在右下角，用**数字字形
/// 轮廓**把图标挖穿（不是椭圆包边），数字与描边同色；最多 4 位数。
void main() {
  Future<void> pump(WidgetTester tester, int count) {
    return tester.pumpWidget(
      MaterialApp(
        theme: NarrChatTheme.light,
        home: Scaffold(
          body: Center(child: BookmarkCountIcon(count: count)),
        ),
      ),
    );
  }

  Finder maskOfIcon() => find.descendant(
    of: find.byType(BookmarkCountIcon),
    matching: find.byType(GlyphNotchMask),
  );

  testWidgets('图标 24dp，与顶栏其它图标同尺寸', (tester) async {
    await pump(tester, 0);
    expect(tester.getSize(find.byType(Icon)), const Size(24, 24));
  });

  testWidgets('数字在右下：字形缺口与数字严格对齐，数字与图标同色', (tester) async {
    await pump(tester, 3);

    final icon = find.byType(Icon);
    final iconCenter = tester.getCenter(icon);
    final iconRect = tester.getRect(icon);
    final badgeCenter = tester.getCenter(find.text('3'));
    expect(badgeCenter.dx, greaterThan(iconCenter.dx), reason: '数字在图标右侧');
    expect(badgeCenter.dy, greaterThan(iconCenter.dy), reason: '数字在图标下方');
    // 单字锚点居中在书签右下描边上（数字不再挂在图标右缘之外）。
    expect(badgeCenter.dx, closeTo(iconRect.left + iconRect.width * 0.75, 1.0));
    expect(
      badgeCenter.dy,
      closeTo(iconRect.top + iconRect.height * 0.875, 1.0),
    );

    // 数字与描边同色，且没有任何“底色块”垫在数字下面。
    final iconColor = IconTheme.of(tester.element(icon)).color;
    final text = tester.widget<Text>(find.text('3'));
    expect(text.style!.color, iconColor);
    expect(
      find.descendant(
        of: find.byType(BookmarkCountIcon),
        matching: find.byType(Container),
      ),
      findsNothing,
      reason: '缺口必须是透明的，不能再用有色圆遮罩',
    );

    // 缺口用数字字形挖洞，且挖洞位置与可见数字的左上角严格重合。
    final mask = tester.widget<GlyphNotchMask>(maskOfIcon());
    expect(mask.fillPainter.plainText, '3');
    expect(mask.strokePainter.plainText, '3');
    final maskOrigin = tester.getTopLeft(maskOfIcon());
    final textOrigin = tester.getTopLeft(find.text('3'));
    expect(textOrigin.dx, closeTo(maskOrigin.dx + mask.numberOffset.dx, 0.1));
    expect(textOrigin.dy, closeTo(maskOrigin.dy + mask.numberOffset.dy, 0.1));
  });

  testWidgets('0 不画角标；最多 4 位数，超过 9999 显示 9999+', (tester) async {
    await pump(tester, 0);
    expect(find.byType(Text), findsNothing);
    expect(maskOfIcon(), findsNothing, reason: '没有数量就不该挖缺口');

    await pump(tester, 9999);
    expect(find.text('9999'), findsOneWidget);
    expect(maskOfIcon(), findsOneWidget);

    await pump(tester, 10000);
    expect(find.text('9999+'), findsOneWidget);
  });
}
