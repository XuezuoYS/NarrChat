import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/db_open.dart';
import 'package:narrchat/services/cloud_backup/backup_replace.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 云端快照落盘前的版本预检 + 原子替换。
void main() {
  const int appVersion = 30005;
  final dirs = <Directory>[];

  String newPath(String tag) {
    final dir = Directory.systemTemp.createTempSync('backup_replace_$tag');
    dirs.add(dir);
    return p.join(dir.path, 'narrchat_book.db');
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDownAll(() async {
    for (final dir in dirs) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // 清理失败不影响结论。
      }
    }
    dirs.clear();
  });

  /// 造一份 SQLite 快照字节（带 `user_version`）。
  Future<List<int>> snapshotBytes(int version) async {
    final path = newPath('src_${version}_${DateTime.now().microsecondsSinceEpoch}');
    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.execute('CREATE TABLE t (k TEXT PRIMARY KEY)');
    await db.insert('t', {'k': 'v'});
    await db.execute('PRAGMA user_version = $version');
    await db.close();
    return File(path).readAsBytes();
  }

  test('major 更高：拒绝落盘，临时文件清掉、本地原文件不动', () async {
    final path = newPath('too_new');
    final original = const [1, 2, 3];
    await File(path).writeAsBytes(original);

    await expectLater(
      replaceDatabaseFileWithBytes(
        path: path,
        bytes: await snapshotBytes(40005),
        appVersion: appVersion,
      ),
      throwsA(isA<DbVersionTooNewException>()),
    );

    expect(await File(path).readAsBytes(), original);
    expect(File('$path.tmp').existsSync(), isFalse, reason: '临时文件不留尾巴');
  });

  test('同 major 更高 minor：照常替换，版本号保持', () async {
    final path = newPath('compatible');
    final bytes = await snapshotBytes(30006);

    await replaceDatabaseFileWithBytes(
      path: path,
      bytes: bytes,
      appVersion: appVersion,
    );

    expect(await File(path).readAsBytes(), bytes);
    expect(await readUserVersionOfFile(path), 30006);
    expect(File('$path.tmp').existsSync(), isFalse);
  });

  test('旧版本快照：照常替换（打开时再升级）', () async {
    final path = newPath('older');
    final bytes = await snapshotBytes(27);

    await replaceDatabaseFileWithBytes(
      path: path,
      bytes: bytes,
      appVersion: appVersion,
    );

    expect(await readUserVersionOfFile(path), 27);
  });
}
