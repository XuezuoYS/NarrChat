/// 两段式数据库版本号：`major * 10000 + minor`（minor 占后四位）。
///
/// - **major**：破坏性变更。旧程序读到会被读错或写坏，只能靠升级程序解决；
/// - **minor**：同一 major 内、旧程序仍可安全读写的前向兼容变更（加表、加可空 /
///   带默认值的列、加索引）。
///
/// 例：`3.5` → `30005`，`3.12` → `30012`。
///
/// **旧编号**：3.0 之前（含 3.0 的历史行）`user_version` 是 1~27 的单调整数，
/// 全部小于 [kDbVersionMinorBase]，因此「小于 10000」就是旧编号的判据：
/// 它们被当作「比任何两段式版本都旧」，第一次打开时自动升级成编码值。
library;

/// minor 占用的数值空间（后四位）。
const int kDbVersionMinorBase = 10000;

/// minor 的最大值（9999）。
const int kDbVersionMinorMax = kDbVersionMinorBase - 1;

/// 已编码的版本号：`major.minor` 与整数 `encoded` 一一对应。
///
/// 常量构造只用于代码里的字面量（`DbVersion(3, 5)`）；外部数据一律走
/// [tryParse] / [relateDbVersion]，不要手拼整数。
class DbVersion {
  const DbVersion(this.major, this.minor)
      : assert(major >= 1 && major <= 999, 'major 必须在 1~999'),
        assert(minor >= 0 && minor <= kDbVersionMinorMax, 'minor 必须在 0~9999'),
        encoded = major * kDbVersionMinorBase + minor;

  final int major;
  final int minor;

  /// 落进 `PRAGMA user_version` 的整数。
  final int encoded;

  /// 人读形式：`3.5`。
  String get label => '$major.$minor';

  /// 解析已编码的版本号；旧编号（< 10000）与 0 返回 `null`。
  static DbVersion? tryParse(int raw) {
    if (raw < kDbVersionMinorBase) return null;
    return DbVersion(raw ~/ kDbVersionMinorBase, raw % kDbVersionMinorBase);
  }

  @override
  bool operator ==(Object other) =>
      other is DbVersion && other.major == major && other.minor == minor;

  @override
  int get hashCode => Object.hash(major, minor);

  @override
  String toString() => label;
}

/// 编码版本号；参数非法时抛 [ArgumentError]（release 下也生效，不依赖断言）。
int encodeDbVersion(int major, int minor) {
  if (major < 1 || major > 999) {
    throw ArgumentError.value(major, 'major', '数据库 major 必须是 1~999');
  }
  if (minor < 0 || minor > kDbVersionMinorMax) {
    throw ArgumentError.value(minor, 'minor', '数据库 minor 必须是 0~9999');
  }
  return major * kDbVersionMinorBase + minor;
}

/// 是否为旧编号（1~27 这类单调整数）。
///
/// `0` 是「空库 / 尚未初始化」，不算旧编号。
bool isLegacyDbVersion(int raw) => raw > 0 && raw < kDbVersionMinorBase;

/// 面向界面的版本文案：编码值给 `3.5`，旧编号给 `27（旧编号）`。
String dbVersionText(int raw) {
  if (raw <= 0) return '0';
  final parsed = DbVersion.tryParse(raw);
  return parsed == null ? '$raw（旧编号）' : parsed.label;
}

/// 面向调试页的版本文案：编码值同时给出原始整数，如 `3.5（30005）`。
String dbVersionLabel(int raw) {
  if (raw <= 0) return '0（未初始化）';
  final parsed = DbVersion.tryParse(raw);
  return parsed == null ? '$raw（旧编号）' : '${parsed.label}（$raw）';
}

/// 库版本与程序版本的关系。
enum DbVersionRelation {
  /// 空库：需要建表。
  create,

  /// 比程序旧：需要（在同一事务里）迁移并写入新版本。
  upgrade,

  /// 完全一致：什么都不做。
  same,

  /// 同 major、minor 更高：**直接兼容使用，绝不回写版本号**。
  newerMinor,

  /// major 比程序高：程序读不懂，拒绝打开。
  newerMajor,
}

/// 判断库版本该怎么处理。
///
/// [dbVersion] 是库里读到的 `user_version`（0 或旧编号都合法）。
DbVersionRelation relateDbVersion({
  required int dbVersion,
  required int appVersion,
}) {
  if (dbVersion <= 0) return DbVersionRelation.create;
  if (dbVersion < appVersion) return DbVersionRelation.upgrade;
  if (dbVersion == appVersion) return DbVersionRelation.same;

  final db = DbVersion.tryParse(dbVersion);
  final app = DbVersion.tryParse(appVersion);
  // 解析不出来的一侧无法判断主次：宁可拦住，也别把数据写坏。
  if (db == null || app == null) return DbVersionRelation.newerMajor;
  if (db.major == app.major) return DbVersionRelation.newerMinor;
  // 编码下 major 大小与整数值同向，dbVersion 更大时 db.major 不可能更小；
  // 真出现这种脏数据也按「读不懂」拒绝，避免跑错迁移链。
  return DbVersionRelation.newerMajor;
}
