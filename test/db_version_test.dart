import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/database/db_version.dart';

/// 两段式数据库版本号：编码、解析、比较。
///
/// 规则：`major * 10000 + minor`；minor 占后四位（0~9999）；
/// 旧编号 1~27 一律小于 10000，按「比任何新版本都旧」处理。
void main() {
  group('编码', () {
    test('major*10000 + minor', () {
      expect(DbVersion(3, 12).encoded, 30012);
      expect(DbVersion(3, 5).encoded, 30005);
      expect(DbVersion(3, 0).encoded, 30000);
      expect(DbVersion(1, 9999).encoded, 19999);
      expect(encodeDbVersion(3, 5), 30005);
      expect(encodeDbVersion(1, 0), 10000);
    });

    test('非法参数抛 ArgumentError（不依赖断言）', () {
      expect(() => encodeDbVersion(0, 0), throwsArgumentError);
      expect(() => encodeDbVersion(1000, 0), throwsArgumentError);
      expect(() => encodeDbVersion(3, -1), throwsArgumentError);
      expect(() => encodeDbVersion(3, 10000), throwsArgumentError);
    });

    test('label 是人读的 major.minor', () {
      expect(DbVersion(3, 5).label, '3.5');
      expect(DbVersion(3, 5).toString(), '3.5');
    });
  });

  group('解析', () {
    test('编码值可逆', () {
      final v = DbVersion.tryParse(30012)!;
      expect(v.major, 3);
      expect(v.minor, 12);
      expect(v.encoded, 30012);
      expect(DbVersion.tryParse(19999)!.label, '1.9999');
    });

    test('0 与旧编号解析为 null', () {
      expect(DbVersion.tryParse(0), isNull);
      expect(DbVersion.tryParse(27), isNull);
      expect(DbVersion.tryParse(9999), isNull);
      expect(DbVersion.tryParse(10000)!.label, '1.0');
    });

    test('旧编号判据：1~9999 是旧编号，0 不算', () {
      expect(isLegacyDbVersion(0), isFalse);
      expect(isLegacyDbVersion(1), isTrue);
      expect(isLegacyDbVersion(27), isTrue);
      expect(isLegacyDbVersion(9999), isTrue);
      expect(isLegacyDbVersion(10000), isFalse);
      expect(isLegacyDbVersion(30005), isFalse);
    });
  });

  group('展示文案', () {
    test('UI 文案只给 version，旧编号带标注', () {
      expect(dbVersionText(0), '0');
      expect(dbVersionText(27), '27（旧编号）');
      expect(dbVersionText(30005), '3.5');
      expect(dbVersionText(30012), '3.12');
    });

    test('调试文案同时给原始整数', () {
      expect(dbVersionLabel(0), '0（未初始化）');
      expect(dbVersionLabel(27), '27（旧编号）');
      expect(dbVersionLabel(30005), '3.5（30005）');
    });
  });

  group('版本关系', () {
    DbVersionRelation relate(int db, int app) =>
        relateDbVersion(dbVersion: db, appVersion: app);

    test('空库 → 建表', () {
      expect(relate(0, 30005), DbVersionRelation.create);
    });

    test('低于程序 → 升级（含旧编号与更早 minor）', () {
      expect(relate(27, 30005), DbVersionRelation.upgrade);
      expect(relate(22, 30005), DbVersionRelation.upgrade);
      expect(relate(30003, 30005), DbVersionRelation.upgrade);
      expect(relate(29999, 30005), DbVersionRelation.upgrade);
    });

    test('相同 → 什么都不做', () {
      expect(relate(30005, 30005), DbVersionRelation.same);
    });

    test('同 major 更高 minor → 兼容使用', () {
      expect(relate(30006, 30005), DbVersionRelation.newerMinor);
      expect(relate(39999, 30005), DbVersionRelation.newerMinor);
    });

    test('major 更高 → 拒绝打开', () {
      expect(relate(40000, 30005), DbVersionRelation.newerMajor);
      expect(relate(40005, 30005), DbVersionRelation.newerMajor);
    });

    test('程序版本不是编码值（脏配置）时按读不懂处理', () {
      expect(relate(40000, 27), DbVersionRelation.newerMajor);
    });
  });
}
