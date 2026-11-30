import 'package:flutter/material.dart';

import 'git_branch_icon.dart';

/// 顶栏分支入口：Git 图标 + 当前分支名。
///
/// 宽度由外层（统一顶栏的 `titleTrailing`）用 `ConstrainedBox` 给出上限：
/// - 上限足够放下图标 + 分支名前两个字：正常显示分支名，长名单行省略；
/// - 连两个字都放不开：收成只露图标的方形按钮，避免图标右边挂着一块
///   显示不出字的空白（旧形态里 `Flexible` 仍会占着那段宽度）。
///
/// 判定放在 [LayoutBuilder] 里：两种形态都按内容定宽，所以收起文字后按钮
/// 自己会变窄，把省下的宽度还给左侧书名。
class BranchEntryButton extends StatelessWidget {
  const BranchEntryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  /// 当前分支展示名（默认分支固定为「主线」）。
  final String label;

  /// 点击回调；null 表示禁用（如没有当前书）。
  final VoidCallback? onPressed;

  /// 正常形态至少能放下的字符数；少于它就直接只显示图标。
  ///
  /// 按 Unicode 字素簇计数（中文、表情、组合字符都按「所见一个」算）。
  static const int minLabelChars = 2;

  /// 图标边长（与 `TextButton.icon` 默认 iconSize 一致）。
  static const double iconSize = 18;

  /// 收起文字时的按钮视觉边长（会被平台视觉密度 / 命中区上下调整）。
  static const double compactSize = 40;

  /// 收起态图标的 key：测试用来确认走的是图标形态。
  static const Key compactIconKey = ValueKey('chat-branch-entry-compact-icon');

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_shouldCompact(context, constraints)) {
          return _buildCompact();
        }
        return _buildLabeled();
      },
    );
  }

  /// 文字形态：图标 + 单行省略的分支名。
  Widget _buildLabeled() {
    return TextButton.icon(
      onPressed: onPressed,
      icon: const GitBranchIcon(size: iconSize),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  /// 图标形态：方形按钮，完整分支名放在 Tooltip 里。
  Widget _buildCompact() {
    return Tooltip(
      message: label,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size.square(compactSize),
          padding: EdgeInsets.zero,
        ),
        child: const GitBranchIcon(size: iconSize, key: compactIconKey),
      ),
    );
  }

  /// 当前宽度下是否应该收起文字。
  ///
  /// 判定口径：**分支名前两个字**（短名则全名）必须完整放得下。长名还会被
  /// 省略号占掉一格，所以连「两个字 + …」都放不下时同样收起——否则文字形态
  /// 只能露出一个字 + 省略号，仍然等于「显示不出两个字」。
  bool _shouldCompact(BuildContext context, BoxConstraints constraints) {
    // 没有宽度上限（没有被标题行约束）时按内容自然展开。
    if (!constraints.hasBoundedWidth) return false;
    final characters = label.characters;
    if (characters.isEmpty) return true;

    final prefix = characters.take(minLabelChars);
    final sample = characters.length > minLabelChars ? '$prefix…' : '$prefix';
    final painter = TextPainter(
      text: TextSpan(text: sample, style: _labelStyle(context)),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      // 与 Text 一样带上当前 locale：中文 / 日文汉字可能落到不同的回退字体。
      locale: Localizations.maybeLocaleOf(context),
    )..layout();
    final requiredLabelWidth = painter.width;
    painter.dispose();

    final availableLabelWidth =
        constraints.maxWidth - _horizontalChrome(context);
    return availableLabelWidth < requiredLabelWidth;
  }

  /// 与 TextButton 实际渲染一致的标签样式。
  ///
  /// `ButtonStyleButton` 对 `textStyle` 是**整段取第一个非空**（不是逐字段
  /// 合并），所以先看主题的 `textButtonTheme`，没有才回落到默认的
  /// `labelLarge`。
  TextStyle _labelStyle(BuildContext context) {
    final theme = Theme.of(context);
    final themed = TextButtonTheme.of(context).style?.textStyle
        ?.resolve(const <WidgetState>{});
    return themed ?? theme.textTheme.labelLarge ?? const TextStyle();
  }

  /// 文字形态里除标签外的横向固定宽度：左右内边距 + 图标 + 图标/标签间距。
  ///
  /// 数值与 Flutter M3 `TextButton.icon` 的默认值一致，并且按同一套字号缩放
  /// 规则计算：
  /// - 内边距：1x 为 12 + 16，2x 及以上收为 4 + 4；
  /// - 间距：1x 为 8，2x 及以上为 4；
  /// - 图标固定 [iconSize]，不随字号缩放。
  ///
  /// 这些是 Flutter 内部常量，拿不到公开 API；如果将来升级 Flutter 后
  /// TextButton 的默认内边距 / 间距变了，这里要跟着改。
  double _horizontalChrome(BuildContext context) {
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final defaultFontSize = theme.textTheme.labelLarge?.fontSize ?? 14.0;

    final paddingScale = textScaler.scale(defaultFontSize) / 14.0;
    final double horizontalPadding;
    if (paddingScale <= 1) {
      horizontalPadding = 28.0;
    } else if (paddingScale >= 2) {
      horizontalPadding = 8.0;
    } else {
      horizontalPadding = 28.0 + (8.0 - 28.0) * (paddingScale - 1.0);
    }

    // 图标与标签的间距以默认 14 号字为准：1x = 8，2x 及以上 = 4。
    final gapScale = (textScaler.scale(14.0) / 14.0).clamp(1.0, 2.0).toDouble();
    final iconGap = 8.0 + (4.0 - 8.0) * (gapScale - 1.0);

    return iconSize + iconGap + horizontalPadding;
  }
}
