import 'dart:io';

import '../../database/db_open.dart';
import '../../database/db_schema.dart';
import '../../database/db_version.dart';

/// 用云端快照的字节替换本地库文件。
///
/// 两步：
/// 1. **版本预检**：先把字节写进 `<path>.tmp`，读这份快照的 `user_version`；
///    major 比程序高就直接删临时文件、拒绝落盘（本地一个字节都不动）；
/// 2. **原子替换**：先写 `.tmp` 再改名，避免半截文件把库写坏。
///
/// 同 major、更高 minor 的快照照常落盘：打开时按兼容模式使用、不回写版本号，
/// 所以「从新版本设备拉回旧设备」不会把云端那份的编号降级。
Future<void> replaceDatabaseFileWithBytes({
  required String path,
  required List<int> bytes,
  int appVersion = userDataDbVersion,
}) async {
  final target = File(path);
  await target.parent.create(recursive: true);

  final tmp = File('$path.tmp');
  await tmp.writeAsBytes(bytes, flush: true);

  final snapshotVersion = await readUserVersionOfFile(tmp.path);
  if (snapshotVersion != null &&
      relateDbVersion(dbVersion: snapshotVersion, appVersion: appVersion) ==
          DbVersionRelation.newerMajor) {
    try {
      await tmp.delete();
    } catch (_) {
      // 临时文件删不掉不影响结论（下次覆盖写）。
    }
    throw DbVersionTooNewException(
      path: path,
      dbVersion: snapshotVersion,
      appVersion: appVersion,
    );
  }

  if (await target.exists()) {
    await target.delete();
  }
  await tmp.rename(path);
}
