import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 顶栏书签图标 + 右下角数量角标。
///
/// 设计要点：
/// - 图标本身是 24dp，与顶栏其它图标同尺寸；
/// - 数量不是「贴上去的另一个圆点」：图标先被**数字自身的字形轮廓**挖穿
///   （数字笔画 + 一圈很窄的描边），缺口真正透明、透出顶栏底色；数字再以
///   与图标相同的颜色填进去，边缘紧贴缺口，不会出现椭圆形的“包边”；
/// - 0 不显示；最多 4 位数，超过 9999 收敛为 `9999+`。
///
/// 实现上没有解析字体路径，也没有每帧做路径布尔运算：用 [saveLayer] 把图标
/// 单独画进一层，再以 [BlendMode.dstOut] 把数字的字形（填充 + 细描边）擦掉，
/// 最后把数字正常画在缺口里。开销只是一块 28dp 的小图层 + 两次文字绘制，
/// 对顶栏图标可以忽略。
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

  /// 数字字形外圈的透明描边宽度（越小越贴合字形）。
  static const double _outlineWidth = 2.2;

  /// 单个数字的锚点（相对图标盒子，0~1）：
  /// 落在书签右/下描边的交汇处，数字才会压在图标上、缺口才会把描边咬断。
  /// 多位数以这个单字锚点为基准向左伸展（右边固定）。
  static const double _anchorXFactor = 0.75;
  static const double _anchorYFactor = 0.875;

  @override
  Widget build(BuildContext context) {
    // 与 Icon 组件同一套取色逻辑：数字与描边保持同色。
    final iconTheme = IconTheme.of(context);
    final color =
        iconTheme.color ??
        Theme.of(context).iconTheme.color ??
        const Color(0xFF000000);
    const boxSize = iconSize + 4;
    const iconOffset = (boxSize - iconSize) / 2;

    if (count <= 0) {
      return SizedBox(
        width: boxSize,
        height: boxSize,
        child: Padding(
          padding: const EdgeInsets.all(iconOffset),
          child: Icon(Icons.bookmark_border, size: iconSize, color: color),
        ),
      );
    }

    final ambient = DefaultTextStyle.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final locale = ambient.style.locale ?? Localizations.maybeLocaleOf(context);
    final label = count > maxDisplayCount ? '$maxDisplayCount+' : '$count';

    // 只取与字形排版有关的字段：可见数字与挖洞字形必须逐像素对齐。
    final numberFont = TextStyle(
      inherit: false,
      fontFamily: ambient.style.fontFamily,
      fontFamilyFallback: ambient.style.fontFamilyFallback,
      fontVariations: ambient.style.fontVariations,
      fontSize: _fontSize,
      height: 1,
      fontWeight: FontWeight.w700,
      fontStyle: ambient.style.fontStyle,
      letterSpacing: ambient.style.letterSpacing,
      wordSpacing: ambient.style.wordSpacing,
      textBaseline: ambient.style.textBaseline,
      leadingDistribution: ambient.style.leadingDistribution,
      locale: locale,
    );

    TextPainter layout(String text, TextStyle style) => TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
      maxLines: 1,
    )..layout();

    // 可见数字：只用来量尺寸，真正的绘制交给下方的 Text。
    final visibleStyle = numberFont.copyWith(color: color);
    final visiblePainter = layout(label, visibleStyle);
    // 单字参考尺寸：锚点按“一个数字”居中定位，多位数以右边为基准向左伸展。
    final singlePainter = layout('0', visibleStyle);
    final anchorX = iconOffset + iconSize * _anchorXFactor;
    final anchorY = iconOffset + iconSize * _anchorYFactor;
    final right = anchorX + singlePainter.width / 2;
    final bottom = anchorY + singlePainter.height / 2;
    final numberRect = Rect.fromLTRB(
      right - visiblePainter.width,
      bottom - visiblePainter.height,
      right,
      bottom,
    );

    // 字形填充 + 一圈细描边：合起来就是“数字轮廓形”的透明缺口。
    final fillMask = layout(
      label,
      numberFont.copyWith(foreground: Paint()..blendMode = BlendMode.dstOut),
    );
    final strokeMask = layout(
      label,
      numberFont.copyWith(
        foreground: Paint()
          ..blendMode = BlendMode.dstOut
          ..style = PaintingStyle.stroke
          ..strokeWidth = textScaler.scale(_outlineWidth)
          ..strokeJoin = StrokeJoin.round,
      ),
    );

    return SizedBox(
      width: boxSize,
      height: boxSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: BookmarkNotchMask(
              fillPainter: fillMask,
              strokePainter: strokeMask,
              numberOffset: numberRect.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(iconOffset),
                child: Icon(
                  Icons.bookmark_border,
                  size: iconSize,
                  color: color,
                ),
              ),
            ),
          ),
          Positioned.fromRect(
            rect: numberRect,
            // `numberFont.inherit = false`：Text 用它原样排版，与挖洞字形
            // 使用完全相同的字体字段，保证逐像素对齐。
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: visibleStyle,
            ),
          ),
        ],
      ),
    );
  }
}

/// 在子组件（书签图标）上，按数字字形挖出透明缺口。
///
/// 只做一件事：把子组件单独画进一层，再用 [BlendMode.dstOut] 画数字的
/// 填充与描边，把图标对应位置擦掉；最后恢复图层。
class BookmarkNotchMask extends SingleChildRenderObjectWidget {
  const BookmarkNotchMask({
    super.key,
    required this.fillPainter,
    required this.strokePainter,
    required this.numberOffset,
    required super.child,
  });

  /// 数字字形的填充（擦出笔画本身）。
  final TextPainter fillPainter;

  /// 数字字形的细描边（擦出字形周围一圈，形成贴合轮廓的透明边）。
  final TextPainter strokePainter;

  /// 数字在子组件坐标系里的左上角。
  final Offset numberOffset;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderBookmarkNotchMask(
      fillPainter: fillPainter,
      strokePainter: strokePainter,
      numberOffset: numberOffset,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    // ignore: library_private_types_in_public_api
    covariant _RenderBookmarkNotchMask renderObject,
  ) {
    renderObject
      ..fillPainter = fillPainter
      ..strokePainter = strokePainter
      ..numberOffset = numberOffset
      ..markNeedsPaint();
  }
}

class _RenderBookmarkNotchMask extends RenderProxyBox {
  _RenderBookmarkNotchMask({
    required this.fillPainter,
    required this.strokePainter,
    required this.numberOffset,
  });

  /// 数字字形的填充（擦出笔画本身）。
  TextPainter fillPainter;

  /// 数字字形的细描边（擦出字形周围一圈，形成贴合轮廓的透明边）。
  TextPainter strokePainter;

  /// 数字在子组件坐标系里的左上角。
  Offset numberOffset;

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    // 单独一层：dstOut 只擦除这一层里的图标，不会伤到顶栏底色。
    canvas.saveLayer(offset & size, Paint());
    super.paint(context, offset);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    fillPainter.paint(canvas, numberOffset);
    strokePainter.paint(canvas, numberOffset);
    canvas.restore();
    canvas.restore();
  }
}
