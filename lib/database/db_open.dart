import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db_version.dart';
import 'sqflite_desktop.dart';

/// 库结构 / 身份校验失败。
///
/// 刻意做成异常而不是静默修复：几个库互相对不上（`master_uuid` 不一致、
/// 文件名与 `book_meta.book_uuid` 不一致、单行表多行）时，自动"修一下"
/// 只会把数据的毛病藏起来，宁可拒绝加载并提示。
class DbIntegrityException implements Exception {
  DbIntegrityException(this.message);

  final String message;

  @override
  String toString() => 'DbIntegrityException: $message';
}

/// 库的 major 比当前程序高：这份数据由更新版本的 NarrChat 写过，程序读不懂。
///
/// 继承 [DbIntegrityException]：书库连接池把「打不开」统一收敛成 null，
/// 单本书的版本问题不会拖垮整个列表；**启动闸门**（`db_version_scan.dart`）
/// 会先一步拦住，给用户一个明确的「请更新」界面。
class DbVersionTooNewException extends DbIntegrityException {
  DbVersionTooNewException({
    required this.path,
    required this.dbVersion,
    required this.appVersion,
  }) : super(
         '库版本（${dbVersionLabel(dbVersion)}）高于当前程序支持的版本'
         '（${dbVersionLabel(appVersion)}）：$path',
       );

  /// 出问题的库文件路径。
  final String path;

  /// 库里实际的 `user_version`。
  final int dbVersion;

  /// 当前程序支持的版本。
  final int appVersion;

  /// 面向界面的一句话（不带平台路径）。
  String get friendlyMessage =>
      '这份数据由更新版本的 NarrChat 保存'
      '（数据库 ${dbVersionText(dbVersion)}，'
      '当前程序支持到 ${dbVersionText(appVersion)}），请更新应用后再打开。';

  @override
  String toString() => friendlyMessage;
}

/// R3 各数据库统一的打开入口。
///
/// 集中四件事，避免每个库各写一遍还写歪：
///
/// 1. 桌面端先装好 FFI 工厂（[ensureDesktopSqfliteFactory]）；
/// 2. 文件所在目录不存在时先建目录（`books/`、`local_db/` 都可能不存在）；
/// 3. `PRAGMA foreign_keys = ON`，与 R2 行为保持一致；
/// 4. **版本自己管**：先读 `PRAGMA user_version` 再决定建表 / 迁移 / 直接使用。
///
/// 为什么不用 sqflite 自带的 `version:` 参数：它只要发现库版本与传入值不同，
/// 建表 / 迁移之后一定会 `PRAGMA user_version = 传入值`。同 major 更高 minor
/// 的库本该「直接用、不降级」，这个机制做不到，会把新版编号强行写低。
///
/// 版本行为（见 [relateDbVersion]）：
/// - 空库 → [onCreate]，写程序版本；
/// - 比程序旧 → [onUpgrade] + 写程序版本（同一事务，失败整体回滚）；
/// - 一致 → 什么都不做；
/// - 同 major 更高 minor → **不迁移、不写版本**，直接兼容使用；
/// - 更高 major → 抛 [DbVersionTooNewException]；本地派生库（[rebuildIfTooNew]）
///   改为删库重建，不把「缓存打不开」升级成用户可见的故障。
///
/// **刻意不启用 WAL**：云端快照就是「一个 .db 文件」，WAL 会把最新数据留在
/// `-wal` 旁挂文件里，直接复制 `.db` 会丢掉最近的写入。
///
/// **同一路径的并发打开只跑一次版本判断**：sqflite 会把已打开的连接直接还给
/// 第二个调用方，而版本判断在 `open` 之后——不串起来的话，两个调用会各自尝试
/// 建表 / 迁移（第二个可能撞主键或重复加列）。
Future<Database> openAppDatabase({
  required String path,
  required int version,
  required Future<void> Function(DatabaseExecutor db) onCreate,
  Future<void> Function(DatabaseExecutor db, int oldVersion, int newVersion)?
  onUpgrade,
  bool rebuildIfTooNew = false,
}) {
  final key = p.normalize(p.absolute(path));
  final pending = _pendingOpens[key];
  if (pending != null) return pending;
  final tracked = _openAppDatabase(
    path: path,
    version: version,
    onCreate: onCreate,
    onUpgrade: onUpgrade,
    rebuildIfTooNew: rebuildIfTooNew,
  ).whenComplete(() {
    // 注意用块体：箭头体会把 `remove` 的返回值（这个 Future 自己）当要等待的
    // Future，自己等自己，直接卡死。
    _pendingOpens.remove(key);
  });
  _pendingOpens[key] = tracked;
  return tracked;
}

