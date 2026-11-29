import 'package:flutter/material.dart';

import '../models/bookmark.dart';
import '../theme/app_theme.dart';
import '../utils/formats.dart';
import 'collapsible_content.dart';
import 'git_branch_icon.dart';
import 'markdown_preview.dart';

/// 书签页的一张卡片：轮次信息 + 描述 + 可展开正文 + 跳转 / 编辑 / 删除。
///
/// 只做展示与回调，弹框、写库都由页面负责；卡片自身只记“正文是否展开”。
/// 对应行已不存在时仍展示描述与三个操作（跳转会给出“行不存在”提示，
/// 描述仍可编辑，删除随时可做）。
class BookmarkCard extends StatefulWidget {
  const BookmarkCard({
    super.key,
    required this.entry,
    this.onJump,
    this.onEdit,
    this.onDelete,
  });

  final BookmarkEntry entry;
  final VoidCallback? onJump;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  State<BookmarkCard> createState() => _BookmarkCardState();
}

class _BookmarkCardState extends State<BookmarkCard> {
  /// 收起时展示的正文行数（书签页只做“预览”，完整正文留给展开 / 跳转）。
  static const int _collapsedLines = 2;

  final GlobalKey _contentKey = GlobalKey();

  bool _expanded = false;

  /// 正文是否超过折叠行数（由 [CollapsibleContent] 布局期实测后回调）。
  bool _overflowing = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.narrColors;
    final entry = widget.entry;
    final bodyStyle = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(fontSize: 13, height: 1.6, color: colors.textPrimary);
    final lineHeight = (bodyStyle?.fontSize ?? 13) * (bodyStyle?.height ?? 1.6);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildHeader(context, colors, entry),
          if (entry.description.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildDescription(context, colors, entry.description),
          ],
          const SizedBox(height: 10),
          if (!entry.exists)
            _buildMissing(context, colors)
          else if (entry.aiNarrative.trim().isEmpty)
            Text(
              '（这一代没有正文）',
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            )
          else ...[
            CollapsibleContent(
              key: _contentKey,
              collapsedLines: _collapsedLines,
              lineHeight: lineHeight,
              expanded: _expanded,
              onCollapsedChanged: (needed) {
                // 回调来自帧末；期间卡片可能已经卸载。
                if (!mounted || needed == _overflowing) return;
                setState(() => _overflowing = needed);
              },
              child: MarkdownPreview(
                data: entry.aiNarrative,
                plainTextWhenNotMarkdown: true,
                base: bodyStyle,
              ),
            ),
            if (_overflowing)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(_expanded ? '收起' : '展开全文'),
                ),
              ),
          ],
          const SizedBox(height: 4),
          Divider(height: 1, color: colors.divider),
          const SizedBox(height: 2),
          _buildActions(context, colors),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    NarrChatColors colors,
    BookmarkEntry entry,
  ) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (entry.exists) ...[
                _chip(
                  '第 ${entry.roundIndex} 轮',
                  colors: colors,
                  emphasized: true,
                ),
                _chip('第 ${entry.roundSerialNum ?? 1} 代', colors: colors),
              ] else
                _chip('行不存在', colors: colors, color: errorColor),
              _chip(
                entry.branchLabel,
                colors: colors,
                leading: GitBranchIcon(size: 11, color: colors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          Formats.formatDateTime(entry.bookmark.createdAt),
          style: TextStyle(fontSize: 11, color: colors.textSecondary),
        ),
      ],
    );
  }

  Widget _buildDescription(
    BuildContext context,
    NarrChatColors colors,
    String description,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.format_quote, size: 15, color: colors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              description,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMissing(BuildContext context, NarrChatColors colors) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, size: 16, color: errorColor),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '书签对应的行不存在。',
            style: TextStyle(fontSize: 12, color: errorColor),
          ),
        ),
      ],
    );
  }

  Widget _buildActions(BuildContext context, NarrChatColors colors) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Row(
      children: [
        TextButton.icon(
          onPressed: widget.onJump,
          icon: const Icon(Icons.shortcut, size: 16),
          label: const Text('跳转'),
        ),
        const SizedBox(width: 2),
        TextButton.icon(
          onPressed: widget.onEdit,
          icon: const Icon(Icons.edit_outlined, size: 16),
          label: const Text('编辑'),
        ),
        const Spacer(),
        TextButton.icon(
          onPressed: widget.onDelete,
          style: TextButton.styleFrom(foregroundColor: errorColor),
          icon: const Icon(Icons.delete_outline, size: 16),
          label: const Text('删除'),
        ),
      ],
    );
  }

  Widget _chip(
    String label, {
    required NarrChatColors colors,
    bool emphasized = false,
    Color? color,
    Widget? leading,
  }) {
    final foreground =
        color ?? (emphasized ? colors.textPrimary : colors.textSecondary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: emphasized
            ? colors.background
            : colors.background.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 4)],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
              color: foreground,
            ),
          ),
        ],
      ),
    );
  }
}
