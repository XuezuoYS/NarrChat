import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart' as fp;

import '../../models/book_creation_image.dart';
import '../image_store.dart';

/// 「一句话创建新书」的图片导入服务（可注入替身）。
///
/// 与 Chat 输入框的 `ImageImportService` **刻意分开**：创建页图片只活在一次
/// 生成里（不落盘、不入库、不同步），所以这里只读取字节并做格式 / 大小校验，
/// 不经过 `ImageStore` 保存；格式允许列表仍复用它，避免两套规则漂移。
abstract class BookCreationImageService {
  /// 打开系统文件选择器（+ 号按钮）。
  ///
  /// [onProgress] 每处理完一张回调（`done / total`），供页面展示进度。
  Future<BookCreationImageImportResult> pickImages({
    required int sizeLimitMb,
    required bool convertJpgToJpeg,
    void Function(int done, int total)? onProgress,
  });

  /// 从本机文件路径读取图片（Windows 桌面拖拽）。
  Future<BookCreationImageImportResult> importFiles(
    List<BookCreationImageSource> files, {
    required int sizeLimitMb,
    required bool convertJpgToJpeg,
    void Function(int done, int total)? onProgress,
  });
}

/// 真实实现：`file_picker` 选择 + 读取字节（不写任何文件）。
///
/// 校验口径与 Chat 图片一致：
/// - 仅 `png / jpg / jpeg`；
/// - 单张超过 [sizeLimitMb] 的跳过并给出可读提示；
/// - `convertJpgToJpeg` 为 true 时把 `.jpg` 的 MIME 改写成 `jpeg`
///   （字节不变，无重编码）；
/// - 同一批内按内容 SHA-256 去重。
class PickerBookCreationImageService implements BookCreationImageService {
  const PickerBookCreationImageService();

  @override
  Future<BookCreationImageImportResult> pickImages({
    required int sizeLimitMb,
    required bool convertJpgToJpeg,
    void Function(int done, int total)? onProgress,
  }) async {
    final picked = await fp.FilePicker.platform.pickFiles(
      type: fp.FileType.custom,
      allowedExtensions: ImageStore.allowedExtensions.toList(),
      allowMultiple: true,
    );
    if (picked == null) return const BookCreationImageImportResult();
    return importFiles(
      [
        for (final file in picked.files)
          if ((file.path ?? '').isNotEmpty)
            BookCreationImageSource(path: file.path!, name: file.name),
      ],
      sizeLimitMb: sizeLimitMb,
      convertJpgToJpeg: convertJpgToJpeg,
      onProgress: onProgress,
    );
  }

  @override
  Future<BookCreationImageImportResult> importFiles(
    List<BookCreationImageSource> files, {
    required int sizeLimitMb,
    required bool convertJpgToJpeg,
    void Function(int done, int total)? onProgress,
  }) async {
    final images = <BookCreationImage>[];
    final warnings = <String>[];
    final fingerprints = <String>{};
    final maxBytes = sizeLimitMb * 1024 * 1024;
    var done = 0;
    for (final source in files) {
      done++;
      try {
        final ext = _normalizedExt(
          source.name,
          convertJpgToJpeg: convertJpgToJpeg,
        );
        final file = File(source.path);
        final size = await file.length();
        if (size > maxBytes) {
          warnings.add(
            '「${source.name}」超过 ${sizeLimitMb}MB，请压缩后重试。'
            '应上传不超过 ${sizeLimitMb}MB 的图片。',
          );
          continue;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          warnings.add('「${source.name}」是空文件，已跳过。');
          continue;
        }
        // 同一批里重复拖入同一张图时只保留一份。
        final fingerprint = sha256.convert(bytes).toString();
        if (!fingerprints.add(fingerprint)) continue;
        images.add(
          BookCreationImage(
            fingerprint: fingerprint,
            bytes: bytes,
            ext: ext,
            name: source.name,
          ),
        );
      } on ImageFormatException catch (error) {
        warnings.add('「${source.name}」${error.message}');
      } catch (error) {
        warnings.add('「${source.name}」导入失败：$error');
      } finally {
        onProgress?.call(done, files.length);
      }
    }
    return BookCreationImageImportResult(images: images, warnings: warnings);
  }

  /// 归一化扩展名：`jpg` 在开启转换设置时改写为 `jpeg`（只影响 MIME）。
  static String _normalizedExt(
    String filename, {
    required bool convertJpgToJpeg,
  }) {
    final ext = ImageStore.normalizeExt(filename);
    return convertJpgToJpeg && ext == 'jpg' ? 'jpeg' : ext;
  }
}
