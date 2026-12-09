import 'package:flutter/foundation.dart';

import '../models/prompt_language.dart';
import '../services/local_config_service.dart';

/// 提示词输出行为设置（本地数据，不参与云同步）。
///
/// 当前含两项：
/// - 「每轮全量重写角色状态栏」（默认关）：关 = 每轮只写出场 / 待删除角色，
///   应用按名字合并；开 = 每轮全量重写，应用原样落库。见
///   [fullCharacterStateRewrite]；
/// - 「内置提示词全英文」（默认关）：见 [builtInPromptEnglish]。
///
/// 两项都与 Agent 档位正交：Chat 与 Agent 两个模式都生效，生成组装时快照，
/// 中途切换不影响进行中的请求。
class PromptSettingsProvider extends ChangeNotifier {
  /// 允许测试直接注入初值（不触碰真实配置文件）。
  PromptSettingsProvider({
    bool initialFullCharacterStateRewrite = false,
    bool initialBuiltInPromptEnglish = false,
  }) : _fullCharacterStateRewrite = initialFullCharacterStateRewrite,
       _builtInPromptEnglish = initialBuiltInPromptEnglish;

  /// 本地配置文件键名（camelCase）。
  static const String keyFullCharacterStateRewrite =
      'fullCharacterStateRewrite';

  /// 「内置提示词全英文」本地配置键名（camelCase）。
  static const String keyBuiltInPromptEnglish = 'builtInPromptEnglish';

  bool _fullCharacterStateRewrite;
  bool _builtInPromptEnglish;

  /// 是否每轮全量重写角色状态栏（默认关）。
  bool get fullCharacterStateRewrite => _fullCharacterStateRewrite;

  /// 是否使用全英文内置提示词（默认关）。
  ///
  /// 开启后，system / 本轮 user 消息 / Agent 回合指令 / 工具描述与模型反馈
  /// 改用英文；内置预置 Mod 使用英文版注入内容；用户内容原样保留。
  bool get builtInPromptEnglish => _builtInPromptEnglish;

  /// 当前内置文案语言（供请求组装快照）。
  PromptLanguage get promptLanguage =>
      PromptLanguage.fromEnglishSwitch(_builtInPromptEnglish);

  /// 从本地配置读取；缺失 / 类型不符 / 读取失败一律回落「关」。
  ///
  /// **读取过程不写盘**（与其它 Provider 的「load 不物化」约定一致）：
  /// 只有用户切换开关时才写入新键。
  Future<void> load() async {
    try {
      final config = await LocalConfigService.read();
      final raw = config[keyFullCharacterStateRewrite];
      _fullCharacterStateRewrite = raw is bool ? raw : false;
      final rawEnglish = config[keyBuiltInPromptEnglish];
      _builtInPromptEnglish = rawEnglish is bool ? rawEnglish : false;
    } catch (e) {
      _fullCharacterStateRewrite = false;
      _builtInPromptEnglish = false;
      debugPrint('提示词设置读取失败：$e');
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

  /// 切换「内置提示词全英文」：先乐观生效再异步持久化，保存失败仅记录。
  ///
  /// 同样只在**下一次组装**时生效；进行中的请求保持原语言快照。
  Future<bool> setBuiltInPromptEnglish(bool value) async {
    if (_builtInPromptEnglish == value) return true;
    _builtInPromptEnglish = value;
    notifyListeners();
    try {
      await LocalConfigService.update({keyBuiltInPromptEnglish: value});
      return true;
    } catch (e) {
      debugPrint('内置提示词全英文设置保存失败：$e');
      return false;
    }
  }
}
