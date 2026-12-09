import 'dart:io' show Platform;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import '../../models/book_creation_image.dart';

/// Windows 桌面端的图片拖拽接收区（仅识图模型启用）。
///
/// 包在「一句话创建新书」输入表单外层：拖入文件时显示「松开以导入」提示，
/// 松手后把文件路径交给页面统一导入（与 + 号共用同一套校验 / 读取逻辑）。
/// 非 Windows（Android 只能点 + 号）或 [enabled] 为 false 时原样返回 [child]，
/// 连拖拽监听都不注册——从入口上关闭非识图模型的图片输入。
class BookCreationDropZone extends StatefulWidget {
  const BookCreationDropZone({
    super.key,
    required this.enabled,
    required this.onFilesDropped,
    required this.child,
  });

  /// 当前生成模型是否支持识图。
  final bool enabled;

  /// 过滤出普通文件后的回调（目录 / 空路径不传）。
  final ValueChanged<List<BookCreationImageSource>> onFilesDropped;

  final Widget child;

  @override
  State<BookCreationDropZone> createState() => _BookCreationDropZoneState();
}

class _BookCreationDropZoneState extends State<BookCreationDropZone> {
  bool _dragTargeted = false;

  bool get _active => widget.enabled && Platform.isWindows;

  void _onDragEntered() {
    if (!_active || _dragTargeted) return;
    setState(() => _dragTargeted = true);
  }

  void _onDragExited() {
    if (!_dragTargeted) return;
    setState(() => _dragTargeted = false);
  }

  void _onDragDone(DropDoneDetails details) {
    if (_dragTargeted) setState(() => _dragTargeted = false);
    if (!widget.enabled) return;
    final files = <BookCreationImageSource>[
      for (final item in details.files)
        if (item is DropItemFile && item.path.isNotEmpty)
          BookCreationImageSource(path: item.path, name: item.name),
    ];
    if (files.isNotEmpty) widget.onFilesDropped(files);
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return widget.child;
    return Stack(
      children: [
        DropTarget(
          onDragEntered: (_) => _onDragEntered(),
          onDragExited: (_) => _onDragExited(),
          onDragDone: _onDragDone,
          child: widget.child,
        ),
        if (_dragTargeted) const Positioned.fill(child: _DropImageHint()),
      ],
    );
  }
}

/// 拖拽悬停时的「松开以导入图片」浮层（与 Chat 输入框同款语义）。
class _DropImageHint extends StatelessWidget {
  const _DropImageHint();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.92),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.5)),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_outlined, color: scheme.onPrimaryContainer),
          const SizedBox(width: 8),
          Text(
            '松开以导入图片',
            style: TextStyle(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
