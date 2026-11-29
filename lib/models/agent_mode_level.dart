/// Agent 模式档位（实验性功能；本地数据，不参与云同步）。
///
/// 档位决定生成流程与工具集，档位语义的统一映射见
/// `lib/services/agent/agent_mode_profile.dart`（[AgentModeProfile]）：
/// - [off]：关闭——完全走传统 Chat 流程；
/// - [lv1]：两步流程（第一步调研 → 正文；第二步维护世界状态与记忆总结）——
///   第一步在**同一次响应**中一并读 `narrchat_readWorldState` /
///   `narrchat_readHistory` 各一次、需要时联网，调研结束后直接写 4 个正文区块；
///   第二步在正文完成后作为单独的
///   新请求，同时更新世界状态并补记忆总结；所有步结束后统一入库。
///   工具集为世界 + 历史两读两写 + 联网，世界状态与记忆由 Agent 托管。
///
/// 历史上的**完整 Agent（Lv.2，六工具 + 正文三小节）已移除**：角色状态的两个
/// 工具、角色块懒修改检查与三小节历史形态都已随该档位一起删除；现役工具只有
/// 世界 + 历史两对（详见 `lib/services/agent/state/state_tools.dart` 的说明）。
///
/// [id] 是本地配置中的持久化值：新档位按顺序追加，**旧值语义永不改变**；
/// 已移除档位的旧值（如 `2`）不再映射任何档位，[parse] 回落 [off]。
enum AgentModeLevel {
  off,
  lv1;

  /// 本地配置持久化值（见 [parse]）。
  int get id => switch (this) {
        AgentModeLevel.off => 0,
        AgentModeLevel.lv1 => 1,
      };

  /// 设置页下拉标签。
  String get label => switch (this) {
        AgentModeLevel.off => '关',
        AgentModeLevel.lv1 => 'Lv.1',
      };

  /// 设置页下拉菜单里的选项标题（含语义化名称）。
  String get menuTitle => switch (this) {
        AgentModeLevel.off => '无',
        AgentModeLevel.lv1 => 'Agent Lv.1',
      };

  /// 设置页下拉菜单里的选项说明（该档位「托管什么」，一句话）。
  String get menuDetail => switch (this) {
        AgentModeLevel.off => '使用传统 Chat 方式',
        AgentModeLevel.lv1 => '世界状态与记忆总结将由 Agent 托管',
      };

  /// Chat 页左下角徽标文本（联网同款黄色样式；关闭时为空串）。
  String get badge => switch (this) {
        AgentModeLevel.off => '',
        AgentModeLevel.lv1 => 'Agent Lv.1 On (BETA)',
      };

  /// 是否开启 Agent 流程（当前仅 Lv.1）。
  bool get isOn => this != AgentModeLevel.off;

  /// 解析本地配置值：非 int / 未知值（含已移除的 Lv.2 值 `2`）一律回退
  /// [off]（不猜测档位）。
  static AgentModeLevel parse(Object? raw) {
    if (raw is int) {
      for (final level in AgentModeLevel.values) {
        if (level.id == raw) return level;
      }
    }
    return AgentModeLevel.off;
  }
}
