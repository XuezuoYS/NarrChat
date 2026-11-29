import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 通用「图标 + 右下角数字角标」组件。
///
/// 数字不是贴上去的另一个圆点：图标先被**数字自身的字形轮廓**挖穿（笔画 +
/// 一圈可调的细描边），缺口真正透明、透出图标背后的底色；数字默认再用与
/// 图标相同的颜色填进去，边缘紧贴缺口，不会出现椭圆形的“包边”。
///
/// 定位以**单个数字**为准：单字中心放在图标右下角向内 [leftOffset] /
/// [upOffset] 的位置；多位数保持同一个右边界，向左伸展。
///
/// 实现上没有解析字体路径，也没有每帧做路径布尔运算：用 [saveLayer] 把图标
/// 单独画进一层，再以 [BlendMode.dstOut] 把数字的字形（填充 + 细描边）擦掉，
/// 最后把数字正常画在缺口里。开销只是一块小图层 + 两次文字绘制。
///
/// 刻意不用 Material 的 [Badge]：默认 Badge 是「通知」的用法（右上角红点），
/// 容易被误读成未读消息。
class CornerCountIcon extends StatelessWidget {
  const CornerCountIcon({
    super.key,
    required this.icon,
    required this.count,
    this.iconSize = defaultIconSize,
    this.leftOffset = defaultLeftOffset,
    this.upOffset = defaultUpOffset,
    this.maxDigits = defaultMaxDigits,
    this.outlineWidth = defaultOutlineWidth,
    this.fontSize = defaultFontSize,
    this.numberColor,
  }) : assert(iconSize > 0),
       assert(leftOffset >= 0),
       assert(upOffset >= 0),
       assert(maxDigits >= 1),
       assert(outlineWidth >= 0),
       assert(fontSize > 0);

  /// 默认图标边长（与顶栏其它图标一致）。
  static const double defaultIconSize = 24;

  /// 默认单字中心相对图标右下角向左的偏移。
  static const double defaultLeftOffset = 6;

  /// 默认单字中心相对图标右下角向上的偏移。
  static const double defaultUpOffset = 3;

  /// 默认最大位数：4 位，超过显示 `9999+`。
  static const int defaultMaxDigits = 4;

  /// 默认数字字形外圈透明描边宽度。
  static const double defaultOutlineWidth = 5.2;

  /// 默认数字字号。
  static const double defaultFontSize = 9.5;

  /// 图标组件；通常是 [Icon]（建议不自带 size / color，让组件统一）。
  ///
  /// 组件会给它一个 [iconSize] 的方框；自定义图标不要超过这个尺寸。
  final Widget icon;

  /// 要显示的数字；`0` = 不显示角标。
  final int count;

  /// 图标边长；也是缺口定位的参考尺寸。
  final double iconSize;

  /// 单个数字的中心相对图标**右下角**向左的偏移（逻辑像素）。
  ///
  /// 多位数以同一个右边界为基准向左伸展，不会向右溢出。
  final double leftOffset;

  /// 单个数字的中心相对图标**右下角**向上的偏移（逻辑像素）。
  final double upOffset;

  /// 数字最大位数：超出时显示「全 9 + 加号」，例如 4 → `9999+`。
  final int maxDigits;

  /// 数字字形外圈透明描边的宽度（逻辑像素）；越小越贴合字形。
  final double outlineWidth;

  /// 数字字号。
  final double fontSize;

  /// 数字颜色；`null` = 跟随当前 [IconTheme]，默认与图标同色。
  ///
  /// 若图标自带与 IconTheme 不同的颜色，需要在这里一并指定。
  final Color? numberColor;

  @override
  Widget build(BuildContext context) {
    // 与 Icon 组件同一套取色逻辑：数字与描边默认保持同色。
    final iconTheme = IconTheme.of(context);
    final color =
        numberColor ??
        iconTheme.color ??
        Theme.of(context).iconTheme.color ??
        const Color(0xFF000000);
    final boxSize = iconSize + 4;
    final iconOffset = (boxSize - iconSize) / 2;
    final iconBox = IconTheme.merge(
      data: IconThemeData(size: iconSize),
      child: SizedBox.square(
        dimension: iconSize,
        child: Center(child: icon),
      ),
    );

    if (count <= 0) {
      return SizedBox(
        width: boxSize,
        height: boxSize,
        child: Padding(padding: EdgeInsets.all(iconOffset), child: iconBox),
      );
    }

    final ambient = DefaultTextStyle.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final locale = ambient.style.locale ?? Localizations.maybeLocaleOf(context);
    final label = _labelFor(count, maxDigits);

    // 只取与字形排版有关的字段：可见数字与挖洞字形必须逐像素对齐。
    final numberFont = TextStyle(
      inherit: false,
      fontFamily: ambient.style.fontFamily,
      fontFamilyFallback: ambient.style.fontFamilyFallback,
      fontVariations: ambient.style.fontVariations,
      fontSize: fontSize,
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

    // 可见数字只用来量尺寸；真正的绘制交给下方的 Text。
    final visibleStyle = numberFont.copyWith(color: color);
    final visiblePainter = layout(label, visibleStyle);
    // 单字参考尺寸：锚点按“一个数字”居中定位，多位数以右边为基准向左伸展。
    final singlePainter = layout('0', visibleStyle);
    final anchorX = iconOffset + iconSize - leftOffset;
    final anchorY = iconOffset + iconSize - upOffset;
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
          ..strokeWidth = textScaler.scale(outlineWidth)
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
            child: GlyphNotchMask(
              fillPainter: fillMask,
              strokePainter: strokeMask,
              numberOffset: numberRect.topLeft,
              child: Padding(
                padding: EdgeInsets.all(iconOffset),
                child: iconBox,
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

  /// 按最大位数生成展示文本：超过上限时收敛为「全 9 + 加号」。
  ///
  /// 用字符串长度判断而不是数值比较，位数很大时也不会整数溢出。
  static String _labelFor(int count, int maxDigits) {
    final raw = '$count';
    if (raw.length <= maxDigits) return raw;
    return '${List.filled(maxDigits, '9').join()}+';
  }
}

/// 在子组件上按数字字形挖出透明缺口（[CornerCountIcon] 的底层件）。
///
/// 只做一件事：把子组件单独画进一层，再用 [BlendMode.dstOut] 画数字的
/// 填充与描边，把对应位置擦掉；最后恢复图层。
class GlyphNotchMask extends SingleChildRenderObjectWidget {
  const GlyphNotchMask({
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
    return _RenderGlyphNotchMask(
      fillPainter: fillPainter,
      strokePainter: strokePainter,
      numberOffset: numberOffset,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    // ignore: library_private_types_in_public_api
    covariant _RenderGlyphNotchMask renderObject,
  ) {
    renderObject
      ..fillPainter = fillPainter
      ..strokePainter = strokePainter
      ..numberOffset = numberOffset
      ..markNeedsPaint();
  }
}

class _RenderGlyphNotchMask extends RenderProxyBox {
  _RenderGlyphNotchMask({
    required this.fillPainter,
    required this.strokePainter,
    required this.numberOffset,
  });

  TextPainter fillPainter;
  TextPainter strokePainter;
  Offset numberOffset;

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    // 单独一层：dstOut 只擦除这一层里的子组件，不会伤到背后的底色。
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
