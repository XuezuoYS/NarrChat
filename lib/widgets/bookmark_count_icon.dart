import 'package:flutter/material.dart';

import 'corner_count_icon.dart';

/// 顶栏书签图标 + 右下角数量角标。
///
/// 通用能力（字形缺口、单字居中锚点、偏移 / 位数 / 描边宽度等）都在
/// [CornerCountIcon]；这里只固定书签专用图标与默认外观。
class BookmarkCountIcon extends StatelessWidget {
  const BookmarkCountIcon({super.key, required this.count});

  /// 当前书签数量；`0` 时不画角标。
  final int count;

  @override
  Widget build(BuildContext context) {
    return CornerCountIcon(
      icon: const Icon(Icons.bookmark_border),
      count: count,
    );
  }
}
