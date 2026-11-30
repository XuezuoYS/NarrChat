import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/db_schema.dart';
import 'package:narrchat/services/storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/fakes.dart';

/// 存储管理：多库总览、图片列表、整组 zip 导出 / 导入、旧版备份清理。
///
/// R3 是"一本书一个库文件"，所以存储页按库逐个展示；导出/导入是**整组**
/// （library + mods + 全部书库 + img），不再有单库导出。
void main() {
  late TestStack stack;
  late Directory imgDir;
  late LocalStorageService service;

  setUp(() async {
    stack = await TestStack.create();
    imgDir = Directory(p.join(stack.rootDir.path, 'img_override'))
      ..createSync(recursive: true);
    service = LocalStorageService(stores: stack.stores, imgDirOverride: imgDir);
  });

  tearDown(() async {
    await stack.dispose();
  });

  void writeImage(String name, List<int> bytes, DateTime modified) {
    final file = File(p.join(imgDir.path, name))..writeAsBytesSync(bytes);
    file.setLastModifiedSync(modified);
  }

  /// 把一段 SQLite 字节的 `user_version` 改成 [version] 再读回来。
  Future<List<int>> patchUserVersion(List<int> bytes, int version) async {
    final tmp = File(
      p.join(
        stack.rootDir.path,
        'patch_${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );
    await tmp.writeAsBytes(bytes, flush: true);
    final db = await databaseFactory.openDatabase(
      tmp.path,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      await db.execute('PRAGMA user_version = $version');
    } finally {
      await db.close();
    }
    final patched = await tmp.readAsBytes();
    await tmp.delete();
    return patched;
  }

  /// 重写导出包：改目录库版本与清单里的 `schemaVersion`（造「别版本导出」的包）。
  Future<String> rewriteArchive(
    String archivePath, {
    required int libraryVersion,
    required int manifestSchemaVersion,
  }) async {
    final source = ZipDecoder().decodeBytes(File(archivePath).readAsBytesSync());
    final out = Archive();
    for (final file in source.files) {
      if (!file.isFile) continue;
      final bytes = file.content as List<int>;
      if (file.name == 'user_data/narrchat_library.db') {
        final patched = await patchUserVersion(bytes, libraryVersion);
        out.addFile(ArchiveFile(file.name, patched.length, patched));
      } else if (file.name == LocalStorageService.manifestFileName) {
        final manifest = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        manifest['schemaVersion'] = manifestSchemaVersion;
        final patched = utf8.encode(jsonEncode(manifest));
        out.addFile(ArchiveFile(file.name, patched.length, patched));
      } else {
        out.addFile(ArchiveFile(file.name, bytes.length, bytes));
      }
    }
    final target = p.join(
      stack.rootDir.path,
      'patched_${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    await File(target).writeAsBytes(ZipEncoder().encode(out), flush: true);
    return target;
  }

  test('listImages：仅列允许扩展名，按修改时间倒序', () async {
    writeImage('a.png', [1], DateTime(2025, 1, 1));
    writeImage('b.jpeg', [2], DateTime(2025, 2, 1));
    writeImage('c.txt', [3], DateTime(2025, 3, 1));

    final list = await service.listImages();

    expect(list.map((i) => i.name).toList(), ['b.jpeg', 'a.png']);
    expect(list.first.relPath, 'img/b.jpeg');
    expect(list.first.size, 1);
  });

  test('overview：五个库都登记，缺失的库 size 为 0 但仍在列表里', () async {
    await stack.seedBook(title: '书A');
    writeImage('a.png', [1, 2, 3], DateTime(2025, 1, 1));

    final overview = await service.overview();

    final ids = overview.databases.map((d) => d.id).toList();
    expect(ids, containsAll(['library', 'mods', 'cache', 'sync']));
    expect(
      overview.databases.where((d) => d.id.startsWith('book:')).length,
      1,
      reason: '一本书一个库文件',
    );
    expect(overview.bookCount, 1);
    expect(overview.imageCount, 1);
    expect(overview.imageBytes, 3);

    final library = overview.databases.firstWhere((d) => d.id == 'library');
    expect(library.exists, isTrue);
    expect(library.sizeBytes, greaterThan(0));
    expect(overview.databaseBytes, greaterThan(0));
    expect(overview.totalBytes, overview.databaseBytes + overview.imageBytes);
    expect(overview.existingDatabases.length, lessThanOrEqualTo(ids.length));
  });

  test('旧版备份：存在时登记为 legacy-backup，可单独删除', () async {
    final legacy = File(p.join(stack.paths.userDataDir, 'narrchat.db.r2.bak'))
      ..writeAsBytesSync([9, 9]);

    final before = await service.overview();
    final entry = before.databases.firstWhere((d) => d.id == 'legacy-backup');
    expect(entry.exists, isTrue);
    expect(entry.sizeBytes, 2);

    await service.deleteLegacyBackup();
    expect(legacy.existsSync(), isFalse);

    final after = await service.overview();
    expect(
      after.databases.firstWhere((d) => d.id == 'legacy-backup').exists,
      isFalse,
    );
  });

  test('exportLegacyBackup：原样复制到目标目录，保留原文件名', () async {
    final legacy = File(p.join(stack.paths.userDataDir, 'narrchat.db.r2.bak'))
      ..writeAsBytesSync([1, 2, 3]);
    // 目标目录故意不存在：导出时自建，和 exportArchive 行为一致。
    final outDir = Directory(p.join(stack.rootDir.path, 'legacy_out'));

    final target = await service.exportLegacyBackup(targetDirPath: outDir.path);

    expect(target, p.join(outDir.path, 'narrchat.db.r2.bak'));
    expect(File(target!).readAsBytesSync(), [1, 2, 3]);
    expect(legacy.existsSync(), isTrue, reason: '导出是复制，原备份留在原处');
  });

  test('exportLegacyBackup：备份不存在时返回 null，不建空目录', () async {
    final outDir = Directory(p.join(stack.rootDir.path, 'legacy_out_missing'));

    final target = await service.exportLegacyBackup(targetDirPath: outDir.path);

    expect(target, isNull);
    expect(outDir.existsSync(), isFalse);
  });

  test('exportLegacyBackup：目标目录就是备份所在目录时拒绝，原文件不动', () async {
    final legacy = File(p.join(stack.paths.userDataDir, 'narrchat.db.r2.bak'))
      ..writeAsBytesSync([4, 5, 6]);

    await expectLater(
      service.exportLegacyBackup(targetDirPath: stack.paths.userDataDir),
      throwsA(isA<LegacyBackupExportException>()),
    );

    expect(legacy.readAsBytesSync(), [4, 5, 6], reason: '复制到自身不得截断备份');
  });

  test('exportArchive：整组打包，含清单与各库文件', () async {
    final bookUuid = await stack.seedBook(title: '书A');
    // mods 库懒建：先读一次，保证导出包里确实有这个文件。
    await stack.stores.mods.list();
    await stack.seedRound(bookUuid, roundIndex: 1, aiNarrative: '正文');
    writeImage('a.png', [1, 2, 3], DateTime(2025, 1, 1));

    final outDir = Directory(p.join(stack.rootDir.path, 'out'))..createSync();
    final path = await service.exportArchive(
      targetDirPath: outDir.path,
      fileName: 'narrchat.zip',
    );

    expect(File(path).existsSync(), isTrue);
    final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    final names = archive.files.map((f) => f.name).toList();

    expect(names, contains(LocalStorageService.manifestFileName));
    expect(names, contains('user_data/narrchat_library.db'));
    expect(names, contains('user_data/img/a.png'));
    expect(
      names.any((n) => n.startsWith('user_data/books/') && n.endsWith('.db')),
      isTrue,
      reason: '每本书一个库文件',
    );
    expect(
      names.any((n) => n.startsWith('local_config/')),
      isFalse,
      reason: '默认不导出本地配置',
    );

    final manifest = jsonDecode(
      utf8.decode(
        archive.files
            .firstWhere((f) => f.name == LocalStorageService.manifestFileName)
            .content as List<int>,
      ),
    ) as Map<String, dynamic>;
    expect(manifest['formatVersion'], LocalStorageService.archiveFormatVersion);
    expect(manifest['schemaVersion'], isNotNull);
    expect(manifest['bookCount'], 1);
  });

  test('exportArchive：includeLocalConfig 时带上本地配置目录', () async {
    await stack.seedBook();
    File(p.join(stack.paths.localConfigDir, 'app_settings.json'))
        .writeAsStringSync('{}');

    final outDir = Directory(p.join(stack.rootDir.path, 'out2'))..createSync();
    final path = await service.exportArchive(
      targetDirPath: outDir.path,
      fileName: 'narrchat.zip',
      includeLocalConfig: true,
    );

    final names = ZipDecoder()
        .decodeBytes(File(path).readAsBytesSync())
        .files
        .map((f) => f.name)
        .toList();
    expect(names.any((n) => n.startsWith('local_config/')), isTrue);
  });

  test('importArchive：导出的包能整组还原到另一套存储', () async {
    final bookUuid = await stack.seedBook(title: '要还原的书');
    await stack.seedRound(bookUuid, roundIndex: 1, aiNarrative: '还原后可见');
    writeImage('a.png', [7, 8], DateTime(2025, 1, 1));

    final outDir = Directory(p.join(stack.rootDir.path, 'out3'))..createSync();
    final archivePath = await service.exportArchive(
      targetDirPath: outDir.path,
      fileName: 'narrchat.zip',
    );

    final target = await TestStack.create(prefix: 'narrchat_import_');
    addTearDown(target.dispose);
    final targetService = LocalStorageService(stores: target.stores);

    final result = await targetService.importArchive(archivePath: archivePath);

    expect(result.ok, isTrue, reason: result.message);
    expect(result.restoredFiles, greaterThan(0));

    // 注意：这里断言的是**信源层**（library.books + 书库文件），不是
    // `repos.books.listBooks()`。后者读的是 library_cache 副本，而导入只替换
    // user_data/，缓存库是本地数据不随包走 —— 见汇报里「导入后缓存未重建」缺口。
    final libraryRows = await target.stores.library.books();
    expect(libraryRows.map((b) => b.title), contains('要还原的书'));

    final bookUuidAfterImport = libraryRows
        .firstWhere((b) => b.title == '要还原的书')
        .bookUuid;
    final loaded = await target.repos.books.loadBook(bookUuidAfterImport);
    expect(loaded, isNotNull, reason: '书库文件与库名都对得上才能打开');
    final chain = await target.repos.rounds.loadChain(bookUuidAfterImport);
    expect(chain.rounds.single.aiNarrative, '还原后可见');
  });

  test('importArchive：不是 zip / 缺清单时给失败结果，不抛异常', () async {
    final bad = File(p.join(stack.rootDir.path, 'bad.zip'))
      ..writeAsBytesSync([1, 2, 3]);
    final result = await service.importArchive(archivePath: bad.path);
    expect(result.ok, isFalse);
    expect(result.message, isNotEmpty);

    final missing = await service.importArchive(
      archivePath: p.join(stack.rootDir.path, 'nope.zip'),
    );
    expect(missing.ok, isFalse);
    expect(missing.message, isNotEmpty);
  });

  test('importArchive：包里数据 major 更高时拒绝，给下载页且不动本地', () async {
    await stack.seedBook(title: '包里的书');
    final outDir = Directory(p.join(stack.rootDir.path, 'out_newer'))
      ..createSync();
    final archivePath = await service.exportArchive(
      targetDirPath: outDir.path,
      fileName: 'narrchat.zip',
    );
    final patched = await rewriteArchive(
      archivePath,
      libraryVersion: 40005,
      manifestSchemaVersion: 40005,
    );

    final target = await TestStack.create(prefix: 'narrchat_import_newer_');
    addTearDown(target.dispose);
    final result = await LocalStorageService(
      stores: target.stores,
    ).importArchive(archivePath: patched);

    expect(result.ok, isFalse);
    expect(result.needsAppUpdate, isTrue);
    expect(result.message, contains('请先更新应用'));
    expect(result.downloadUrl, contains('/releases'));
    expect(
      await target.stores.library.books(),
      isEmpty,
      reason: '拒绝时一个文件都不落地',
    );
  });

  test('importArchive：旧版本包照常导入，打开时自动升级到当前版本', () async {
    final bookUuid = await stack.seedBook(title: '旧包里的书');
    final outDir = Directory(p.join(stack.rootDir.path, 'out_older'))
      ..createSync();
    final archivePath = await service.exportArchive(
      targetDirPath: outDir.path,
      fileName: 'narrchat.zip',
    );
    final patched = await rewriteArchive(
      archivePath,
      libraryVersion: 27,
      manifestSchemaVersion: 27,
    );

    final target = await TestStack.create(prefix: 'narrchat_import_old_');
    addTearDown(target.dispose);
    final result = await LocalStorageService(
      stores: target.stores,
    ).importArchive(archivePath: patched);

    expect(result.ok, isTrue, reason: result.message);
    final rows = await target.stores.library.books();
    expect(rows.map((row) => row.bookUuid), [bookUuid]);
    expect(
      await target.stores.library.databaseVersion(),
      userDataDbVersion,
      reason: '旧编号数据在打开时自动升级成当前版本',
    );
  });
}
