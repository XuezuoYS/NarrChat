import 'package:flutter/material.dart';

import '../models/round.dart';
import 'body_char_stats_card.dart';
import 'markdown_preview.dart';
import 'token_usage_bubble.dart';

/// 两张弹卡之间的间距：卡片各自独立，靠这段空隙读成「两张卡」。
const double _kCardGap = 8;

/// 在 [context]（Token 栏）旁弹出本轮统计弹卡组：
/// 上面是「正文字数统计」，下面是「Token 用量」。
///
/// - 正文字数卡每次打开都按当时的正文现算，**不入库**（见 [BodyCharStatsCard]）；
/// - 两张卡共用一个 [SelectableTextArea]：跨卡连续选中、共用同一条复制工具条；
/// - 点击**卡外**任意位置即关闭（透明遮罩拦截，与 Flutter 下拉菜单同机制）；
///   卡内留白与两卡之间的缝隙不算卡外，点了不会关；
/// - 弹卡组优先贴在 Token 栏**上方**，空间不足时翻到下方，并收拢在视口内。
Future<void> showRoundUsagePopup(BuildContext context, {required Round round}) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return Future.value();
  // Overlay 坐标系（= 弹卡的摆放坐标系）里的 Token 栏矩形。
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  return Navigator.of(context)
      .push(_RoundUsagePopupRoute(round: round, anchor: anchor));
}

/// 悬浮弹层路由：透明遮罩（点击外部关闭）+ 按 [anchor] 贴边摆放。
class _RoundUsagePopupRoute extends PopupRoute<void> {
  final Round round;
  final Rect anchor;

  _RoundUsagePopupRoute({required this.round, required this.anchor});

  @override
  Color get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => '关闭本轮统计卡';

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return CustomSingleChildLayout(
      delegate: _UsagePopupLayout(anchor: anchor),
      // 弹卡内部（卡片留白、两张卡之间的缝隙）也要参与命中测试：否则那几处
      // 会「点穿」到遮罩上，弹层当场关掉——可它们看起来明明还在卡里。
      // Listener 只收命中、不进手势竞技场，不影响卡内的选中 / 复制交互。
      child: Listener(
        behavior: HitTestBehavior.opaque,
        child: SelectableTextArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            // 两张卡由各自的 [UsageCardFrame] 定宽，这里只负责上下叠放、左对齐。
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BodyCharStatsCard(round: round),
              const SizedBox(height: _kCardGap),
              TokenUsageBubble(round: round),
            ],
          ),
        ),
      ),
    );
  }
}

/// 弹卡组摆放：优先贴在 Token 栏上方左对齐，空间不足时翻到下方，
/// 最后把水平方向收拢进视口（避免贴边时被裁掉）。
class _UsagePopupLayout extends SingleChildLayoutDelegate {
  /// 弹卡组与 Token 栏之间的间距。
  static const double _gap = 6;

  /// 与视口边缘的安全距离。
  static const double _margin = 8;

  final Rect anchor;

  const _UsagePopupLayout({required this.anchor});

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = size.width - childSize.width - _margin;
    final left = anchor.left.clamp(
      _margin,
      maxLeft < _margin ? _margin : maxLeft,
    );
    final above = anchor.top - _gap - childSize.height;
    if (above >= _margin) return Offset(left, above);
    final below = anchor.bottom + _gap;
    if (below + childSize.height + _margin <= size.height) {
      return Offset(left, below);
    }
    return Offset(left, _margin);
  }

  @override
  bool shouldRelayout(_UsagePopupLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}
