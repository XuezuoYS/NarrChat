import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 按唯一键写入一行「已知列」：行不存在就插入，存在就只更新 [row] 里给出的列。
///
/// 为什么不用 `ConflictAlgorithm.replace`：REPLACE 是「删掉整行再插回来」，
/// 行里没写的列（典型：更高 minor 版本追加的新列）会被一起删掉、回到默认值。
/// 同 major 更高 minor 的库会被旧程序直接打开读写，这么写会把新列冲掉，
/// 前向兼容就废了（见 `AGENTS.md` 与 `docs/database.md` 的「minor 变更的红线」）。
///
/// - 传入 `Database` 时自动包一层事务，保证「先更新、没中再插入」不会被并发插队；
/// - 传入事务里的 `Transaction` 时沿用外层事务（sqflite 不支持嵌套事务）；
/// - 返回是否新插入了一行（`false` = 命中了已有行，只做了更新）。
Future<bool> upsertKnownColumns(
  DatabaseExecutor db,
  String table,
  Map<String, Object?> row, {
  required List<String> keyColumns,
}) async {
  if (keyColumns.isEmpty) {
    throw ArgumentError.value(keyColumns, 'keyColumns', '至少要有一个唯一键列');
  }
  for (final key in keyColumns) {
    if (!row.containsKey(key)) {
      throw ArgumentError.value(row.keys, 'row', '缺少唯一键列 $key');
    }
  }
  if (db is Database) {
    return db.transaction(
      (txn) => _upsertKnownColumns(txn, table, row, keyColumns),
    );
  }
  return _upsertKnownColumns(db, table, row, keyColumns);
}

Future<bool> _upsertKnownColumns(
  DatabaseExecutor db,
  String table,
  Map<String, Object?> row,
  List<String> keyColumns,
) async {
  final where = keyColumns.map((column) => '${_quote(column)} = ?').join(' AND ');
  final whereArgs = [for (final column in keyColumns) row[column]];
  final updated = await db.update(
    table,
    row,
    where: where,
    whereArgs: whereArgs,
  );
  if (updated > 0) return false;
  await db.insert(table, row);
  return true;
}

/// 列名一律加双引号：`key` / `group` 这类保留字裸写会炸。
String _quote(String identifier) => '"${identifier.replaceAll('"', '""')}"';