/// 进行中的打开任务（按绝对路径）。结束后即移除，关库后重开会重新判断版本。
final Map<String, Future<Database>> _pendingOpens = {};

Future<Database> _openAppDatabase({
  required String path,
  required int version,
  required Future<void> Function(DatabaseExecutor db) onCreate,
  Future<void> Function(DatabaseExecutor db, int oldVersion, int newVersion)?
  onUpgrade,
  bool rebuildIfTooNew = false,
}) async {
  ensureDesktopSqfliteFactory();
  await Directory(p.dirname(path)).create(recursive: true);

  final db = await openDatabase(path, onConfigure: _configure);
  var closed = false;
  Future<void> closeOnce() async {
    if (closed) return;
    closed = true;
    await db.close();
  }

  try {
    final current = await readUserVersion(db);
    final relation = relateDbVersion(dbVersion: current, appVersion: version);
    switch (relation) {
      case DbVersionRelation.create:
        await db.transaction((txn) async {
          await onCreate(txn);
          await _writeUserVersion(txn, version);
        });
        break;
      case DbVersionRelation.upgrade:
        await db.transaction((txn) async {
          await onUpgrade?.call(txn, current, version);
          await _writeUserVersion(txn, version);
        });
        break;
      case DbVersionRelation.same:
        break;
      case DbVersionRelation.newerMinor:
        // 同 major 的更高 minor：库是新程序写的、结构对旧程序仍然是超集，
        // 直接用即可。**绝不回写版本号**，否则下一次旧程序保存就会把新版
        // 编号降级（新版再也认不出自己写过的库）。
        debugPrint(
          '[db] 库版本 ${dbVersionLabel(current)} 高于程序 '
          '${dbVersionLabel(version)}，按兼容模式打开（不写版本）：$path',
        );
        break;
      case DbVersionRelation.newerMajor:
        await closeOnce();
        if (!rebuildIfTooNew) {
          throw DbVersionTooNewException(
            path: path,
            dbVersion: current,
            appVersion: version,
          );
        }
        debugPrint(
          '[db] 派生库版本 ${dbVersionLabel(current)} 高于程序 '
          '${dbVersionLabel(version)}，删库重建：$path',
        );
        await _deleteDatabaseFiles(path);
        if (await File(path).exists()) {
          // 删不掉（被占用 / 没有权限）就别递归重开，按「版本过新」拒绝。
          throw DbVersionTooNewException(
            path: path,
            dbVersion: current,
            appVersion: version,
          );
        }
        // 递归重建必须走内部方法：走公开入口会等自己这一次还没完成的打开。
        return await _openAppDatabase(
          path: path,
          version: version,
          onCreate: onCreate,
          onUpgrade: onUpgrade,
        );
    }
    return db;
  } catch (_) {
    await closeOnce();
    rethrow;
  }
}

Future<void> _configure(Database db) async {
  await db.execute('PRAGMA foreign_keys = ON');
}

Future<void> _writeUserVersion(DatabaseExecutor db, int version) async {
  await db.execute('PRAGMA user_version = $version');
}

