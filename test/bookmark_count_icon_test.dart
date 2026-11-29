import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/bookmark_count_icon.dart';

/// 顶栏书签图标：图标尺寸与其它顶栏图标一致；数量角标在右下角，用**透明缺口**
/// 裁进图标，数字与描边同色；最多 4 位数。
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

  Finder clipOfIcon() => find.descendant(
    of: find.byType(BookmarkCountIcon),
    matching: find.byType(ClipPath),
  );

  testWidgets('图标 24dp，与顶栏其它图标同尺寸', (tester) async {
    await pump(tester, 0);
    expect(tester.getSize(find.byType(Icon)), const Size(24, 24));
  });

  testWidgets('数字在右下：透明缺口裁进图标，数字与图标同色', (tester) async {
    await pump(tester, 3);

    final icon = find.byType(Icon);
    final iconCenter = tester.getCenter(icon);
    final badgeCenter = tester.getCenter(find.text('3'));
    expect(badgeCenter.dx, greaterThan(iconCenter.dx), reason: '数字在图标右侧');
    expect(badgeCenter.dy, greaterThan(iconCenter.dy), reason: '数字在图标下方');

    // 数字与描边同色，且没有任何“底色块”垫在数字下面。
    final iconColor = tester.widget<Icon>(icon).color;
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

    // 缺口真的裁在图标右下角：左上仍在，右下已被挖空。
    final clipper = tester.widget<ClipPath>(clipOfIcon()).clipper!;
    final path = clipper.getClip(const Size(24, 24));
    expect(path.contains(const Offset(4, 4)), isTrue);
    expect(
      path.contains(const Offset(20, 20)),
      isFalse,
      reason: '数字所在区域必须从图标里裁掉',
    );
  });

  testWidgets('0 不画角标；最多 4 位数，超过 9999 显示 9999+', (tester) async {
    await pump(tester, 0);
    expect(find.byType(Text), findsNothing);
    expect(clipOfIcon(), findsNothing, reason: '没有数量就不该挖缺口');

    await pump(tester, 9999);
    expect(find.text('9999'), findsOneWidget);

    await pump(tester, 10000);
    expect(find.text('9999+'), findsOneWidget);
  });
}
