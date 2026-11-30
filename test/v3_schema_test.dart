import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/book_db.dart';
import 'package:narrchat/database/book_store.dart';
import 'package:narrchat/database/cache_store.dart';
import 'package:narrchat/database/db_open.dart';
import 'package:narrchat/database/db_schema.dart';
import 'package:narrchat/database/db_version.dart';
import 'package:narrchat/database/library_store.dart';
import 'package:narrchat/database/mods_store.dart';
import 'package:narrchat/database/sync_store.dart';
import 'package:narrchat/models/book_meta.dart';
import 'package:narrchat/models/bookmark.dart';
import 'package:narrchat/models/branch.dart';
import 'package:narrchat/models/mod.dart';
import 'package:narrchat/models/round_generation.dart';
import 'package:narrchat/models/world_book_row.dart';
import 'package:narrchat/utils/timestamp_format.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// R3 存储层回归测试：五个库的 DDL、版本号、单行表约束、写入归一化与白名单。
///
/// 这些用例只用临时目录里的真实 sqlite 文件（`sqflite_common_ffi`），
/// 不触碰真实用户目录，也不依赖任何平台插件。
void main() {
  final tempDirs = <Directory>[];

  String newTempPath(String prefix, String fileName) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    tempDirs.add(dir);
    return p.join(dir.path, fileName);
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDownAll(() async {
    for (final dir in tempDirs) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // 清理失败不影响结论。
      }
    }
    tempDirs.clear();
  });

  Future<List<String>> columnsOf(Database db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.map((c) => c['name'] as String).toList();
  }

  group('时间戳格式', () {
    test('定长毫秒 UTC，可直接按字典序比较', () {
      final t = DateTime.utc(2026, 3, 4, 5, 6, 7, 89);
      expect(formatTimestamp(t), '2026-03-04T05:06:07.089Z');
      expect(formatTimestamp(t).length, 24);
      final later = DateTime.utc(2026, 3, 4, 5, 6, 7, 890);
      expect(
        formatTimestamp(later).compareTo(formatTimestamp(t)),
        greaterThan(0),
      );
    });

    test('本地时间先转 UTC 再格式化', () {
      final local = DateTime.utc(2026, 1, 1, 0, 0, 0, 0).toLocal();
      expect(formatTimestamp(local), '2026-01-01T00:00:00.000Z');
    });

    test('解析只接受定长格式，脏数据返回 null', () {
      expect(
        parseTimestamp('2026-03-04T05:06:07.089Z'),
        DateTime.utc(2026, 3, 4, 5, 6, 7, 89),
      );
      expect(parseTimestamp('2026-03-04T05:06:07Z'), isNull);
      expect(parseTimestamp('2026-03-04 05:06:07'), isNull);
      expect(parseTimestamp(1720000000000), isNull);
      expect(parseTimestamp(null), isNull);
    });
  });

  group('narrchat_library.db', () {
    /// 造一个 v22 的目录库；[withRoundColumn] = true 模拟「列已加、user_version
    /// 还停在 22」的遗留状态（升级必须跳过重复加列）。
    Future<void> createV22Library(
      String path, {
      bool withRoundColumn = false,
      List<Map<String, Object?>> rows = const [],
    }) async {
      final old = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 22,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE meta (
                master_uuid      TEXT PRIMARY KEY,
                database_version INTEGER NOT NULL
              )
            ''');
            await db.execute(
              withRoundColumn
                  ? '''
              CREATE TABLE books (
                book_uuid           TEXT PRIMARY KEY,
                title               TEXT NOT NULL,
                deleted_at          TEXT,
                deleted_round_index INTEGER
              )
            '''
                  : '''
              CREATE TABLE books (
                book_uuid  TEXT PRIMARY KEY,
                title      TEXT NOT NULL,
                deleted_at TEXT
              )
            ''',
            );
            await db.insert('meta', {
              'master_uuid': 'master-1',
              'database_version': 22,
            });
            for (final row in rows) {
              await db.insert('books', row);
            }
          },
        ),
      );
      await old.close();
    }

    test('建库：表齐全 / user_version 3.5（30005） / meta 单行 / 目录读写与墓碑过滤', () async {
      final path = newTempPath('v3_library_', 'narrchat_library.db');
      final store = LibraryDb(pathOverride: path);

      expect(await store.masterUuid(), isNotEmpty);
      expect(await store.databaseVersion(), userDataDbVersion);
      expect(userDataDbVersion, 30005);
      expect(DbVersion.tryParse(userDataDbVersion)!.label, '3.5');

      await store.putBook(const LibraryBookRow(bookUuid: 'b1', title: '甲'));
      await store.putBook(const LibraryBookRow(bookUuid: 'b2', title: '乙'));
      expect((await store.books()).map((e) => e.bookUuid), ['b1', 'b2']);

      await store.setTitle('b1', '甲改');
      expect((await store.book('b1'))!.title, '甲改');

      await store.setDeletedAt('b1', DateTime.utc(2026, 5, 1), roundIndex: 7);
      expect((await store.books()).map((e) => e.bookUuid), ['b2']);
      expect((await store.books(includeDeleted: true)).map((e) => e.bookUuid), [
        'b1',
        'b2',
      ]);
      expect((await store.book('b1'))!.isDeleted, isTrue);
      expect((await store.book('b1'))!.deletedRoundIndex, 7);

      await store.setDeletedAt('b1', null);
      expect((await store.books()).map((e) => e.bookUuid), ['b1', 'b2']);
      expect((await store.book('b1'))!.deletedRoundIndex, isNull);
      await store.removeBook('b2');
      expect((await store.books()).map((e) => e.bookUuid), ['b1']);

      await store.close();

      // 重新打开：master_uuid 不变（它是一次生成、终生稳定的身份）。
      final reopened = LibraryDb(pathOverride: path);
      final master = await reopened.masterUuid();
      expect(master, isNotEmpty);
      await reopened.close();
    });

    test('v22 库升级：补 deleted_round_index，旧墓碑保留为 NULL', () async {
      final path = newTempPath('v3_library_upgrade_', 'narrchat_library.db');
      await createV22Library(
        path,
        rows: [
          {'book_uuid': 'live', 'title': '活书'},
          {
            'book_uuid': 'gone',
            'title': '删书',
            'deleted_at': '2026-01-01T00:00:00.000Z',
          },
        ],
      );

      final store = LibraryDb(pathOverride: path);
      final rows = await store.books(includeDeleted: true);
      expect(await store.databaseVersion(), userDataDbVersion);
      expect(rows.map((row) => row.bookUuid).toList(), ['gone', 'live']);
      final gone = rows.singleWhere((row) => row.bookUuid == 'gone');
      expect(gone.isDeleted, isTrue);
      expect(gone.deletedRoundIndex, isNull, reason: '老墓碑没有轮号');
      await store.close();

      final db = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createLibrarySchema,
      );
      expect(await columnsOf(db, 'books'), [
        'book_uuid',
        'title',
        'deleted_at',
        'deleted_round_index',
      ]);
      await db.close();

      final reopened = LibraryDb(pathOverride: path);
      await reopened.setDeletedAt(
        'gone',
        DateTime.utc(2026, 5, 1),
        roundIndex: 12,
      );
      expect((await reopened.book('gone'))!.deletedRoundIndex, 12);
      await reopened.setDeletedAt('gone', null);
      expect((await reopened.book('gone'))!.deletedRoundIndex, isNull);
      await reopened.close();
    });

    test('v22 库已带 deleted_round_index：升级跳过加列，不报 duplicate column', () async {
      final path = newTempPath('v3_library_upgrade2_', 'narrchat_library.db');
      await createV22Library(
        path,
        withRoundColumn: true,
        rows: [
          {
            'book_uuid': 'gone',
            'title': '删书',
            'deleted_at': '2026-01-01T00:00:00.000Z',
            'deleted_round_index': 5,
          },
        ],
      );

      final store = LibraryDb(pathOverride: path);
      expect(await store.databaseVersion(), userDataDbVersion);
      expect((await store.book('gone'))!.deletedRoundIndex, 5);
      await store.close();
    });

    test('表结构与列顺序符合文档', () async {
      final path = newTempPath('v3_library_schema_', 'narrchat_library.db');
      final store = LibraryDb(pathOverride: path);
      await store.masterUuid();
      final db = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createLibrarySchema,
      );
      expect(await columnsOf(db, 'books'), [
        'book_uuid',
        'title',
        'deleted_at',
        'deleted_round_index',
      ]);
      expect(await columnsOf(db, 'meta'), ['master_uuid', 'database_version']);
      expect(await readUserVersion(db), userDataDbVersion);
      await db.close();
      await store.close();
    });
  });

  group('narrchat_mods.db', () {
    test('主键别名：mod_uuid ↔ Mod.uuid，软删后不出现', () async {
      final path = newTempPath('v3_mods_', 'narrchat_mods.db');
      final store = ModsDb(pathOverride: path, masterUuidOverride: 'master-1');

      expect(await store.masterUuid(), 'master-1');

      await store.upsert(
        Mod(
          uuid: 'm1',
          name: '甲',
          worldBookEntries: const [
            ModWorldBookEntry(keyword: '龙', content: '很凶'),
          ],
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
      );

      final got = await store.get('m1');
      expect(got, isNotNull);
      expect(got!.uuid, 'm1');
      expect(got.name, '甲');
      expect(got.worldBookEntries.single.keyword, '龙');

      expect((await store.list()).map((e) => e.uuid), ['m1']);
      await store.setDeletedAt('m1', DateTime.utc(2026, 2, 1));
      expect(await store.list(), isEmpty);
      expect(await store.get('m1'), isNull);
      expect((await store.list(includeDeleted: true)).single.uuid, 'm1');

      await store.setDeletedAt('m1', null);
      expect((await store.list()).single.uuid, 'm1');
      await store.hardDelete('m1');
      expect(await store.list(includeDeleted: true), isEmpty);
      await store.close();
    });

    /// 造一个 v25 的 Mod 库（没有 v26 的三个提示词列）。
    ///
    /// [withPromptColumns] = true 时造出「列已加、版本还是 25」的遗留状态
    /// （3.0 打开过 v26 库后把版本写回头）。
    Future<void> createV25ModsDb(
      String path, {
      bool withPromptColumns = false,
      int userVersion = 25,
    }) async {
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await db.execute(
        'CREATE TABLE meta (master_uuid TEXT PRIMARY KEY, '
        'database_version INTEGER NOT NULL)',
      );
      await db.execute('''
        CREATE TABLE mods (
          mod_uuid      TEXT PRIMARY KEY,
          name          TEXT NOT NULL,
          description   TEXT DEFAULT '',
          pre_prompt    TEXT DEFAULT '',
          post_prompt   TEXT DEFAULT '',
          system_prompt TEXT DEFAULT '',
          world_book    TEXT DEFAULT '',
          created_at    TEXT NOT NULL,
          updated_at    TEXT NOT NULL,
          deleted_at    TEXT
          ${withPromptColumns ? ", system_must TEXT NOT NULL DEFAULT '', system_setting TEXT NOT NULL DEFAULT '', system_writing_style TEXT NOT NULL DEFAULT ''" : ''}
        )
      ''');
      await db.insert('meta', {
        'master_uuid': 'master-old',
        'database_version': 25,
      });
      await db.insert('mods', {
        'mod_uuid': 'm-old',
        'name': '老 Mod',
        'description': '老简介',
        'pre_prompt': '老前置',
        'post_prompt': '老后置',
        'system_prompt': '老通用约束',
        'world_book': '[]',
        'created_at': '2026-01-01T00:00:00.000Z',
        'updated_at': '2026-01-02T00:00:00.000Z',
      });
      await db.execute('PRAGMA user_version = $userVersion');
      await db.close();
    }

    test('v26 建库：七列齐全、版本 26、三列默认空', () async {
      final path = newTempPath('v3_mods26_', 'narrchat_mods.db');
      final store = ModsDb(pathOverride: path, masterUuidOverride: 'm');
      await store.upsert(const Mod(uuid: 'm1', name: '甲'));

      final raw = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await columnsOf(raw, 'mods'), containsAll(<String>[
        'system_prompt',
        'system_setting',
        'system_writing_style',
        'system_must',
        'world_book',
      ]));
      expect(await readUserVersion(raw), userDataDbVersion);
      final row = (await raw.query('mods')).single;
      expect(row['system_must'], '');
      expect(row['system_setting'], '');
      expect(row['system_writing_style'], '');
      await raw.close();
      await store.close();
    });

    test('v25 → v26：补三列、旧数据不动、重复打开幂等', () async {
      final path = newTempPath('v3_mods_up_', 'narrchat_mods.db');
      await createV25ModsDb(path);

      final store = ModsDb(pathOverride: path, masterUuidOverride: 'm');
      final old = await store.get('m-old');
      expect(old, isNotNull);
      expect(old!.name, '老 Mod');
      expect(old.prePrompt, '老前置');
      expect(old.systemPrompt, '老通用约束');
      expect(old.systemMust, '');
      expect(old.systemSetting, '');
      expect(old.systemWritingStyle, '');
      await store.close();

      final raw = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await readUserVersion(raw), userDataDbVersion);
      expect(await columnsOf(raw, 'mods'), contains('system_must'));
      final row = (await raw.query('mods')).single;
      expect(row['name'], '老 Mod');
      expect(row['system_must'], '');
      await raw.close();

      // 再开一次：幂等，不会 duplicate column。
      final again = ModsDb(pathOverride: path, masterUuidOverride: 'm');
      expect((await again.get('m-old'))!.name, '老 Mod');
      await again.close();
    });

    test('降级预检：版本 25 但新列已存在 → downgraded，其余情况为假', () async {
      final plain = newTempPath('v3_mods_pre_', 'narrchat_mods.db');
      await createV25ModsDb(plain);
      final plainStore = ModsDb(pathOverride: plain, masterUuidOverride: 'm');
      expect(await plainStore.downgraded(), isFalse);
      await plainStore.close();

      final damaged = newTempPath('v3_mods_dmg_', 'narrchat_mods.db');
      await createV25ModsDb(damaged, withPromptColumns: true);
      final damagedStore = ModsDb(
        pathOverride: damaged,
        masterUuidOverride: 'm',
      );
      expect(await damagedStore.downgraded(), isTrue);
      // 预检不改库：版本仍是 25（真正打开后才升级）。
      await damagedStore.close();
      final raw = await databaseFactory.openDatabase(
        damaged,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await readUserVersion(raw), 25);
      await raw.close();

      final fresh = newTempPath('v3_mods_new_', 'narrchat_mods.db');
      final freshStore = ModsDb(pathOverride: fresh, masterUuidOverride: 'm');
      await freshStore.masterUuid();
      expect(await freshStore.downgraded(), isFalse);
      await freshStore.close();
    });

    test('库版本同 major 更高 minor：直接兼容使用，不回写版本号', () async {
      final path = newTempPath('v3_mods_compat_', 'narrchat_mods.db');
      await createV25ModsDb(path, userVersion: 30006);

      final store = ModsDb(pathOverride: path, masterUuidOverride: 'm');
      expect(await store.masterUuid(), 'master-old', reason: '更高 minor 照常可读');
      await store.close();

      final raw = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await readUserVersion(raw), 30006, reason: '绝不把版本写低');
      final meta = (await raw.query('meta')).single;
      expect(meta['database_version'], 25, reason: '版本镜像也不回写');
      await raw.close();
    });

    test('库版本 major 更高：拒绝打开（明确报错，不静默降级）', () async {
      final path = newTempPath('v3_mods_newer_', 'narrchat_mods.db');
      await createV25ModsDb(path, userVersion: 40005);

      final store = ModsDb(pathOverride: path, masterUuidOverride: 'm');
      await expectLater(
        store.masterUuid(),
        throwsA(isA<DbVersionTooNewException>()),
      );
      await store.close();

      // 拒绝后文件保持原样：版本没被写低，数据也没动。
      final raw = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      expect(await readUserVersion(raw), 40005);
      await raw.close();
    });
  });

  group('narrbook_<uuid>.db', () {
    late String path;

    BookMeta sampleMeta(String uuid) => BookMeta(
      bookUuid: uuid,
      masterUuid: 'master-1',
      title: '测试书',
      category: '分类',
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
      historyRounds: 3,
      memorySummaryRounds: 2,
    );

    /// 造一个 v23 的书库：`book_meta` 还没有 `book_cover_img`。
    ///
    /// [withCoverColumn] = true 模拟「列已加、user_version 还停在 23」的遗留状态
    /// （升级必须跳过重复加列），与目录库的 v22 用例同一套路。
    Future<void> createV23Book(
      String path, {
      bool withCoverColumn = false,
      String? cover,
    }) async {
      final old = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 23,
          onCreate: (db, version) async {
            final coverColumn = withCoverColumn
                ? ',\n                book_cover_img TEXT'
                : '';
            await db.execute('''
              CREATE TABLE book_meta (
                master_uuid            TEXT NOT NULL,
                database_version       INTEGER NOT NULL,
                book_uuid              TEXT PRIMARY KEY,
                title                  TEXT NOT NULL,
                category               TEXT DEFAULT '',
                created_at             TEXT NOT NULL,
                updated_at             TEXT NOT NULL,
                base_setting           TEXT DEFAULT '',
                writing_requirements   TEXT DEFAULT '',
                writing_style          TEXT DEFAULT '',
                global_pre_prompt      TEXT DEFAULT '',
                global_post_prompt     TEXT DEFAULT '',
                history_rounds         INTEGER NOT NULL DEFAULT 1,
                memory_summary_rounds  INTEGER NOT NULL DEFAULT 0,
                role_hierarchy         TEXT DEFAULT '',
                role_hierarchy_detail  TEXT DEFAULT ''$coverColumn
              )
            ''');
            await db.insert('book_meta', {
              'master_uuid': 'master-1',
              'database_version': 23,
              'book_uuid': 'b1',
              'title': '老书',
              'created_at': '2026-01-01T00:00:00.000Z',
              'updated_at': '2026-01-02T00:00:00.000Z',
              if (withCoverColumn) 'book_cover_img': cover,
            });
          },
        ),
      );
      await old.close();
    }

    test('建库：六张表齐全，book_meta 单行且可读回', () async {
      path = newTempPath('v3_book_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: sampleMeta('b1'),
        pathOverride: path,
      );

      final meta = await book.meta.read();
      expect(meta.bookUuid, 'b1');
      expect(meta.title, '测试书');
      expect(meta.category, '分类');
      expect(meta.historyRounds, 3);
      expect(meta.memorySummaryRounds, 2);
      expect(meta.masterUuid, 'master-1');

      final db = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createBookSchema,
      );
      expect(await readUserVersion(db), userDataDbVersion);
      final metaColumns = await columnsOf(db, 'book_meta');
      expect(metaColumns.take(8), [
        'master_uuid',
        'database_version',
        'book_uuid',
        'title',
        'category',
        'created_at',
        'updated_at',
        'base_setting',
      ]);
      expect(metaColumns.last, 'book_cover_img', reason: 'v24 新加的封面列在表尾');
      final stackColumns = await columnsOf(db, 'round_stack');
      expect(stackColumns.take(8), [
        'uuid',
        'father_uuid',
        'branch_uuid',
        'round_index',
        'round_serial_num',
        'is_using',
        'operated_at',
        'message_status',
      ]);
      expect(stackColumns.sublist(stackColumns.length - 4), [
        'subagent_model_name',
        'subagent_tokens_in',
        'subagent_tokens_out',
        'subagent_cached_tokens_in',
      ], reason: 'v25 子模型统计四列必须在表尾');
      expect((await columnsOf(db, 'branches')).take(6), [
        'branch_uuid',
        'father_row',
        'father_row_index',
        'father_branch',
        'branch_name',
        'father_row_shot',
      ]);
      expect(await columnsOf(db, 'bookmarks'), [
        'uuid',
        'created_at',
        'description',
      ]);
      final tableNames = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%'",
      )).map((row) => row['name'] as String).toSet();
      expect(tableNames, containsAll(const [
        'book_meta',
        'world_book_entries',
        'use_mods',
        'round_stack',
        'branches',
        'bookmarks',
      ]));
      await db.close();
      await book.close();
    });

    test('身份校验：文件名与 book_uuid 不符 / 文件不存在都拒绝打开', () async {
      final createPath = newTempPath('v3_book_id_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: sampleMeta('b1'),
        pathOverride: createPath,
      );
      await book.close();

      await expectLater(
        BookDb.open(bookUuid: 'b2', pathOverride: createPath),
        throwsA(isA<DbIntegrityException>()),
      );
      await expectLater(
        BookDb.open(
          bookUuid: 'nope',
          pathOverride: p.join(p.dirname(createPath), 'narrbook_nope.db'),
        ),
        throwsA(isA<DbIntegrityException>()),
      );
    });

    test('v23 书库升级：补 book_cover_img，老书封面保持 NULL 且立即可写', () async {
      final path = newTempPath('v3_book_upgrade_', 'narrbook_b1.db');
      await createV23Book(path);

      final book = await BookDb.open(bookUuid: 'b1', pathOverride: path);
      final migrated = await book.meta.read();
      expect(migrated.bookCoverImg, isNull, reason: '老书没有自定义封面');
      await book.meta.writeSettings(
        migrated.copyWith(bookCoverImg: 'img/new.png'),
      );
      expect((await book.meta.read()).bookCoverImg, 'img/new.png');
      await book.close();

      final db = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createBookSchema,
      );
      expect(await columnsOf(db, 'book_meta'), contains('book_cover_img'));
      expect(await readUserVersion(db), userDataDbVersion);
      final row = (await db.query('book_meta')).single;
      expect(row['database_version'], userDataDbVersion, reason: '版本镜像跟着升级');
      expect(row['title'], '老书');
      await db.close();
    });

    test('v23 库已带 book_cover_img：升级跳过加列，不报 duplicate column', () async {
      final path = newTempPath('v3_book_upgrade2_', 'narrbook_b1.db');
      await createV23Book(path, withCoverColumn: true, cover: 'img/old.png');

      final book = await BookDb.open(bookUuid: 'b1', pathOverride: path);
      expect((await book.meta.read()).bookCoverImg, 'img/old.png');
      await book.close();
    });

    test('v24 书库升级：round_stack 补子模型四列，老行全 NULL 且重复升级幂等', () async {
      final path = newTempPath('v3_book_upgrade_v25_', 'narrbook_b1.db');
      final old = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 24,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE book_meta (
                master_uuid            TEXT NOT NULL,
                database_version       INTEGER NOT NULL,
                book_uuid              TEXT PRIMARY KEY,
                title                  TEXT NOT NULL,
                category               TEXT DEFAULT '',
                created_at             TEXT NOT NULL,
                updated_at             TEXT NOT NULL,
                base_setting           TEXT DEFAULT '',
                writing_requirements   TEXT DEFAULT '',
                writing_style          TEXT DEFAULT '',
                global_pre_prompt      TEXT DEFAULT '',
                global_post_prompt     TEXT DEFAULT '',
                history_rounds         INTEGER NOT NULL DEFAULT 1,
                memory_summary_rounds  INTEGER NOT NULL DEFAULT 0,
                role_hierarchy         TEXT DEFAULT '',
                role_hierarchy_detail  TEXT DEFAULT '',
                book_cover_img         TEXT
              )
            ''');
            await db.insert('book_meta', {
              'master_uuid': 'master-1',
              'database_version': 24,
              'book_uuid': 'b1',
              'title': '老书',
              'created_at': '2026-01-01T00:00:00.000Z',
              'updated_at': '2026-01-02T00:00:00.000Z',
              'book_cover_img': 'img/old.png',
            });
            await db.execute('''
              CREATE TABLE round_stack (
                uuid               TEXT PRIMARY KEY,
                father_uuid        TEXT,
                branch_uuid        TEXT DEFAULT '',
                round_index        INTEGER NOT NULL,
                round_serial_num   INTEGER NOT NULL,
                is_using           INTEGER NOT NULL,
                operated_at        TEXT NOT NULL,
                message_status     TEXT DEFAULT '',
                message            TEXT DEFAULT '',
                model_name         TEXT DEFAULT '',
                tokens_in          INTEGER,
                tokens_cached_in   INTEGER,
                tokens_out         INTEGER,
                raw_response       TEXT DEFAULT '',
                user_input         TEXT DEFAULT '',
                ai_narrative       TEXT DEFAULT '',
                world_state        TEXT DEFAULT '',
                character_state    TEXT DEFAULT '',
                memory_summary     TEXT DEFAULT '',
                current_time       TEXT DEFAULT '',
                recommended_action TEXT DEFAULT '',
                user_images        TEXT NOT NULL DEFAULT '[]',
                ai_images          TEXT NOT NULL DEFAULT '[]'
              )
            ''');
            await db.insert('round_stack', {
              'uuid': 'g-old',
              'branch_uuid': '',
              'round_index': 1,
              'round_serial_num': 1,
              'is_using': 1,
              'operated_at': '2026-01-02T03:04:05.006Z',
              'user_input': '旧输入',
              'ai_narrative': '旧正文',
              'user_images': '[]',
              'ai_images': '[]',
            });
          },
        ),
      );
      await old.close();

      final book = await BookDb.open(bookUuid: 'b1', pathOverride: path);
      expect((await book.meta.read()).bookCoverImg, 'img/old.png');

      // 迁移后旧行四列全 NULL（不是空串）。
      final oldRow = (await book.rounds.generation('g-old'))!;
      expect(oldRow.userInput, '旧输入');
      expect(oldRow.subagentModelName, isEmpty);
      expect(oldRow.subagentTokensIn, isNull);
      expect(oldRow.subagentTokensOut, isNull);
      expect(oldRow.subagentCachedTokensIn, isNull);

      // 迁移后的库可以正常写入新字段并读回。
      await book.rounds.insert(
        RoundGeneration(
          meta: RoundMeta(
            uuid: 'g-new',
            roundIndex: 2,
            roundSerialNum: 1,
            isUsing: true,
            operatedAt: DateTime.utc(2026, 2, 1),
          ),
          userInput: '新输入',
          aiNarrative: '新正文',
          subagentModelName: 'deepseek-v4-pro',
          subagentTokensIn: 11,
          subagentTokensOut: 22,
          subagentCachedTokensIn: 7,
        ),
      );
      final newRow = (await book.rounds.generation('g-new'))!;
      expect(newRow.subagentModelName, 'deepseek-v4-pro');
      expect(newRow.subagentTokensIn, 11);
      expect(newRow.subagentTokensOut, 22);
      expect(newRow.subagentCachedTokensIn, 7);
      await book.close();

      var raw = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createBookSchema,
      );
      final columns = await columnsOf(raw, 'round_stack');
      expect(columns.sublist(columns.length - 4), [
        'subagent_model_name',
        'subagent_tokens_in',
        'subagent_tokens_out',
        'subagent_cached_tokens_in',
      ]);
      expect(await readUserVersion(raw), userDataDbVersion);
      expect(
        (await raw.query('book_meta')).single['database_version'],
        userDataDbVersion,
      );
      final nulls = (await raw.query(
        'round_stack',
        where: 'uuid = ?',
        whereArgs: ['g-old'],
      )).single;
      expect(nulls['subagent_model_name'], isNull);
      expect(nulls['subagent_tokens_in'], isNull);
      expect(nulls['subagent_tokens_out'], isNull);
      expect(nulls['subagent_cached_tokens_in'], isNull);

      // 模拟「列已加、user_version 回退到 24」：再升一次不得 duplicate column。
      await raw.execute('PRAGMA user_version = 24');
      await raw.close();
      final reupgraded = await BookDb.open(bookUuid: 'b1', pathOverride: path);
      expect(
        (await reupgraded.rounds.generation('g-new'))!.subagentModelName,
        'deepseek-v4-pro',
      );
      await reupgraded.close();
    });

    test('v26 书库升级：补 bookmarks 表，老数据不动且重复升级幂等', () async {
      final path = newTempPath('v3_book_upgrade_v27_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: sampleMeta('b1'),
        pathOverride: path,
      );
      await book.rounds.insert(
        RoundGeneration(
          meta: RoundMeta(
            uuid: 'g1',
            roundIndex: 1,
            roundSerialNum: 1,
            isUsing: true,
            operatedAt: DateTime.utc(2026, 1, 1),
          ),
          aiNarrative: '旧正文',
        ),
      );
      await book.close();

      // 模拟 v26 文件：没有 bookmarks 表，user_version 回退到 26。
      final raw = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await raw.execute('DROP TABLE bookmarks');
      await raw.execute('PRAGMA user_version = 26');
      await raw.close();

      final upgraded = await BookDb.open(bookUuid: 'b1', pathOverride: path);
      expect((await upgraded.rounds.generation('g1'))!.aiNarrative, '旧正文');
      expect(await upgraded.bookmarks.list(), isEmpty);
      final inserted = await upgraded.bookmarks.upsert(
        Bookmark(
          uuid: 'g1',
          createdAt: DateTime.utc(2026, 2, 1),
          description: '好段落',
        ),
      );
      expect(inserted, isTrue);
      final entries = await upgraded.bookmarks.listEntries();
      expect(entries.single.roundIndex, 1);
      expect(entries.single.description, '好段落');
      await upgraded.close();

      final db = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createBookSchema,
      );
      expect(await columnsOf(db, 'bookmarks'), [
        'uuid',
        'created_at',
        'description',
      ]);
      expect(await readUserVersion(db), userDataDbVersion);
      expect(
        (await db.query('book_meta')).single['database_version'],
        userDataDbVersion,
      );
      await db.close();

      // 版本回退后再开一次：`CREATE TABLE IF NOT EXISTS` 幂等，书签不丢。
      final againRaw = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await againRaw.execute('PRAGMA user_version = 26');
      await againRaw.close();
      final reopened = await BookDb.open(bookUuid: 'b1', pathOverride: path);
      expect((await reopened.bookmarks.list()).single.description, '好段落');
      await reopened.close();
    });

    test('封面列：新书为 NULL，写入能读回，清空回到 NULL', () async {
      final path = newTempPath('v3_book_cover_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: sampleMeta('b1'),
        pathOverride: path,
      );
      expect((await book.meta.read()).bookCoverImg, isNull, reason: '新书没有封面');

      await book.meta.writeSettings(
        (await book.meta.read()).copyWith(bookCoverImg: 'img/cover.png'),
      );
      expect((await book.meta.read()).bookCoverImg, 'img/cover.png');

      // 只改别的设置列时封面跟着模型拷贝走，不能被 NULL 覆盖。
      await book.meta.writeSettings(
        (await book.meta.read()).copyWith(title: '改过名'),
      );
      final renamed = await book.meta.read();
      expect(renamed.title, '改过名');
      expect(renamed.bookCoverImg, 'img/cover.png');

      await book.meta.writeSettings(
        (await book.meta.read()).copyWith(clearBookCoverImg: true),
      );
      expect((await book.meta.read()).bookCoverImg, isNull);
      await book.close();

      // 库里落的是真正的 NULL，不是空串。
      final db = await openAppDatabase(
        path: path,
        version: userDataDbVersion,
        onCreate: createBookSchema,
      );
      final raw = await db.rawQuery(
        'SELECT book_cover_img AS v FROM book_meta',
      );
      expect(raw.single['v'], isNull);
      await db.close();
    });

    test('轮次：插入时同组归一化 / 轻量索引带图片标记 / 区间取正文', () async {
      final bookPath = newTempPath('v3_book_rounds_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: sampleMeta('b1'),
        pathOverride: bookPath,
      );

      RoundGeneration gen(
        String uuid,
        int index, {
        bool using = true,
        String father = '',
        List<String> images = const [],
      }) {
        return RoundGeneration(
          meta: RoundMeta(
            uuid: uuid,
            fatherUuid: father.isEmpty ? null : father,
            roundIndex: index,
            roundSerialNum: 1,
            isUsing: using,
            operatedAt: DateTime.utc(2026, 1, 1),
          ),
          userInput: '问 $uuid',
          aiNarrative: '答 $uuid',
          userImages: images,
        );
      }

      await book.rounds.insert(gen('g1', 1));
      await book.rounds.insert(gen('g2', 1, images: const ['img/a.png']));
      expect(await book.rounds.count(), 2);

      final metas = await book.rounds.listMeta();
      final byId = {for (final m in metas) m.uuid: m};
      expect(byId['g1']!.isUsing, isFalse, reason: '同组只留一个 is_using');
      expect(byId['g2']!.isUsing, isTrue);
      expect(byId['g2']!.hasImages, isTrue);
      expect(byId['g1']!.hasImages, isFalse);

      // 图片引用查询：轮次附图也算「有人用」（供封面回收判断）。
      expect(await book.rounds.containsImage('img/a.png'), isTrue);
      expect(await book.rounds.containsImage('img/b.png'), isFalse);
      expect(await book.rounds.containsImage(''), isFalse);

      await book.rounds.insert(gen('g3', 2, father: 'g2'));
      final window = await book.rounds.listGenerations(
        firstRoundIndex: 2,
        lastRoundIndex: 2,
      );
      expect(window.single.uuid, 'g3');
      expect(window.single.aiNarrative, '答 g3');

      final all = await book.rounds.generations(['g1', 'g3', 'missing']);
      expect(all.map((e) => e.uuid), ['g1', 'g3']);

      await book.rounds.setUsing('g1');
      final afterSwitch = await book.rounds.listMeta();
      expect(
        afterSwitch.where((m) => m.roundIndex == 1 && m.isUsing).single.uuid,
        'g1',
      );

      await book.rounds.updateContent('g1', {'ai_narrative': '改过'});
      expect((await book.rounds.generation('g1'))!.aiNarrative, '改过');
      await expectLater(
        book.rounds.updateContent('g1', {'uuid': 'evil'}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        book.rounds.updateMeta('g1', {'round_index': 99}),
        throwsA(isA<ArgumentError>()),
      );

      await book.rounds.delete(['g1', 'g2']);
      expect(await book.rounds.count(), 1);
      await book.close();
    });

    test('正文列白名单与 RoundGeneration.contentRow 键集一致', () {
      final empty = RoundGeneration(
        meta: RoundMeta(
          uuid: 'x',
          roundIndex: 0,
          roundSerialNum: 0,
          isUsing: false,
          operatedAt: DateTime.utc(1970),
        ),
      );
      expect(
        BookDb.contentColumns,
        equals(empty.contentRow().keys.toSet()),
        reason: '加正文列时必须同时更新两处',
      );
    });

    test('分支：默认分支不入表 / 激活唯一 / 删除后为空', () async {
      final bookPath = newTempPath('v3_book_branch_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: sampleMeta('b1'),
        pathOverride: bookPath,
      );

      await book.branches.upsert(
        Branch(
          branchUuid: 'br1',
          branchName: '如果',
          fatherRow: 'g1',
          fatherRowIndex: 3,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      await book.branches.upsert(
        Branch(
          branchUuid: 'br2',
          branchName: '另一个如果',
          createdAt: DateTime.utc(2026, 1, 2),
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
      );

      await book.branches.setWorking('br1');
      expect(
        (await book.branches.list())
            .where((b) => b.branchWorking)
            .map((b) => b.branchUuid),
        ['br1'],
      );
      await book.branches.setWorking('br2');
      expect(
        (await book.branches.list())
            .where((b) => b.branchWorking)
            .map((b) => b.branchUuid),
        ['br2'],
      );
      expect((await book.branches.get('br1'))!.fatherRowIndex, 3);
      expect((await book.branches.get('br1'))!.fatherRow, 'g1');

      await expectLater(
        book.branches.upsert(Branch.defaultBranch()),
        throwsA(isA<ArgumentError>()),
        reason: '默认分支不记表',
      );
      await expectLater(
        book.branches.delete(Branch.defaultBranchUuid),
        throwsA(isA<ArgumentError>()),
        reason: '默认分支不可删除',
      );

      await book.branches.delete('br1');
      expect((await book.branches.list()).map((b) => b.branchUuid), ['br2']);
      await book.close();
    });

    test('世界书与启用 Mod：写入即刷新 book_meta.updated_at', () async {
      final bookPath = newTempPath('v3_book_aux_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: BookMeta(
          bookUuid: 'b1',
          masterUuid: 'master-1',
          title: 't',
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        pathOverride: bookPath,
      );

      expect((await book.meta.read()).updatedAt, DateTime.utc(2026, 1, 1));

      await book.worldBook.upsert(
        WorldBookRow(
          uuid: 'w1',
          keyword: '龙, 蛇',
          content: '爬行类',
          isUsing: true,
          createdAt: DateTime.utc(2026, 2, 1),
          updatedAt: DateTime.utc(2026, 2, 1),
        ),
      );
      final rows = await book.worldBook.list();
      expect(rows.single.keywords, ['龙', '蛇']);

      await book.useMods.replaceAll(const [
        UseModRow(modUuid: 'preset::a', sortOrder: 0),
        UseModRow(modUuid: 'm1', sortOrder: 1),
      ]);
      expect((await book.useMods.list()).map((e) => e.modUuid), [
        'preset::a',
        'm1',
      ]);

      final touched = await book.meta.read();
      expect(touched.updatedAt.isAfter(DateTime.utc(2026, 1, 1)), isTrue);

      await book.worldBook.delete('w1');
      expect(await book.worldBook.list(), isEmpty);
      await book.close();
    });

    test('切换版本不刷新 updated_at（属"看哪一代"，不是内容变更）', () async {
      final bookPath = newTempPath('v3_book_touch_', 'narrbook_b1.db');
      final book = await BookDb.create(
        meta: BookMeta(
          bookUuid: 'b1',
          masterUuid: 'm',
          title: 't',
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        pathOverride: bookPath,
      );
      await book.rounds.insert(
        RoundGeneration(
          meta: RoundMeta(
            uuid: 'g1',
            roundIndex: 1,
            roundSerialNum: 1,
            isUsing: true,
            operatedAt: DateTime.utc(2026, 1, 1),
          ),
        ),
      );
      final afterInsert = (await book.meta.read()).updatedAt;

      await book.rounds.insert(
        RoundGeneration(
          meta: RoundMeta(
            uuid: 'g2',
            roundIndex: 1,
            roundSerialNum: 2,
            isUsing: false,
            operatedAt: DateTime.utc(2026, 1, 1),
          ),
        ),
      );
      final afterSecond = (await book.meta.read()).updatedAt;
      expect(afterSecond.isBefore(afterInsert), isFalse);

      await book.rounds.setUsing('g2');
      expect((await book.meta.read()).updatedAt, afterSecond);
      await book.close();
    });
  });

  group('library_cache.db', () {
    test('书籍索引与图片引用可整体替换', () async {
      final path = newTempPath('v3_cache_', 'library_cache.db');
      final cache = CacheDb(pathOverride: path);

      await cache.putIndex(
        BookIndexRow(
          bookUuid: 'b1',
          title: '甲',
          category: '武侠',
          updatedAt: DateTime.utc(2026, 1, 2),
          dbMtimeMs: 111,
        ),
      );
      await cache.putIndex(const BookIndexRow(bookUuid: 'b2', title: '乙'));
      final got = await cache.indexOf('b1');
      expect(got!.title, '甲');
      expect(got.category, '武侠');
      expect(got.dbMtimeMs, 111);
      expect(got.updatedAt, DateTime.utc(2026, 1, 2));

      await cache.replaceAllIndex(const [
        BookIndexRow(bookUuid: 'b3', title: '丙'),
      ]);
      expect((await cache.allIndex()).map((e) => e.bookUuid), ['b3']);

      await cache.replaceImageRefs('b3', const [
        ImageRefRow(imagePath: 'img/a.png', bookUuid: 'b3', refCount: 2),
      ]);
      final refs = await cache.imageRefsOf('b3');
      expect(refs.single.imagePath, 'img/a.png');
      expect(refs.single.refCount, 2);

      await cache.removeIndex('b3');
      expect(await cache.allIndex(), isEmpty);
      await cache.close();
    });

    test('版本 3.1：book_index 带封面列，写入 / 读出 / 清空都正确', () async {
      expect(localCacheDbVersion, 30001);
      expect(DbVersion.tryParse(localCacheDbVersion)!.label, '3.1');
      final path = newTempPath('v3_cache_cover_', 'library_cache.db');
      final cache = CacheDb(pathOverride: path);

      await cache.putIndex(
        const BookIndexRow(
          bookUuid: 'b1',
          title: '甲',
          bookCoverImg: 'img/a.png',
        ),
      );
      expect((await cache.indexOf('b1'))!.bookCoverImg, 'img/a.png');

      // 空串等价于没有封面（模型边界收敛，不把 '' 当路径）。
      await cache.putIndex(
        const BookIndexRow(bookUuid: 'b2', title: '乙', bookCoverImg: ''),
      );
      expect((await cache.indexOf('b2'))!.bookCoverImg, isNull);

      // 清空封面：写 NULL、读回 null。
      await cache.putIndex(const BookIndexRow(bookUuid: 'b1', title: '甲'));
      expect((await cache.indexOf('b1'))!.bookCoverImg, isNull);
      await cache.close();

      // 建表语句里确实有这一列（防止只改了模型、没改 DDL）。
      final db = await databaseFactory.openDatabase(path);
      expect(await columnsOf(db, 'book_index'), contains('book_cover_img'));
      expect(await readUserVersion(db), localCacheDbVersion);
      await db.close();
    });

    test('旧版本缓存库（版本 1）：升级即整表重建，封面列自动出现', () async {
      final path = newTempPath('v3_cache_v1_', 'library_cache.db');
      // 造一个 v1 时代的缓存库：book_index 只有两列，user_version = 1。
      final legacy = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE book_index (
                book_uuid TEXT PRIMARY KEY,
                title     TEXT NOT NULL DEFAULT ''
              )
            ''');
          },
        ),
      );
      await legacy.insert('book_index', {'book_uuid': 'old', 'title': '老索引'});
      await legacy.close();

      final cache = CacheDb(pathOverride: path);
      // 缓存是纯派生数据：升级直接丢弃旧行，等 listBooks 重建。
      expect(await cache.allIndex(), isEmpty);
      await cache.putIndex(
        const BookIndexRow(
          bookUuid: 'b1',
          title: '新',
          bookCoverImg: 'img/new.png',
        ),
      );
      expect((await cache.indexOf('b1'))!.bookCoverImg, 'img/new.png');
      await cache.close();
    });
  });

  group('sync.db', () {
    test('本机状态单行往返 + 单元增删', () async {
      final path = newTempPath('v3_sync_', 'sync.db');
      final sync = SyncDb(pathOverride: path);

      final initial = await sync.readState();
      expect(initial.deviceId, '');
      expect(initial.inFlight, isFalse);

      await sync.writeState(
        const SyncStateRow(
          deviceId: 'dev-1',
          lastPhase: 'done',
          inFlight: true,
        ),
      );
      final state = await sync.readState();
      expect(state.deviceId, 'dev-1');
      expect(state.inFlight, isTrue);
      expect(state.lastPhase, 'done');

      await sync.putUnit(
        SyncUnitRow(
          unitKey: SyncUnitKind.bookKey('b1'),
          kind: SyncUnitKind.book,
          refUuid: 'b1',
          generation: 3,
          baseDigest: 'abc',
          remoteDigest: 'abc',
          lastSyncedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      final unit = await sync.unit(SyncUnitKind.bookKey('b1'));
      expect(unit!.generation, 3);
      expect(unit.baseDigest, 'abc');
      expect(SyncUnitKind.bookUuidOf(unit.unitKey), 'b1');
      expect(SyncUnitKind.bookUuidOf(SyncUnitKind.libraryKey), '');

      await sync.removeUnit(SyncUnitKind.bookKey('b1'));
      expect(await sync.units(), isEmpty);

      await sync.putUnit(
        const SyncUnitRow(
          unitKey: SyncUnitKind.libraryKey,
          kind: SyncUnitKind.library,
        ),
      );
      await sync.clearUnits();
      expect(await sync.units(), isEmpty);
      await sync.close();
    });
  });
}