/// 删除库文件与 sqlite 旁挂文件（派生库重建 / 版本过新兜底用）。
Future<void> _deleteDatabaseFiles(String path) async {
  for (final suffix in const ['', '-journal', '-wal', '-shm']) {
    final file = File('$path$suffix');
    if (!await file.exists()) continue;
    try {
      await file.delete();
    } catch (_) {
      // 删不掉交给调用方判断（文件还在就报版本过新，不递归重开）。
    }
  }
}

/// 只读打开一个**已存在**的库文件执行只读查询；文件不存在返回 null。
///
/// 只给「打开前的预检」用（例如 Mod 库是否被旧版本访问过）：不建库、不迁移、
/// 不改版本，用完即关。库损坏等错误照常抛给调用方。
Future<T?> withReadOnlyDatabase<T>(
  String path,
  Future<T> Function(Database db) action,
) async {
  if (!await File(path).exists()) return null;
  ensureDesktopSqfliteFactory();
  final db = await databaseFactory.openDatabase(
    path,
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
  try {
    return await action(db);
  } finally {
    await db.close();
  }
}

/// 读取库的 `user_version`。
///
/// 这是 schema 版本的**唯一权威**；`meta.database_version` 只是迁移后写入的镜像。
Future<int> readUserVersion(DatabaseExecutor db) async {
  final rows = await db.rawQuery('PRAGMA user_version');
  if (rows.isEmpty) return 0;
  final value = rows.first.values.first;
  return value is int ? value : int.tryParse('$value') ?? 0;
}

/// SQLite 文件头魔数：`SQLite format 3\0`。
const List<int> _sqliteMagic = [
  0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, // "SQLite "
  0x66, 0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, // "format "
  0x33, 0x00, // "3\0"
];

/// 文件头里 `user_version` 的位置（SQLite 文件格式：偏移 60，4 字节大端）。
const int _userVersionOffset = 60;

/// 不建连接就读一个库文件的 `user_version`（版本预检专用）。
///
/// 返回 `null` 表示：文件不存在、不是 SQLite 文件、或实在读不出来。
/// 调用方把 `null` 当「未知」处理——不阻断、不迁移，交给正常打开路径报真错。
///
/// 先走文件头（书库可能有几十上百个，开连接太慢），读不出来再退回只读打开：
/// 空文件 / 半截文件也能拿到 0（= 空库），非 SQLite 文件则返回 null。
Future<int?> readUserVersionOfFile(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  final fromHeader = await _readUserVersionFromHeader(file);
  if (fromHeader != null) return fromHeader;
  try {
    return await withReadOnlyDatabase<int>(path, readUserVersion);
  } catch (_) {
    return null;
  }
}

Future<int?> _readUserVersionFromHeader(File file) async {
  RandomAccessFile? handle;
  try {
    handle = await file.open();
    final header = await handle.read(_userVersionOffset + 4);
    if (header.length < _userVersionOffset + 4) return null;
    for (var i = 0; i < _sqliteMagic.length; i++) {
      if (header[i] != _sqliteMagic[i]) return null;
    }
    final data = ByteData.sublistView(
      Uint8List.fromList(header),
      _userVersionOffset,
      _userVersionOffset + 4,
    );
    return data.getUint32(0, Endian.big);
  } catch (_) {
    return null;
  } finally {
    try {
      await handle?.close();
    } catch (_) {
      // 读文件头失败不影响结论。
    }
  }
}

/// 判断库里是否已有某张表（快照兼容、老库守卫用）。
Future<bool> tableExists(DatabaseExecutor db, String table) async {
  final rows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    [table],
  );
  return rows.isNotEmpty;
}

/// 判断库里某张表是否有某一列。
Future<bool> columnExists(
  DatabaseExecutor db,
  String table,
  String column,
) async {
  final rows = await db.rawQuery('PRAGMA table_info($table)');
  for (final row in rows) {
    if (row['name'] == column) return true;
  }
  return false;
}
