import 'dart:convert';
import 'dart:typed_data';

/// 「一句话创建新书」里随创意临时附带的参考图片。
///
/// 生命周期只有当前页面内存：**不落盘、不入库、不参与云同步**。生成时转成
/// base64 data URL 随 user 消息发送，页面销毁即消失（与输入的创意文字同口径）。
class BookCreationImage {
  const BookCreationImage({
    required this.fingerprint,
    required this.bytes,
    required this.ext,
    required this.name,
  });

  /// 图片内容 SHA-256：列表标识与重复导入去重用。
  final String fingerprint;

  /// 原始文件字节（不做重编码）。
  final Uint8List bytes;

  /// 归一化后的扩展名：`png` / `jpg` / `jpeg`（决定 data URL 的 MIME）。
  ///
  /// `jpg` 是否写成 `jpeg` 由导入时的「自动将 .jpg 转换为 .jpeg」设置决定，
  /// 与 Chat 图片同口径。
  final String ext;

  /// 原文件名（超限 / 导入失败的提示里用）。
  final String name;

  /// OpenAI 兼容 vision 的图片 content 段。
  ///
  /// `detail: high` 与 Chat 输入框的图片一致；Responses 线路由
  /// `responsesItemsFromChatMessages` 统一转成 `input_image`。
  Map<String, dynamic> toChatPart() {
    return {
      'type': 'image_url',
      'image_url': {'url': dataUrl, 'detail': 'high'},
    };
  }

  /// base64 data URL（`data:image/<ext>;base64,<…>`），不依赖任何网络地址。
  String get dataUrl => 'data:image/$ext;base64,${base64Encode(bytes)}';
}

/// 待导入的图片来源（文件选择器 / Windows 桌面拖拽）。
class BookCreationImageSource {
  const BookCreationImageSource({required this.path, required this.name});

  /// 本机绝对路径（只读一次，不复制）。
  final String path;

  /// 原文件名（校验扩展名与提示用）。
  final String name;
}

/// 一次图片导入的结果：成功读进内存的图片 + 可直接展示的跳过原因。
class BookCreationImageImportResult {
  const BookCreationImageImportResult({
    this.images = const [],
    this.warnings = const [],
  });

  final List<BookCreationImage> images;
  final List<String> warnings;
}
