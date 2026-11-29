import 'package:flutter/foundation.dart';

import '../services/local_config_service.dart';

/// 提示词输出行为设置（本地数据，不参与云同步）。
///
/// 当前只有「每轮全量重写角色状态栏」一项（默认关）：
/// - **关（默认）**：模型每轮只写本轮出场 / 待删除的角色，应用把增量合并进
///   上一轮状态栏；
/// - **开**：模型每轮全量重写角色状态栏，重要角色保留、不重要的配角 / 路人
///   可省略；应用原样落库，不做逐角色合并。
///
/// 该设置与 Agent 档位正交：Chat 与 Agent 两个模式都生效，生成组装时快照，
/// 中途切换不影响进行中的请求。
class PromptSettingsProvider extends ChangeNotifier {
  /// 允许测试直接注入初值（不触碰真实配置文件）。
  PromptSettingsProvider({bool initialFullCharacterStateRewrite = false})
    : _fullCharacterStateRewrite = initialFullCharacterStateRewrite;

  /// 本地配置文件键名（camelCase）。
  static const String keyFullCharacterStateRewrite =
      'fullCharacterStateRewrite';

  bool _fullCharacterStateRewrite;

  /// 是否每轮全量重写角色状态栏（默认关）。
  bool get fullCharacterStateRewrite => _fullCharacterStateRewrite;

  /// 从本地配置读取；缺失 / 类型不符 / 读取失败一律回落「关」。
  ///
  /// **读取过程不写盘**（与其它 Provider 的「load 不物化」约定一致）：
  /// 只有用户切换开关时才写入新键。
  Future<void> load() async {
    try {
      final config = await LocalConfigService.read();
      final raw = config[keyFullCharacterStateRewrite];
      _fullCharacterStateRewrite = raw is bool ? raw : false;
    } catch (e) {
      _fullCharacterStateRewrite = false;
      debugPrint('角色状态栏全量重写设置读取失败：$e');
    }
    notifyListeners();
  }

  /// 切换「每轮全量重写角色状态栏」：先乐观生效再异步持久化，保存失败仅记录。
  ///
  /// 瞬间影响下一次生成（组装时快照该值），不打断进行中的请求。
  Future<bool> setFullCharacterStateRewrite(bool value) async {
    if (_fullCharacterStateRewrite == value) return true;
    _fullCharacterStateRewrite = value;
    notifyListeners();
    try {
      await LocalConfigService.update({keyFullCharacterStateRewrite: value});
      return true;
    } catch (e) {
      debugPrint('角色状态栏全量重写设置保存失败：$e');
      return false;
    }
  }
}
