import 'package:flutter/material.dart';

import '../../models/book_creation_image.dart';
import '../../theme/app_theme.dart';

/// 「一句话创建新书」待发送参考图片的缩略条。
///
/// 图片是页面内存字节（[BookCreationImage]），不经过 `ImageStore` / 图片库，
/// 所以不能复用 Chat 的按相对路径读磁盘的 `ImageThumbnail`——这里直接用
/// `Image.memory` 展示，页面销毁即释放。
class BookCreationImageStrip extends StatelessWidget {
  const BookCreationImageStrip({
    super.key,
    required this.images,
    this.onTapImage,
    this.onRemove,
    this.size = 72,
  });

  final List<BookCreationImage> images;

  /// 点击单张图片（通常打开查看对话框）。
  final void Function(BookCreationImage image, int index)? onTapImage;

  /// 每张图的可选删除回调。
  final void Function(BookCreationImage image)? onRemove;

  final double size;

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: size,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        shrinkWrap: true,
        itemCount: images.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final image = images[index];
          return _ImageThumb(
            key: ValueKey('book_creation_image_${image.fingerprint}'),
            image: image,
            size: size,
            onTap: onTapImage == null ? null : () => onTapImage!(image, index),
            onRemove: onRemove == null ? null : () => onRemove!(image),
          );
        },
      ),
    );
  }
}

/// 单张参考图缩略图（右上角带移除小圆钮）。
class _ImageThumb extends StatelessWidget {
  const _ImageThumb({
    super.key,
    required this.image,
    required this.size,
    this.onTap,
    this.onRemove,
  });

  final BookCreationImage image;
  final double size;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.memory(
        image.bytes,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _BrokenThumb(name: image.name),
      ),
    );
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          if (onTap != null)
            GestureDetector(onTap: onTap, child: thumb)
          else
            thumb,
          if (onRemove != null)
            Positioned(
              top: 2,
              right: 2,
              child: _RemoveBadge(
                key: ValueKey(
                  'book_creation_image_remove_${image.fingerprint}',
                ),
                onPressed: onRemove!,
              ),
            ),
        ],
      ),
    );
  }
}

/// 解码失败 / 非图片字节时的占位块。
class _BrokenThumb extends StatelessWidget {
  const _BrokenThumb({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.broken_image_outlined, size: 22, color: scheme.outline),
          const SizedBox(height: 4),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9, color: scheme.outline),
          ),
        ],
      ),
    );
  }
}

/// 缩略图右上角的删除小圆钮（与 Chat 图片条同款视觉）。
///
/// 用 `Material` 本体承载颜色与圆形裁剪，`InkWell` 只负责水波与点击，
/// 避免 `Ink` 画到图片底下被盖住（`image_preview.dart` 踩过的坑）。
class _RemoveBadge extends StatelessWidget {
  const _RemoveBadge({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.2),
      elevation: 2,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: const SizedBox(
          width: 18,
          height: 18,
          child: Icon(Icons.close, size: 12, color: Colors.white),
        ),
      ),
    );
  }
}

/// 打开单张参考图片的查看对话框（内存字节，不经过图片库）。
///
/// [images] 为当前全部参考图，[initialIndex] 为点击的那张；对话框内可用
/// 左右箭头切换、滚轮 / 双指缩放。
Future<void> showBookCreationImageViewer(
  BuildContext context,
  List<BookCreationImage> images,
  int initialIndex,
) {
  if (images.isEmpty) return Future<void>.value();
  final index = initialIndex.clamp(0, images.length - 1).toInt();
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) =>
        _BookCreationImageViewerDialog(images: images, initialIndex: index),
  );
}

class _BookCreationImageViewerDialog extends StatefulWidget {
  const _BookCreationImageViewerDialog({
    required this.images,
    required this.initialIndex,
  });

  final List<BookCreationImage> images;
  final int initialIndex;

  @override
  State<_BookCreationImageViewerDialog> createState() =>
      _BookCreationImageViewerDialogState();
}

class _BookCreationImageViewerDialogState
    extends State<_BookCreationImageViewerDialog> {
  late int _index = widget.initialIndex;

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.images.length) return;
    setState(() => _index = next);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final image = widget.images[_index];
    final canPrev = _index > 0;
    final canNext = _index < widget.images.length - 1;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: Container(
        width: size.width * 0.9,
        height: size.height * 0.85,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.86),
          borderRadius: BorderRadius.circular(NarrChatTheme.cardRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${image.name}'
                      '（${_index + 1}/${widget.images.length}）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '关闭',
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4,
                child: Center(
                  child: Image.memory(
                    image.bytes,
                    key: ValueKey('book_creation_viewer_image_$_index'),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white54,
                      size: 64,
                    ),
                  ),
                ),
              ),
            ),
            if (widget.images.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: canPrev ? () => _step(-1) : null,
                      tooltip: '上一张',
                      color: Colors.white,
                      disabledColor: Colors.white24,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(
                      '${_index + 1} / ${widget.images.length}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    IconButton(
                      onPressed: canNext ? () => _step(1) : null,
                      tooltip: '下一张',
                      color: Colors.white,
                      disabledColor: Colors.white24,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
