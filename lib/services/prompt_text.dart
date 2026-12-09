/// **文本取用契约**（不依赖 Flutter）：system / user / Agent 阶段回合指令。
///
/// 与 `prompt_interface.dart` 的分工：
/// - 本文件 = 只产出**文本**的契约与请求对象（纯 Dart，任何工具 / 脚本可直接引用）；
/// - `prompt_interface.dart` = 聚合门面 + **工具集**契约（工具类型依赖抓取服务，
///   因此那一半带 Flutter 依赖）+ 版本绑定。
///
/// 库使用方（如 `tool/preview_prompt.dart`、未来的 CLI）可以只引用本文件 +
/// 某个文本实现，避免把 Flutter 依赖带进纯 Dart 环境。
library;

import '../models/book.dart';
import '../models/mod.dart';
import '../models/prompt_language.dart';
import '../models/round.dart';
import 'agent/state/agent_state_working_copy.dart';
import 'memory_merge_planner.dart';

/// 生成模式：决定取用哪一份文本契约。
///
/// v1 / v2 提示词已移除后，本枚举是**唯一真源**：`prompt_v3_sections` /
/// `prompt_v3_build` / `prompt_v3_context` / `AgentModeProfile` 都由它分派
/// （不再有格式规格对象）。
///
/// 历史上的 `agentLv2`（完整 Agent：正文三小节 + 六状态工具）已移除；其提示词
/// 模板不再生成，多栏目工具框架仍保留在 `agent/state/` 下供后续档位复用。
enum PromptMode {
  /// 聊天模式：6 个二级标题区块（剧情演绎 → … → 记忆总结）。
  chat,

  /// Agent **Lv.1**：4 个区块（排除 `## 世界状态` / `## 记忆总结`）+
  /// 世界 / 历史工具契约。
  agentLv1,
}

/// 修改轮（按意见重写某一轮）的目标描述（见 `docs/prompt_v3_context.md` §二）。
///
/// 与 [PromptRequest.lastRound] 的分工：
/// - [PromptRequest.lastRound] = **生成基座**，即被重写轮的**上一轮**——上轮时间、
///   状态快照与记忆总结都取自它（工具读取到的信息也停在上一轮）；
/// - 本对象 = **被重写的是哪一轮**，只提供头部「重写第 {轮次} 轮」与「此轮时间」。
class RewriteTarget {
  const RewriteTarget({required this.roundIndex, this.roundTime = ''});

  /// 被重写的轮号（裸数字）。
  final int roundIndex;

  /// 被重写轮的「此轮时间」= 该轮**当前代**的 `## 当前时间`（空则整行不注入）。
  final String roundTime;
}

/// 取用 system / user 文本所需的全部上下文。
///
/// 所有字段都是**已经取好的数据**：接口不查数据库、不扫世界书、不解析 Mod。
class PromptRequest {
  const PromptRequest({
    required this.book,
    required this.mode,
    this.lastRound,
    this.userInput = '',
    this.worldBookEntries = '',
    this.mods,
    this.rewrite,
    this.toolNames = const [],
    this.fullCharacterStateRewrite = false,
    this.language = PromptLanguage.zh,
  });

  /// 本书（书籍名 / 分类 / 设定 / 文笔 / 角色类别 / 记忆合并档位等全在内）。
  final Book book;

  /// 提示词模式：Chat / Agent Lv.1。
  final PromptMode mode;

  /// 生成基座轮（首轮为 null）：上轮时间、状态快照与记忆总结的来源。
  /// 修改轮下 = 被重写轮的上一轮（工具读取到的信息也停在上一轮）。
  final Round? lastRound;

  /// 本轮用户输入（修改轮下 = 用户填写的修改意见）。
  final String userInput;

  /// 已按关键词命中筛好的世界书条目文本（扫描在调用方完成）。
  final String worldBookEntries;

  /// 本书启用的 Mod 束（七段：前置 / 后置 / 最高优先约束 / 通用约束 / 设定 / 世界书 / 文笔）。
  final ModsBundle? mods;

  /// 修改轮目标（null = 新建轮）。
  ///
  /// 非 null 时 [lastRound] 是**被重写轮的上一轮**（生成基座），[userInput] 是用户
  /// 填写的修改意见；`user()` 因此走「重写第 {轮次} 轮」模板，其余与新建轮同构。
  final RewriteTarget? rewrite;

  /// 本轮**实际注册**的工具名（`['narrchat_readHistory', …]`）。
  ///
  /// 只用来生成 `accordEnding` 的简要工具指南：空列表 = 本轮没有工具 = 指南整块
  /// 删；不认识的工具名被忽略（不映射、不报错）——工具清单的真源永远是
  /// `AgentToolSource.tools()`，这里只是同一轮注册结果的名字投影。
  final List<String> toolNames;

