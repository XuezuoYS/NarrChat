import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/db_schema.dart';
import 'package:narrchat/database/db_version_scan.dart';
import 'package:narrchat/database/migration/migration_paths.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 启动闸门的版本扫描：只有 major 比程序高才拦，旧编号 / 同 major 高 minor 放行。
void main() {
  final dirs = <Directory>[];

  Directory newRoot() {
    final dir = Directory.systemTemp.createTempSync('db_gate_');
    dirs.add(dir);
    return dir;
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

  /// 在 [dir] 的 [relative] 位置造一个最小 SQLite 库并写 `user_version`。
  Future<void> writeDb(Directory dir, String relative, int version) async {
    final path = p.join(dir.path, relative);
    await Directory(p.dirname(path)).create(recursive: true);
    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.execute('CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY)');
    await db.execute('PRAGMA user_version = $version');
    await db.close();
  }

  test('空目录 / 旧编号：不阻断', () async {
    final root = newRoot();
    final userData = p.join(root.path, 'user');
    // 目录还不存在：没有库文件，不阻断。
    expect((await scanUserDataVersions(userDataDir: userData)).blocked, isFalse);

    await writeDb(root, p.join('user', 'narrchat_library.db'), 27);
    await writeDb(root, p.join('user', 'narrchat_mods.db'), 27);
    final scan = await scanUserDataVersions(userDataDir: userData);
    expect(scan.blocked, isFalse, reason: '旧编号比任何新版本都旧，要升级而不是阻断');
    expect(scan.files, hasLength(2));
  });

  test('同 major 更高 minor：不阻断（旧程序可以兼容用）', () async {
    final root = newRoot();
    await writeDb(root, p.join('user', 'narrchat_library.db'), 30006);
    await writeDb(root, p.join('user', 'narrchat_mods.db'), 30005);
    final scan = await scanUserDataVersions(userDataDir: p.join(root.path, 'user'));
    expect(scan.blocked, isFalse);
    expect(scan.newestVersion, 30006);
  });

  test('目录库 major 更高：阻断并列出库名', () async {
    final root = newRoot();
    await writeDb(root, p.join('user', 'narrchat_library.db'), 40005);
    await writeDb(root, p.join('user', 'narrchat_mods.db'), 30005);
    final scan = await scanUserDataVersions(userDataDir: p.join(root.path, 'user'));
    expect(scan.blocked, isTrue);
    expect(scan.newestVersion, 40005);
    expect(scan.newestBlockedVersion, 40005);
    expect(scan.blockedLabels, contains('书籍目录库'));
  });

  test('单本书库 major 更高：阻断并计「N 本书库」', () async {
    final root = newRoot();
    await writeDb(root, p.join('user', 'narrchat_library.db'), 30005);
    await writeDb(
      root,
      p.join('user', 'books', 'narrbook_a.db'),
      40005,
    );
    await writeDb(
      root,
      p.join('user', 'books', 'narrbook_b.db'),
      40006,
    );
    final scan = await scanUserDataVersions(userDataDir: p.join(root.path, 'user'));
    expect(scan.blocked, isTrue);
    expect(scan.newestBlockedVersion, 40006);
    expect(scan.blockedLabels, ['2 本书库']);
  });

  test('不是 SQLite 的书库文件按未知跳过，不误拦', () async {
    final root = newRoot();
    await writeDb(root, p.join('user', 'narrchat_library.db'), 30005);
    final junk = File(p.join(root.path, 'user', 'books', 'broken.db'));
    await junk.parent.create(recursive: true);
    await junk.writeAsString('definitely not a database');
    final scan = await scanUserDataVersions(userDataDir: p.join(root.path, 'user'));
    expect(scan.blocked, isFalse);
    expect(scan.files.map((f) => p.basename(f.path)), ['narrchat_library.db']);
  });

  test('probeDatabaseVersionBlock：生产入口只在阻断时给结论', () async {
    final root = newRoot();
    final userData = p.join(root.path, 'user_data');
    final localConfig = p.join(root.path, 'local_config');
    final paths = MigrationPaths(
      userDataDir: userData,
      localConfigDir: localConfig,
    );
    expect(await probeDatabaseVersionBlock(paths: paths), isNull, reason: '空目录');

    await writeDb(root, p.join('user_data', 'narrchat_library.db'), 40005);
    final block = await probeDatabaseVersionBlock(paths: paths);
    expect(block, isNotNull);
    expect(block!.appVersion, userDataDbVersion);
    expect(block.newestDbVersion, 40005);
    expect(block.summary, contains('书籍目录库'));
  });
}
