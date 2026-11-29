import 'package:flutter/material.dart';

/// 统计弹卡（「正文字数统计」/「Token 用量」）的统一外框。
///
/// 两张卡上下叠放在同一个弹层里，外观口径必须一致：同宽、同圆角、同浮起、
/// 同样留白——否则叠在一起会像两张凑出来的卡。宽度在启用子模型时更宽一点
/// （Token 卡要放下三组统计的三列），正文字数卡跟随同宽，叠起来左右才对得齐。
///
/// 卡片内容本身不管宽度：竖排 `Column` + 撑满的 `Row` 会自然填满这里给的
/// 最大宽度，两张卡于是同宽。
class UsageCardFrame extends StatelessWidget {
  const UsageCardFrame({super.key, required this.wide, required this.child});

  /// 是否为「启用子模型」的宽版（[wideWidth]；否则 [narrowWidth]）。
  final bool wide;

  /// 卡片内容（调用方按竖排 `Column` 组织好）。
  final Widget child;

  /// 窄版宽度（普通轮次）。
  static const double narrowWidth = 300;

  /// 宽版宽度（启用子模型，Token 卡要放三组统计）。
  static const double wideWidth = 340;

  /// 卡片左右 / 上下内边距。
  static const EdgeInsets padding = EdgeInsets.symmetric(
    horizontal: 14,
    vertical: 12,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 6,
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: wide ? wideWidth : narrowWidth),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