  /// 「每轮全量重写角色状态栏」设置（默认关）。
  ///
  /// - `false`：本轮只写出场角色 + 待删除角色，应用把增量合并进上一轮；
  /// - `true`：本轮全量重写，重要角色保留、不重要的配角 / 路人可省略。
  ///
  /// 只影响提示词文本；落库策略由 `RoundProvider` 按同一开关决定。
  final bool fullCharacterStateRewrite;

  /// 内置提示词语言（默认中文）。
  ///
  /// 只决定**程序内置文案**取哪一版；[book] / [userInput] / [mods] 里的用户内容
  /// 原样注入，不翻译。输出协议记号（区块标题、记忆占位符）两种语言共用。
  final PromptLanguage language;
}

/// 取用 Agent 阶段回合指令所需的上下文（按步骤取用，未用到的字段忽略）。
class AgentStageRequest {
  const AgentStageRequest({
    this.workingCopy,
    this.memoryMergePlan,
    this.first = true,
    this.problems = const [],
    this.fullCharacterStateRewrite = false,
    this.missingSections = const [],
    this.language = PromptLanguage.zh,
  });

  /// 本轮状态工作副本（维护步判定「本轮条目 / 合并是否落地」必需）。
  final AgentStateWorkingCopy? workingCopy;

  /// 本轮应执行的记忆合并动作（无动作时 null）。
  final MemoryMergePlan? memoryMergePlan;

  /// 主回合 = true，修复回合 = false。
  final bool first;

  /// 维护 / 修复回合的待修清单（应用侧缺口，未排序未截断）。
  final List<String> problems;

  /// 正文回合的角色状态形态（设置项「每轮全量重写角色状态栏」）。
  ///
  /// 只影响正文回合指令里那句角色状态要求；调研 / 维护回合忽略。
  final bool fullCharacterStateRewrite;

  /// 调研尚未读到的栏目（空 = 首次调研 / 两栏已齐全）。
  ///
  /// 非空时 [StageDirectiveSource.stagePrepare] 返回补读指令；正文回合则用它
  /// 追加一句补读提醒（调研阶段没能补齐时的最后一道护栏）。
  final List<AgentStateSection> missingSections;

  /// 内置指令语言（默认中文）；阶段指令与 system 必须使用同一语言。
  final PromptLanguage language;
}

/// **system**（instructions）文本源。
abstract interface class SystemPromptSource {
  /// 返回**拼合完成**的 system 文本：调用方不得再增删改写（线路层只负责把它
  /// 放进 `system` 消息或 `instructions` 字段）。
  String system(PromptRequest request);
}

/// **按模块切分**的 system 文本源（调试 / 预览 / 测试用）。
///
/// [SystemPromptSource.system] 就是把这里各模块的 [PromptSection.text] 用**一个
/// 空行**串起来（空模块本来就不出现），所以两者永远不会打架：要报文用 `system()`，
/// 要断言 / 预览某一块就用 `systemSections()`。
abstract interface class SystemSectionSource {
  /// 按拼合顺序返回 system 的模块；空模块不出现。
  List<PromptSection> systemSections(PromptRequest request);
}

/// system 里的一个模块：稳定的名字 + 拼好的一段正文。
///
/// [name] 是测试与预览的锚点（改名等于改测试锚点，别随手改）；[text] 不含模块
/// 之间那一个空行。
class PromptSection {
  const PromptSection({required this.name, required this.text});

  /// 稳定标识：`must` / `accord` / `extra` / `about` / `setting` /
  /// `writingStyle` / `accordEnding` / `mustReverse`。
  final String name;

  /// 该模块的最终正文。
  final String text;

  @override
  String toString() => 'PromptSection($name, ${text.length} chars)';
}

/// **本轮 user 消息**文本源（历史 user / assistant 消息不在此列）。
abstract interface class UserPromptSource {
  /// 返回**拼合完成**的本轮 user 消息文本。
  String user(PromptRequest request);
}

/// **Agent 阶段回合指令**文本源。
///
/// 返回该回合 `role: user` 消息的正文（调用方包成消息条目）。各阶段回合指令是
/// 「同一轮内追加的指令」，不属于 system / 用户输入本身。
abstract interface class StageDirectiveSource {
  /// 调研回合：世界与记忆在**同一次响应**中一并读取（各一次）+ 按需联网；
  /// 不写状态 / 正文，文本零输出。缺栏时返回补读指令（执行器兜底）。
  String stagePrepare(AgentStageRequest request);

  /// 正文回合：调研结束后直接写 4 区块正文；状态维护留到维护步。
  /// 调研仍缺栏时在尾部追加补读提醒。
  String stageStory(AgentStageRequest request);

  /// 维护 / 修复回合：维护世界状态与记忆总结（同一次响应两个编辑调用）。
  String stageState(AgentStageRequest request);
}
