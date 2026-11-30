import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../services/app_paths.dart';
import 'db_open.dart';
import 'db_schema.dart';
import 'db_version.dart';
import 'migration/migration_paths.dart';

/// 一个库文件的版本信息（只读探查的产物）。
class DbFileVersion {
  const DbFileVersion({
    required this.path,
    required this.version,
    required this.label,
    required this.isBook,
  });

  final String path;

  /// 文件实际的 `user_version`（0 = 空库，1~27 = 旧编号）。
  final int version;

  /// 展示用名字：`书籍目录库` / `Mod 库` / `书库`。
  final String label;

  /// 是否单本书库（用于汇总「N 本书库」）。
  final bool isBook;
}

/// `user_data/` 下各库的版本扫描结果。
class UserDataVersionScan {
  const UserDataVersionScan({required this.appVersion, required this.files});

  /// 当前程序的 `user_data` 版本（编码值）。
  final int appVersion;

  /// 实际存在且读出版本的库文件。
  final List<DbFileVersion> files;

  /// major 比程序高的库（会导致程序读不懂数据）。
  List<DbFileVersion> get newerMajorFiles => [
    for (final file in files)
      if (relateDbVersion(dbVersion: file.version, appVersion: appVersion) ==
          DbVersionRelation.newerMajor)
        file,
  ];

  /// 是否需要「更新应用」才能打开这份数据。
  bool get blocked => newerMajorFiles.isNotEmpty;

  /// 扫描到的最高版本（没有库时为 0）。
  int get newestVersion => files.isEmpty
      ? 0
      : files
            .map((file) => file.version)
            .reduce((a, b) => a > b ? a : b);

  /// 被阻断的库的展示名，同类合并：`['书籍目录库', '2 本书库']`。
  List<String> get blockedLabels {
    final labels = <String>[];
    var books = 0;
    for (final file in newerMajorFiles) {
      if (file.isBook) {
        books++;
      } else if (!labels.contains(file.label)) {
        labels.add(file.label);
      }
    }
    if (books > 0) labels.add('$books 本书库');
    return labels;
  }

  /// 被阻断版本里的最高值（提示文案用）。
  int get newestBlockedVersion => newerMajorFiles.isEmpty
      ? 0
      : newerMajorFiles
            .map((file) => file.version)
            .reduce((a, b) => a > b ? a : b);
}

/// 启动闸门的结论：数据比程序新，必须先更新应用。
class DbVersionBlock {
  const DbVersionBlock({
    required this.appVersion,
    required this.newestDbVersion,
    required this.labels,
  });

  /// 当前程序支持的版本。
  final int appVersion;

  /// 数据里最新的版本（major 更高）。
  final int newestDbVersion;

  /// 涉及的库展示名。
  final List<String> labels;

  /// 涉及的库汇总：`书籍目录库、2 本书库`。
  String get summary => labels.isEmpty ? '用户数据' : labels.join('、');
}

/// 扫描 `user_data/` 里目录库、Mod 库与全部书库的 `user_version`。
///
/// 只读：文件头快路径（[readUserVersionOfFile]）不建连接，任一本书都读得动；
/// 读不出来的文件按「未知」跳过，绝不因为一个坏文件把启动拦下来。
Future<UserDataVersionScan> scanUserDataVersions({
  required String userDataDir,
  int appVersion = userDataDbVersion,
}) async {
  final files = <DbFileVersion>[];

  Future<void> add(
    String path, {
    required String label,
    bool isBook = false,
  }) async {
    final version = await readUserVersionOfFile(path);
    if (version == null) return;
    files.add(
      DbFileVersion(
        path: path,
        version: version,
        label: label,
        isBook: isBook,
      ),
    );
  }

  await add(
    p.join(userDataDir, AppPaths.libraryDbFileName),
    label: '书籍目录库',
  );
  await add(p.join(userDataDir, AppPaths.modsDbFileName), label: 'Mod 库');

  final booksDir = Directory(p.join(userDataDir, AppPaths.booksDirName));
  if (await booksDir.exists()) {
    final bookFiles = <File>[];
    await for (final entity in booksDir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.db')) {
        bookFiles.add(entity);
      }
    }
    bookFiles.sort((a, b) => a.path.compareTo(b.path));
    for (final file in bookFiles) {
      await add(file.path, label: '书库', isBook: true);
    }
  }

  return UserDataVersionScan(appVersion: appVersion, files: files);
}

/// 生产启动用的闸门探测：返回 `null` 表示可以正常启动。
///
/// 任何探查异常都当作「未阻断」：闸门只是提前给用户一个好看的提示，
/// 真正的版本守卫在 [openAppDatabase] 里，探查失败不该让应用起不来。
Future<DbVersionBlock?> probeDatabaseVersionBlock({
  MigrationPaths? paths,
}) async {
  try {
    final resolved = paths ?? await MigrationPaths.resolve();
    final scan = await scanUserDataVersions(userDataDir: resolved.userDataDir);
    if (!scan.blocked) return null;
    return DbVersionBlock(
      appVersion: scan.appVersion,
      newestDbVersion: scan.newestBlockedVersion,
      labels: scan.blockedLabels,
    );
  } catch (error) {
    debugPrint('[db] 版本探查失败，按未阻断处理：$error');
    return null;
  }
}
