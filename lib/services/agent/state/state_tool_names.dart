/// 状态工具名（**单一真源**：提示词契约、工具注册、缺口指令都引用这里）。
///
/// 四个工具按栏目成对拆分：世界状态与历史（记忆总结）各一个**只读**读取器与一个
/// **锚定式编辑**编辑器（实现见 `state_tools.dart`）。命名遵循「`narrchat_` 前缀 +
/// 小驼峰」规范（见 `docs/agent_tools.md`）。
///
/// 当前唯一 Agent 档位（Lv.1）注册这两对（四个工具）。**角色状态没有工具**：
/// 它随正文 `## 角色状态` 小节携带；Agent Lv.2 遗留的角色读写两件已随该档位
/// 一起删除。
library;

/// 世界状态读取（只返回 `<worldState>` 块）。
const String kReadWorldStateToolName = 'narrchat_readWorldState';

/// 历史（记忆总结）读取（只返回 `<memorySummary>` 块）。
const String kReadHistoryToolName = 'narrchat_readHistory';

/// 世界状态编辑（锚定式文本替换）。
const String kEditWorldStateToolName = 'narrchat_editWorldState';

/// 历史（记忆总结）编辑（锚定式文本替换；每轮恰一条本轮条目）。
const String kEditHistoryToolName = 'narrchat_editHistory';

/// 全部状态工具（读取器在前、编辑器在后：与 `buildStateTools` 的注册顺序一致）。
const List<String> kStateToolNames = [
  kReadWorldStateToolName,
  kReadHistoryToolName,
  kEditWorldStateToolName,
  kEditHistoryToolName,
];
