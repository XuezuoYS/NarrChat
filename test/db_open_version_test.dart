import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/db_open.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// `openAppDatabase` 的版本行为：建库 / 升级 / 兼容 / 拒绝。
///
/// 这些用例只用临时目录里的真实 sqlite 文件，不触碰真实用户目录。
void main() {
  /// 本程序声明的版本（3.5）。
  const int appVersion = 30005;
  const String schema =
      'CREATE TABLE meta (master_uuid TEXT PRIMARY KEY, '
      'database_version INTEGER NOT NULL, note TEXT DEFAULT \'\')';

  final dirs = <Directory>[];

  String newPath(String tag, {String fileName = 'test.db'}) {
    final dir = Directory.systemTemp.createTempSync('db_open_$tag');
    dirs.add(dir);
    return p.join(dir.path, fileName);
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
        // Windows 偶发占用，清理失败不影响结论。
      }
    }
    dirs.clear();
  });

  /// 另开一条只读连接读版本（证明落盘的值）。
  Future<int> versionOf(String path) async {
    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    try {
      return await readUserVersion(db);
    } finally {
      await db.close();
    }
  }

  /// 造一个「老库」：给定 schema 与 `user_version`，带一行 meta。
  Future<void> createRaw(
    String path, {
    required int version,
    int mirror = 0,
  }) async {
    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.execute(schema);
    await db.insert('meta', {
      'master_uuid': 'm',
      'database_version': mirror,
      'note': '原始数据',
    });
    await db.execute('PRAGMA user_version = $version');
    await db.close();
  }

  test('新建库：onCreate 一次并写入程序版本', () async {
    final path = newPath('create');
    var created = 0;
    final db = await openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (db) async {
        created++;
        await db.execute(schema);
        await db.insert('meta', {
          'master_uuid': 'm',
          'database_version': appVersion,
        });
      },
    );
    expect(created, 1);
    expect(await readUserVersion(db), appVersion);
    await db.close();
    expect(await versionOf(path), appVersion);
  });

  test('旧编号库：升级回调拿到旧编号与新版本，数据不动', () async {
    final path = newPath('legacy');
    await createRaw(path, version: 27, mirror: 27);

    final calls = <(int, int)>[];
    final db = await openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (_) async => fail('旧库不该走 onCreate'),
      onUpgrade: (db, oldVersion, newVersion) async {
        calls.add((oldVersion, newVersion));
        await db.update('meta', {'database_version': newVersion});
      },
    );
    expect(calls, [(27, appVersion)]);
    expect(await readUserVersion(db), appVersion);
    final row = (await db.query('meta')).single;
    expect(row['note'], '原始数据');
    expect(row['database_version'], appVersion, reason: '镜像随迁移更新');
    await db.close();
    expect(await versionOf(path), appVersion);
  });

  test('同 major 更低 minor：按升级处理', () async {
    final path = newPath('older_minor');
    await createRaw(path, version: 30003);
    final calls = <(int, int)>[];
    final db = await openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (_) async => fail('不是空库'),
      onUpgrade: (_, oldVersion, newVersion) async {
        calls.add((oldVersion, newVersion));
      },
    );
    expect(calls, [(30003, appVersion)]);
    expect(await readUserVersion(db), appVersion);
    await db.close();
  });

  test('版本一致：不跑任何回调', () async {
    final path = newPath('same');
    await createRaw(path, version: appVersion);
    final db = await openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (_) async => fail('不是空库'),
      onUpgrade: (_, _, _) async => fail('版本一致不该迁移'),
    );
    expect(await readUserVersion(db), appVersion);
    await db.close();
  });

  test('同 major 更高 minor：直接兼容使用，不回写版本号与镜像', () async {
    final path = newPath('newer_minor');
    await createRaw(path, version: 30006, mirror: 30006);

    final db = await openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (_) async => fail('更高 minor 不该建表'),
      onUpgrade: (_, _, _) async => fail('更高 minor 不该迁移'),
    );
    expect(await readUserVersion(db), 30006, reason: '绝不把版本写低');

    // 旧程序照常读写：行能更新，版本与镜像都不动。
    await db.update('meta', {'note': '旧程序写的'});
    final row = (await db.query('meta')).single;
    expect(row['note'], '旧程序写的');
    expect(row['database_version'], 30006, reason: '镜像也不回写');
    expect(await readUserVersion(db), 30006);
    await db.close();
    expect(await versionOf(path), 30006);
  });

  test('major 更高：抛 DbVersionTooNewException，连接已关、文件不变', () async {
    final path = newPath('too_new');
    await createRaw(path, version: 40005);

    await expectLater(
      openAppDatabase(
        path: path,
        version: appVersion,
        onCreate: (_) async {},
        onUpgrade: (_, _, _) async {},
      ),
      throwsA(
        isA<DbVersionTooNewException>()
            .having((e) => e.dbVersion, 'dbVersion', 40005)
            .having((e) => e.appVersion, 'appVersion', appVersion),
      ),
    );
    expect(await versionOf(path), 40005, reason: '拒绝打开时一个字节都不写');
    // 连接没关掉的话，Windows 上删不掉这个文件。
    await File(path).delete();
    expect(File(path).existsSync(), isFalse);
  });

  test('rebuildIfTooNew：派生库删库重建', () async {
    final path = newPath('rebuild');
    await createRaw(path, version: 40005, mirror: 40005);

    var created = 0;
    final db = await openAppDatabase(
      path: path,
      version: appVersion,
      rebuildIfTooNew: true,
      onCreate: (db) async {
        created++;
        await db.execute(schema);
        await db.insert('meta', {
          'master_uuid': 'rebuilt',
          'database_version': appVersion,
        });
      },
    );
    expect(created, 1);
    expect(await readUserVersion(db), appVersion);
    expect((await db.query('meta')).single['master_uuid'], 'rebuilt');
    await db.close();
    expect(await versionOf(path), appVersion);
  });

  test('同一路径并发打开：建表只跑一次，两个调用拿到同一个连接', () async {
    final path = newPath('concurrent');
    var created = 0;

    Future<Database> open() => openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (db) async {
        created++;
        await db.execute(schema);
        await db.insert('meta', {
          'master_uuid': 'm',
          'database_version': appVersion,
        });
      },
    );

    final dbs = await Future.wait([open(), open()]);

    expect(created, 1, reason: '并发的第二次打开不能重跑建表');
    expect(identical(dbs[0], dbs[1]), isTrue);
    expect(await readUserVersion(dbs[0]), appVersion);
    await dbs[0].close();

    // 关掉再开：进行中的登记已移除，会重新判断一次（此时版本一致，不跑回调）。
    final reopened = await openAppDatabase(
      path: path,
      version: appVersion,
      onCreate: (_) async => fail('已存在的库不该重建'),
    );
    expect(await readUserVersion(reopened), appVersion);
    await reopened.close();
  });

  test('迁移抛错：事务回滚，版本保持旧值', () async {
    final path = newPath('migrate_fail');
    await createRaw(path, version: 27);
    await expectLater(
      openAppDatabase(
        path: path,
        version: appVersion,
        onCreate: (_) async {},
        onUpgrade: (_, _, _) async => throw StateError('boom'),
      ),
      throwsA(anything),
    );
    expect(await versionOf(path), 27, reason: '失败回滚，版本不变');
    await File(path).delete();
  });

  group('readUserVersionOfFile（不建连接的快路径）', () {
    test('正常库读出文件头里的版本', () async {
      final path = newPath('header');
      await createRaw(path, version: 30006);
      expect(await readUserVersionOfFile(path), 30006);
    });

    test('文件不存在 / 非 SQLite：返回 null', () async {
      expect(await readUserVersionOfFile(newPath('missing')), isNull);

      final junk = newPath('junk', fileName: 'junk.db');
      await File(junk).writeAsString('not a database');
      expect(await readUserVersionOfFile(junk), isNull);
    });

    test('空文件按空库返回 0', () async {
      final path = newPath('empty');
      await File(path).writeAsBytes(const []);
      expect(await readUserVersionOfFile(path), 0);
    });
  });
}
