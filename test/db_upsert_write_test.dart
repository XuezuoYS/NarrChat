import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/cache_store.dart';
import 'package:narrchat/database/db_write.dart';
import 'package:narrchat/database/library_store.dart';
import 'package:narrchat/database/sync_store.dart';
import 'package:narrchat/models/branch.dart';
import 'package:narrchat/models/mod.dart';
import 'package:narrchat/models/round_generation.dart';
import 'package:narrchat/models/world_book_row.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/fakes.dart';

/// 数据库写入「只碰自己认识的列」：更高 minor 版本追加的列不能被冲回默认值。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  group('upsertKnownColumns', () {
    late Directory dir;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('db_write_');
    });

    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // 清理失败不影响结论。
      }
    });

    Future<Database> openTestDb() async {
      final db = await databaseFactory.openDatabase(
        p.join(dir.path, 'w.db'),
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await db.execute(
        "CREATE TABLE t (id TEXT PRIMARY KEY, note TEXT, future TEXT DEFAULT '')",
      );
      return db;
    }

    test('新行直接插入；已有行只更新给出的列，追加列原样保留', () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final inserted = await upsertKnownColumns(
        db,
        't',
        {'id': 'a', 'note': '甲'},
        keyColumns: const ['id'],
      );
      expect(inserted, isTrue);
      await db.rawUpdate("UPDATE t SET future = '新版本写的' WHERE id = 'a'");

      final updated = await upsertKnownColumns(
        db,
        't',
        {'id': 'a', 'note': '乙'},
        keyColumns: const ['id'],
      );
      expect(updated, isFalse);

      final row = (await db.query('t')).single;
      expect(row['note'], '乙');
      expect(row['future'], '新版本写的', reason: '追加列不能被冲回默认值');
    });

    test('组合唯一键按全部键匹配', () async {
      final db = await openTestDb();
      addTearDown(db.close);
      await db.execute('DROP TABLE t');
      await db.execute(
        'CREATE TABLE t (a TEXT, b TEXT, note TEXT, PRIMARY KEY (a, b))',
      );

      await upsertKnownColumns(
        db,
        't',
        {'a': '1', 'b': 'x', 'note': '旧'},
        keyColumns: const ['a', 'b'],
      );
      await upsertKnownColumns(
        db,
        't',
        {'a': '1', 'b': 'y', 'note': '另一行'},
        keyColumns: const ['a', 'b'],
      );
      final updated = await upsertKnownColumns(
        db,
        't',
        {'a': '1', 'b': 'x', 'note': '新'},
        keyColumns: const ['a', 'b'],
      );

      expect(updated, isFalse);
      final rows = await db.query('t', orderBy: 'b ASC');
      expect(rows.map((row) => row['note']), ['新', '另一行']);
    });

    test('缺少唯一键列 / 空键列表：直接报错，不写库', () async {
      final db = await openTestDb();
      addTearDown(db.close);

      await expectLater(
        upsertKnownColumns(db, 't', {'note': '甲'}, keyColumns: const ['id']),
        throwsArgumentError,
      );
      await expectLater(
        upsertKnownColumns(db, 't', {'id': 'a'}, keyColumns: const []),
        throwsArgumentError,
      );
      expect(await db.query('t'), isEmpty);
    });

    test('在事务里传入 txn：沿用外层事务，不报嵌套事务错误', () async {
      final db = await openTestDb();
      addTearDown(db.close);

      await db.transaction((txn) async {
        await upsertKnownColumns(
          txn,
          't',
          {'id': 'a', 'note': '事务里插入'},
          keyColumns: const ['id'],
        );
      });
      expect((await db.query('t')).single['note'], '事务里插入');
    });
  });

  group('store 写入路径', () {
    late TestStack stack;

    setUp(() async {
      stack = await TestStack.create();
    });

    tearDown(() async {
      await stack.dispose();
    });

    /// 模拟「更高 minor 版本追加的列」：加一列并给目标行写上值。
    Future<void> addFutureColumn(
      String path,
      String table, {
      String value = '未来版本写的',
      String? where,
      List<Object?> whereArgs = const [],
    }) async {
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      try {
        await db.execute('ALTER TABLE $table ADD COLUMN future_note TEXT');
        await db.rawUpdate(
          'UPDATE $table SET future_note = ?'
          '${where == null ? '' : ' WHERE $where'}',
          [value, ...whereArgs],
        );
      } finally {
        await db.close();
      }
    }

    Future<List<Map<String, Object?>>> readRows(
      String path,
      String sql, [
      List<Object?> args = const [],
    ]) async {
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      try {
        return await db.rawQuery(sql, args);
      } finally {
        await db.close();
      }
    }

    test('目录库 putBook：改名不冲掉追加列', () async {
      final uuid = await stack.seedBook(title: '原名');
      await stack.stores.library.close();
      await addFutureColumn(
        stack.paths.libraryDbPath,
        'books',
        where: 'book_uuid = ?',
        whereArgs: [uuid],
      );

      await stack.stores.library.putBook(
        LibraryBookRow(bookUuid: uuid, title: '改名'),
      );

      final row = (await readRows(
        stack.paths.libraryDbPath,
        'SELECT title, future_note FROM books WHERE book_uuid = ?',
        [uuid],
      )).single;
      expect(row['title'], '改名');
      expect(row['future_note'], '未来版本写的');
    });

    test('Mod 库 upsert / mergeRows：改写不冲掉追加列', () async {
      await stack.stores.mods.upsert(const Mod(uuid: 'm1', name: '甲'));
      await stack.stores.mods.close();
      await addFutureColumn(
        stack.paths.modsDbPath,
        'mods',
        where: 'mod_uuid = ?',
        whereArgs: ['m1'],
      );

      await stack.stores.mods.upsert(const Mod(uuid: 'm1', name: '乙'));
      var row = (await readRows(
        stack.paths.modsDbPath,
        'SELECT name, future_note FROM mods WHERE mod_uuid = ?',
        ['m1'],
      )).single;
      expect(row['name'], '乙');
      expect(row['future_note'], '未来版本写的');

      await stack.stores.mods.mergeRows([
        {
          'mod_uuid': 'm1',
          'name': '合并后的名字',
          'created_at': '2026-01-01T00:00:00.000Z',
          'updated_at': '2026-01-02T00:00:00.000Z',
        },
      ]);
      row = (await readRows(
        stack.paths.modsDbPath,
        'SELECT name, future_note FROM mods WHERE mod_uuid = ?',
        ['m1'],
      )).single;
      expect(row['name'], '合并后的名字');
      expect(row['future_note'], '未来版本写的');
    });

    test('书库 importAll：重复导入只更新已知列', () async {
      final uuid = await stack.seedBook(title: '书');
      final bookPath = stack.paths.bookDbPath(uuid);
      RoundGeneration generation(String narrative) => RoundGeneration(
        meta: RoundMeta(
          uuid: 'g1',
          roundIndex: 1,
          roundSerialNum: 1,
          isUsing: true,
          operatedAt: DateTime.utc(2026, 1, 1),
        ),
        userInput: '问',
        aiNarrative: narrative,
      );

      var book = await stack.stores.books.open(uuid);
      await book.rounds.insert(generation('旧正文'));
      await stack.stores.books.close(uuid);
      await addFutureColumn(
        bookPath,
        'round_stack',
        where: 'uuid = ?',
        whereArgs: ['g1'],
      );

      book = await stack.stores.books.open(uuid);
      await book.rounds.importAll([generation('新正文')]);
      final row = (await readRows(
        bookPath,
        'SELECT ai_narrative, future_note FROM round_stack WHERE uuid = ?',
        ['g1'],
      )).single;
      expect(row['ai_narrative'], '新正文');
      expect(row['future_note'], '未来版本写的');
      await book.close();
    });

    test('书库分支 / 世界书 upsert：改写不冲掉追加列', () async {
      final uuid = await stack.seedBook(title: '书');
      final bookPath = stack.paths.bookDbPath(uuid);
      Branch branch(String name) => Branch(
        branchUuid: 'br1',
        branchName: name,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      );
      WorldBookRow entry(String content) => WorldBookRow(
        uuid: 'w1',
        keyword: '龙',
        content: content,
        isUsing: true,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      );

      var book = await stack.stores.books.open(uuid);
      await book.branches.upsert(branch('如果'));
      await book.worldBook.upsert(entry('旧内容'));
      await stack.stores.books.close(uuid);
      await addFutureColumn(
        bookPath,
        'branches',
        where: 'branch_uuid = ?',
        whereArgs: ['br1'],
      );
      await addFutureColumn(
        bookPath,
        'world_book_entries',
        where: 'uuid = ?',
        whereArgs: ['w1'],
      );

      book = await stack.stores.books.open(uuid);
      await book.branches.upsert(branch('改名后'));
      await book.worldBook.upsert(entry('新内容'));

      final branchRow = (await readRows(
        bookPath,
        'SELECT branch_name, future_note FROM branches WHERE branch_uuid = ?',
        ['br1'],
      )).single;
      expect(branchRow['branch_name'], '改名后');
      expect(branchRow['future_note'], '未来版本写的');

      final entryRow = (await readRows(
        bookPath,
        'SELECT content, future_note FROM world_book_entries WHERE uuid = ?',
        ['w1'],
      )).single;
      expect(entryRow['content'], '新内容');
      expect(entryRow['future_note'], '未来版本写的');
      await book.close();
    });

    test('缓存库 putIndex / putHeights：改写不冲掉追加列', () async {
      await stack.stores.cache.putIndex(
        const BookIndexRow(bookUuid: 'b1', title: '甲'),
      );
      await stack.stores.cache.putHeights(
        'b1',
        {'r1:ai': 100},
        widthBucket: 1,
        typeScaleBucket: 2,
      );
      await stack.stores.cache.close();
      await addFutureColumn(
        stack.paths.cacheDbPath,
        'book_index',
        where: 'book_uuid = ?',
        whereArgs: ['b1'],
      );
      await addFutureColumn(
        stack.paths.cacheDbPath,
        'chat_heights',
        where: 'book_uuid = ? AND item_key = ?',
        whereArgs: ['b1', 'r1:ai'],
      );

      await stack.stores.cache.putIndex(
        const BookIndexRow(bookUuid: 'b1', title: '乙'),
      );
      await stack.stores.cache.putHeights(
        'b1',
        {'r1:ai': 120},
        widthBucket: 1,
        typeScaleBucket: 2,
      );

      final indexRow = (await readRows(
        stack.paths.cacheDbPath,
        'SELECT title, future_note FROM book_index WHERE book_uuid = ?',
        ['b1'],
      )).single;
      expect(indexRow['title'], '乙');
      expect(indexRow['future_note'], '未来版本写的');

      final heightRow = (await readRows(
        stack.paths.cacheDbPath,
        'SELECT height, future_note FROM chat_heights '
        'WHERE book_uuid = ? AND item_key = ?',
        ['b1', 'r1:ai'],
      )).single;
      expect(heightRow['height'], 120.0);
      expect(heightRow['future_note'], '未来版本写的');
    });

    test('同步库 writeState / putUnit：改写不冲掉追加列', () async {
      await stack.stores.sync.writeState(const SyncStateRow(deviceId: 'd1'));
      await stack.stores.sync.putUnit(
        const SyncUnitRow(unitKey: 'library', kind: 'library', generation: 1),
      );
      await stack.stores.sync.close();
      await addFutureColumn(
        stack.paths.syncDbPath,
        'sync_state',
        where: 'id = 1',
      );
      await addFutureColumn(
        stack.paths.syncDbPath,
        'sync_unit',
        where: 'unit_key = ?',
        whereArgs: ['library'],
      );

      await stack.stores.sync.writeState(const SyncStateRow(deviceId: 'd2'));
      await stack.stores.sync.putUnit(
        const SyncUnitRow(unitKey: 'library', kind: 'library', generation: 2),
      );

      final stateRow = (await readRows(
        stack.paths.syncDbPath,
        'SELECT device_id, future_note FROM sync_state WHERE id = 1',
      )).single;
      expect(stateRow['device_id'], 'd2');
      expect(stateRow['future_note'], '未来版本写的');

      final unitRow = (await readRows(
        stack.paths.syncDbPath,
        'SELECT generation, future_note FROM sync_unit WHERE unit_key = ?',
        ['library'],
      )).single;
      expect(unitRow['generation'], 2);
      expect(unitRow['future_note'], '未来版本写的');
    });
  });
}
