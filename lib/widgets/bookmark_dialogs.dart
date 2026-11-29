import 'package:flutter/material.dart';

import '../models/bookmark.dart';
import '../services/bookmark_jump.dart';
import '../utils/focus_utils.dart';
import 'markdown_editing_controller.dart';

/// 添加 / 编辑书签描述的对话框；返回用户输入的原始文本，取消返回 null。
///
/// 描述可以留空（只有收藏没有备注）；输入框走 Markdown 高亮控制器，
/// 与全应用的多行输入框保持一致。
Future<String?> showBookmarkDescriptionDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '写一句书签描述（可留空）',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) =>
        _BookmarkDescriptionDialog(title: title, initial: initial, hint: hint),
  );
}

/// 描述输入框的本体：控制器由本 State 持有、本 State 释放。
///
/// 不能在 `showDialog` 的 Future 完成后再手动 dispose：路由的退场动画还在
/// 播放，输入框仍挂在树上，提前释放会触发「controller used after disposed」。
class _BookmarkDescriptionDialog extends StatefulWidget {
  const _BookmarkDescriptionDialog({
    required this.title,
    required this.initial,
    required this.hint,
  });

  final String title;
  final String initial;
  final String hint;

  @override
  State<_BookmarkDescriptionDialog> createState() =>
      _BookmarkDescriptionDialogState();
}

class _BookmarkDescriptionDialogState
    extends State<_BookmarkDescriptionDialog> {
  late final MarkdownEditingController _controller = MarkdownEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        child: TextField(
          controller: _controller,
          onTapOutside: unfocusOnTapOutside,
          maxLines: null,
          minLines: 3,
          maxLength: Bookmark.maxDescriptionLength,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          style: const TextStyle(fontSize: 13, height: 1.5),
          decoration: InputDecoration(
            hintText: widget.hint,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 「跳转并激活书签」确认框。
///
/// 逐条列出激活会改动的轮（当前第 x 代 → 书签第 y 代），跨分支时说明要切到
/// 哪个分支；返回是否确认。
Future<bool> showBookmarkActivationDialog(
  BuildContext context,
  BookmarkJumpCheck check,
) async {
  final changes = check.changes;
  final lines = <String>[
    if (check.roundIndex != null && check.targetSerial != null)
      '书签对应第 ${check.roundIndex} 轮第 ${check.targetSerial} 代，当前未被激活。'
    else
      '书签对应的一代当前未被激活。',
    if (changes.isNotEmpty) ...[
      '激活会改动以下轮次当前选中的代：',
      for (final change in changes)
        '· 第 ${change.roundIndex} 轮：当前为第 ${change.currentSerial} 代，'
            '书签为第 ${change.targetSerial} 代',
    ],
    if (check.branchWillSwitch)
      '书签位于分支「${check.targetBranchName}」，当前分支为'
          '「${check.currentBranchName}」，跳转时会一并切换分支。',
    if (changes.isEmpty && check.branchWillSwitch) '这一代在目标分支内已是激活状态，跳转只会切换分支。',
    '激活只改变“当前选中的代”，不会删除或改写任何内容。',
    '是否跳转并激活书签对应代？',
  ];
  final actionLabel = changes.isNotEmpty
      ? '激活并跳转'
      : (check.branchWillSwitch ? '切换分支并跳转' : '跳转');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('跳转并激活书签'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    line,
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// 「书签对应的行不存在 / 路径已断开」提示；返回是否点「删除书签」。
///
/// 两种情况共用同一个对话框，只换标题下的说明文案：
/// - 行真的不在了（删轮 / 删代 / 删分支）；
/// - 行还在但祖先路径断了，激活也回不去。
Future<bool> showBookmarkMissingDialog(
  BuildContext context, {
  required String message,
}) async {
  final remove = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('无法跳转'),
      content: Text(message, style: const TextStyle(height: 1.5)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          child: const Text('删除书签'),
        ),
      ],
    ),
  );
  return remove ?? false;
}

/// 删除书签二次确认。
Future<bool> showDeleteBookmarkConfirmDialog(
  BuildContext context, {
  String description = '',
}) async {
  final preview = description.trim();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('删除书签'),
      content: Text(
        preview.isEmpty
            ? '删除后不可恢复，确定删除这条书签吗？'
            : '删除后不可恢复，确定删除这条书签吗？\n\n「$preview」',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
