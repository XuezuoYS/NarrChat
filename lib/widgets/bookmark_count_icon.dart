import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 顶栏书签图标 + 右下角数量角标。
///
/// 设计要点：
/// - 图标本身是 24dp，与顶栏其它图标同尺寸；
/// - 数量不是「贴上去的另一个圆点」：图标先用 [ClipPath] 在右下角**裁掉**
///   一块圆角缺口（真正透明，透出顶栏底色），数字再填进这个缺口；
/// - 数字颜色取当前 [IconTheme] 的颜色，与书签描边完全一致，看起来像图标
///   自己长出的计数；
/// - 0 不显示；最多 4 位数，超过 9999 收敛为 `9999+`。
///
/// 刻意不用 Material 的 [Badge]：默认 Badge 是「通知」的用法（右上角红点），
/// 放在书签上容易被误读成未读消息。
class BookmarkCountIcon extends StatelessWidget {
  const BookmarkCountIcon({super.key, required this.count});

  /// 当前书签数量；`0` 时不画角标。
  final int count;

  /// 与顶栏其它图标保持一致的图标边长。
  static const double iconSize = 24;

  /// 数字最大显示位数（超过显示 `9999+`）。
  static const int maxDisplayCount = 9999;

  /// 数字字号。
  static const double _fontSize = 9.5;

  @override
  Widget build(BuildContext context) {
    // 与 Icon 组件同一套取色逻辑：数字与描边保持同色。
    final iconTheme = IconTheme.of(context);
    final color =
        iconTheme.color ??
        Theme.of(context).iconTheme.color ??
        const Color(0xFF000000);
    final textStyle = TextStyle(
      fontSize: _fontSize,
      height: 1,
      fontWeight: FontWeight.w700,
      color: color,
    );

    final hasCount = count > 0;
    final label = count > maxDisplayCount ? '$maxDisplayCount+' : '$count';

    // 缺口比数字本身略大一圈，并用同一个 TextScaler 测量（全局字体缩放下
    // 数字变大，缺口也会跟着变大，不会反过来盖住图标）。
    final textPainter = TextPainter(
      text: TextSpan(text: label, style: textStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final notchWidth = math.max(textPainter.width + 3, 11.5);
    final notchHeight = math.max(textPainter.height + 2, 11.5);

    const boxSize = iconSize + 4;
    const iconOffset = (boxSize - iconSize) / 2;
    // 缺口贴在 28dp 盒子的右下角：数字像角标一样贴着图标右下缘，
    // 图标只在角上被“咬掉”一小块，右上与左侧笔画保持完整。
    final notch = Rect.fromLTWH(
      boxSize - notchWidth,
      boxSize - notchHeight,
      notchWidth,
      notchHeight,
    );

    return SizedBox(
      width: boxSize,
      height: boxSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: iconOffset,
            top: iconOffset,
            width: iconSize,
            height: iconSize,
            child: hasCount
                ? ClipPath(
                    clipper: _BookmarkNotchClipper(
                      // 换算到图标自身的 24dp 坐标系。
                      notch: notch.shift(
                        const Offset(-iconOffset, -iconOffset),
                      ),
                    ),
                    child: Icon(
                      Icons.bookmark_border,
                      size: iconSize,
                      color: color,
                    ),
                  )
                : Icon(Icons.bookmark_border, size: iconSize, color: color),
          ),
          if (hasCount)
            Positioned(
              right: 0,
              bottom: 0,
              width: notchWidth,
              height: notchHeight,
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: textStyle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 把图标右下角裁掉一块圆角缺口（透明）。
class _BookmarkNotchClipper extends CustomClipper<Path> {
  const _BookmarkNotchClipper({required this.notch});

  /// 缺口矩形（图标自身坐标系）。
  final Rect notch;

  @override
  Path getClip(Size size) {
    final outer = Path()..addRect(Offset.zero & size);
    final hole = Path()
      ..addRRect(
        RRect.fromRectAndRadius(notch, Radius.circular(notch.height / 2)),
      );
    return Path.combine(PathOperation.difference, outer, hole);
  }

  @override
  bool shouldReclip(_BookmarkNotchClipper oldClipper) =>
      oldClipper.notch != notch;
}
