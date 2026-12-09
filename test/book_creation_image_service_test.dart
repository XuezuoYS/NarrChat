import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/book_creation_image.dart';
import 'package:narrchat/services/book_creation/book_creation_image_service.dart';
import 'package:path/path.dart' as p;

/// 「一句话创建新书」图片导入：只读字节、格式 / 大小校验、去重、进度。
void main() {
  late Directory temp;
  const service = PickerBookCreationImageService();

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('narrchat_book_image_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<BookCreationImageSource> write(String name, List<int> bytes) async {
    final file = File(p.join(temp.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return BookCreationImageSource(path: file.path, name: name);
  }

  test('读取字节且不写盘：png 保留，jpg 按设置归一化为 jpeg', () async {
    final png = await write('a.png', [1, 2, 3]);
    final jpg = await write('b.JPG', [4, 5, 6]);
    final result = await service.importFiles(
      [png, jpg],
      sizeLimitMb: 1,
      convertJpgToJpeg: true,
    );

    expect(result.warnings, isEmpty);
    expect(result.images.map((image) => image.ext), ['png', 'jpeg']);
    expect(result.images.map((image) => image.name), ['a.png', 'b.JPG']);
    expect(result.images.first.bytes, [1, 2, 3]);
    expect(result.images.first.dataUrl, 'data:image/png;base64,AQID');
    // 只读原文件：没有在源文件旁边留下任何新文件。
    expect(temp.listSync().map((entity) => p.basename(entity.path)).toSet(), {
      'a.png',
      'b.JPG',
    });
  });

  test('关闭转换时 .jpg 仍写 image/jpg', () async {
    final jpg = await write('c.jpg', [4, 5, 6]);
    final result = await service.importFiles(
      [jpg],
      sizeLimitMb: 1,
      convertJpgToJpeg: false,
    );

    expect(result.images.single.ext, 'jpg');
    expect(result.images.single.dataUrl, 'data:image/jpg;base64,BAUG');
  });

  test('超限 / 空文件 / 非法扩展名分别跳过并给出可读警告', () async {
    final big = await write('big.png', List<int>.filled(1024 * 1024 + 1, 1));
    final empty = await write('empty.png', const []);
    final bad = await write('note.txt', const [1, 2, 3]);
    final ok = await write('ok.png', const [7, 8, 9]);
    final result = await service.importFiles(
      [big, empty, bad, ok],
      sizeLimitMb: 1,
      convertJpgToJpeg: false,
    );

    expect(result.images.single.name, 'ok.png');
    expect(result.warnings, hasLength(3));
    expect(result.warnings[0], contains('big.png'));
    expect(result.warnings[0], contains('超过 1MB'));
    expect(result.warnings[1], contains('empty.png'));
    expect(result.warnings[1], contains('空文件'));
    expect(result.warnings[2], contains('note.txt'));
    expect(result.warnings[2], contains('仅支持 png / jpg / jpeg 格式'));
  });

  test('同内容去重，进度回调逐张推进', () async {
    final first = await write('a.png', const [1, 2, 3]);
    final duplicate = await write('copy.png', const [1, 2, 3]);
    final second = await write('b.png', const [4, 5, 6]);
    final progress = <String>[];
    final result = await service.importFiles(
      [first, duplicate, second],
      sizeLimitMb: 1,
      convertJpgToJpeg: false,
      onProgress: (done, total) => progress.add('$done/$total'),
    );

    expect(result.images.map((image) => image.name), ['a.png', 'b.png']);
    expect(
      result.images.map((image) => image.fingerprint).toSet(),
      hasLength(2),
    );
    expect(progress, ['1/3', '2/3', '3/3']);
  });

  test('读取失败：警告不阻断其它文件', () async {
    final missing = BookCreationImageSource(
      path: p.join(temp.path, 'nope.png'),
      name: 'nope.png',
    );
    final ok = await write('ok.png', const [7]);
    final result = await service.importFiles(
      [missing, ok],
      sizeLimitMb: 1,
      convertJpgToJpeg: false,
    );

    expect(result.images.single.name, 'ok.png');
    expect(result.warnings.single, contains('nope.png'));
  });

  test('空文件列表返回空结果', () async {
    final result = await service.importFiles(
      const [],
      sizeLimitMb: 1,
      convertJpgToJpeg: false,
    );
    expect(result.images, isEmpty);
    expect(result.warnings, isEmpty);
  });
}
