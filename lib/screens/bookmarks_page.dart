import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/bookmark.dart';
import '../providers/bookmark_provider.dart';
import '../providers/round_provider.dart';
import '../services/bookmark_jump.dart';
import '../theme/app_theme.dart';
import '../widgets/app_empty_hint.dart';
import '../widgets/app_notice_overlay.dart';
import '../widgets/bookmark_card.dart';
import '../widgets/bookmark_dialogs.dart';
import '../widgets/island_bar.dart';
import '../widgets/load_error_hint.dart';
import '../widgets/narr_chat_app_bar.dart';

/// 书签页（二级页，从对话页顶栏进入）。
///
/// - 按轮次升序展示本书全部书签；轮次 / 代次 / 分支 / 创建时间 + 描述 + 正文；
/// - 三个操作：跳转（必要时弹激活确认）、编辑描述、删除；
/// - 跳转成功后用 `Navigator.pop(roundIndex)` 把落点交还对话页，由对话页统一
///   处理滚动定位（书签页不该自己持有聊天列表的几何状态）。
class BookmarksPage extends StatefulWidget {
  const BookmarksPage({super.key, required this.bookUuid, this.bookTitle = ''});

  final String bookUuid;

  /// 页头展示用；空串时只显示数量。
  final String bookTitle;

  /// 打开书签页；返回要跳转的轮号（null = 用户只是看了看 / 关闭了）。
  static Future<int?> open(
    BuildContext context, {
    required String bookUuid,
    String bookTitle = '',
  }) {
    return Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => BookmarksPage(bookUuid: bookUuid, bookTitle: bookTitle),
      ),
    );
  }

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  /// 跳转 / 激活进行中：禁用条目按钮，防连点。
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<BookmarkProvider>().loadEntries(widget.bookUuid));
    });
  }

  Future<void> _reload() async {
    final provider = context.read<BookmarkProvider>();
    await provider.loadEntries(widget.bookUuid);
    if (!mounted) return;
    if (provider.error != null) {
      context.notices.error('刷新书签失败：${provider.error}');
    }
  }

  /// 跳转：区分“已在链上 / 需要激活 / 行不存在 / 路径断开”。
  Future<void> _jump(BookmarkEntry entry) async {
    final rounds = context.read<RoundProvider>();
    if (rounds.loadedBookUuid != widget.bookUuid) {
      context.notices.warning('这本书的轮次还没加载完成，请稍后再试');
      return;
    }
    final check = rounds.bookmarkJumpCheck(entry.uuid);
    switch (check.kind) {
      case BookmarkJumpKind.missing:
        await _handleUnreachable(entry, '书签对应的行不存在。');
        return;
      case BookmarkJumpKind.unreachable:
        await _handleUnreachable(entry, '书签所在的上层轮次已被删除，无法激活这一代。');
        return;
      case BookmarkJumpKind.active:
        Navigator.of(context).pop(check.roundIndex);
        return;
      case BookmarkJumpKind.inactive:
        if (rounds.isSending) {
          context.notices.warning('正在生成中，暂不可激活书签');
          return;
        }
        final confirmed = await showBookmarkActivationDialog(context, check);
        if (!mounted || !confirmed) return;
        setState(() => _busy = true);
        final activated = await rounds.activateBookmarkGeneration(entry.uuid);
        if (!mounted) return;
        setState(() => _busy = false);
        if (!activated) {
          context.notices.warning(rounds.error ?? '激活书签失败');
          return;
        }
        context.notices.success(
          check.branchWillSwitch
              ? '已切换到分支「${check.targetBranchName}」并激活书签'
              : '已激活书签对应代',
        );
        Navigator.of(context).pop(check.roundIndex);
        return;
    }
  }

  /// 行不存在 / 路径断开：提示 + 可选删除书签。
  Future<void> _handleUnreachable(BookmarkEntry entry, String message) async {
    final remove = await showBookmarkMissingDialog(context, message: message);
    if (!mounted || !remove) return;
    // 弹框本身就是一次确认，不再叠第二道确认。
    await _delete(entry, askConfirm: false);
  }

  Future<void> _edit(BookmarkEntry entry) async {
    final roundLabel = entry.roundIndex == null
        ? ''
        : '（第 ${entry.roundIndex} 轮）';
    final text = await showBookmarkDescriptionDialog(
      context,
      title: '编辑书签$roundLabel',
      initial: entry.description,
    );
    if (!mounted || text == null) return;
    final provider = context.read<BookmarkProvider>();
    final result = await provider.save(
      bookUuid: widget.bookUuid,
      generationUuid: entry.uuid,
      description: text,
    );
    if (!mounted) return;
    if (!result.ok) {
      context.notices.error('书签保存失败：${result.error}');
      return;
    }
    context.notices.success('已更新书签');
  }

  Future<void> _delete(BookmarkEntry entry, {bool askConfirm = true}) async {
    if (askConfirm) {
      final confirmed = await showDeleteBookmarkConfirmDialog(
        context,
        description: entry.description,
      );
      if (!mounted || !confirmed) return;
    }
    final provider = context.read<BookmarkProvider>();
    final ok = await provider.remove(
      bookUuid: widget.bookUuid,
      generationUuid: entry.uuid,
    );
    if (!mounted) return;
    if (!ok) {
      context.notices.error('删除书签失败：${provider.error}');
      return;
    }
    context.notices.success('已删除书签');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.narrColors;
    return IslandAwareScaffold(
      backgroundColor: colors.surface,
      appBarBuilder: (context, extraRow) => NarrChatAppBar(
        extraRowHeight: extraRow,
        title: '书签',
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _busy ? null : _reload,
          ),
        ],
      ),
      body: Consumer<BookmarkProvider>(
        builder: (context, provider, _) {
          final notLoaded =
              provider.bookUuid != widget.bookUuid || !provider.entriesLoaded;
          if (notLoaded && provider.error == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final error = provider.error;
          if (error != null && provider.entries.isEmpty) {
            return LoadErrorHint(message: '读取书签失败：$error', onRetry: _reload);
          }
          final entries = provider.entries;
          if (entries.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: AppEmptyHint(
                  icon: Icons.bookmark_border,
                  text: '还没有书签。\n在 AI 回复上右键（或长按）→「添加书签」即可收藏。',
                ),
              ),
            );
          }
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                itemCount: entries.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _buildHeader(context, colors, entries.length);
                  }
                  final entry = entries[index - 1];
                  return BookmarkCard(
                    key: ValueKey('bookmark-card-${entry.uuid}'),
                    entry: entry,
                    onJump: _busy ? null : () => _jump(entry),
                    onEdit: _busy ? null : () => _edit(entry),
                    onDelete: _busy ? null : () => _delete(entry),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(BuildContext context, NarrChatColors colors, int count) {
    final title = widget.bookTitle.trim();
    final summary = title.isEmpty
        ? '共 $count 条书签 · 按轮次排序'
        : '《$title》 · 共 $count 条 · 按轮次排序';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(Icons.bookmark_outline, size: 18, color: colors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              summary,
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
