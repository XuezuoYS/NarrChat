import '../../../models/prompt_language.dart';
import '../../../utils/memory_entry_format.dart';
import '../agent_activity.dart';
import '../narr_agent_tool.dart';
import 'agent_state_working_copy.dart';
import 'state_edit_rules.dart';
import 'state_tool_names.dart';

export 'state_tool_names.dart';

/// 四个锚定式状态工具（**每个栏目一读一写**），全部作用于本轮「工作副本」
/// （[AgentStateWorkingCopy]）：
///
/// | 栏目 | 读取 | 编辑 |
/// |---|---|---|
/// | 世界状态 | [kReadWorldStateToolName] | [kEditWorldStateToolName] |
/// | 历史（记忆总结） | [kReadHistoryToolName] | [kEditHistoryToolName] |
///
/// 当前唯一 Agent 档位（Lv.1）注册这两对（调研回合各读一次、维护回合各写一次）。
/// **角色状态没有工具**：它仍随正文 `## 角色状态` 小节携带。Agent Lv.2 的遗留
/// （角色读 / 写两个工具与角色块级懒修改检查）已随该档位一起删除。
///
/// 拆分动机（相对合并版 `narrchat_readState` / `narrchat_editSection`）：
/// - **读多少给多少**：读取器只回自己那一栏的 `<tag>` 块，模型不必先拿到整份
///   状态才能改一行；同栏旧读取结果自动剔除（每栏只保留最新一份）；
/// - **锚点归属唯一**：编辑器只改自己那一栏，`before` 必须来自**该栏**读取器
///   的结果，不再靠 `section` 参数对应关系；
/// - **档位可分**：工具栏目由档位档案（`AgentModeProfile.toolSections`）决定。
///
/// 编辑仍是**锚定式文本替换**（不用行号）：`before` 原文锚点 + 唯一匹配校验
/// （逐字 → 归一化 → 行内子串三级放宽），命中只替换该段行，未触及的行字节级
/// 保留；`append` 追加到栏目末尾；`noChange` 必须附 `reason`。**世界状态与历史
/// 共用同一套文本编辑规则**（文案真源 = `state_edit_rules.dart`，执行路径 =
/// [_SectionEditTool.run] + `AgentStateWorkingCopy.applyEdits`）。
/// 时间不属于任何工具：它是正文的 `## 当前时间` 小节，由应用从正文解析写入
/// 工作副本。
///
/// 工具 `description` 默认简明中文；英文模式下整段英文（只保留工具名
/// `narrchat_*`、状态块标签 `<worldState>` / `<memorySummary>`、`op` 取值与
/// 输出协议记号）。两版共享同一套 schema 与执行路径，见
/// `docs/prompt_language.md`。

/// 栏目 → 读取工具名（映射真源：[AgentStateSection.readToolName]）。
String agentReadToolName(AgentStateSection section) => section.readToolName;

/// 栏目 → 编辑工具名（映射真源：[AgentStateSection.editToolName]）。
String agentEditToolName(AgentStateSection section) => section.editToolName;

/// 按 [sections] 组装状态工具集：**全部读取器在前、编辑器在后**（同一档位的
/// 顺序恒定，各阶段共用同一份 schema，服务商上下文缓存前缀不受影响）。
List<NarrAgentTool> buildStateTools(
  AgentStateWorkingCopy workingCopy, {
  required List<AgentStateSection> sections,
  PromptLanguage language = PromptLanguage.zh,
}) => [
  for (final section in sections) _readTool(workingCopy, section, language),
  for (final section in sections) _editTool(workingCopy, section, language),
];

NarrAgentTool _readTool(
  AgentStateWorkingCopy copy,
  AgentStateSection section,
  PromptLanguage language,
) => switch (section) {
  AgentStateSection.worldState => NarrchatReadWorldStateTool(
    copy,
    language: language,
  ),
  AgentStateSection.memorySummary => NarrchatReadHistoryTool(
    copy,
    language: language,
  ),
};

NarrAgentTool _editTool(
  AgentStateWorkingCopy copy,
  AgentStateSection section,
  PromptLanguage language,
) => switch (section) {
  AgentStateSection.worldState => NarrchatEditWorldStateTool(
    copy,
    language: language,
  ),
  AgentStateSection.memorySummary => NarrchatEditHistoryTool(
    copy,
    language: language,
  ),
};

// -----------------------------------------------------------------------------
// 读取器
// -----------------------------------------------------------------------------

/// 状态读取器基类：纯只读、幂等、无副作用。
///
/// 返回值 = **该栏目**工作副本当前渲染（调研 / 正文回合调用 = 上一轮库内状态；
/// 维护回合调用 = 上一轮 + 本轮正文之后的状态），应用侧无需区分调用时机。
abstract class _SectionReadTool implements NarrAgentTool {
  _SectionReadTool(this.workingCopy, this.section, this.language);

  final AgentStateWorkingCopy workingCopy;
  final AgentStateSection section;
  final PromptLanguage language;

  @override
  String get name => agentReadToolName(section);

  @override
  bool get isReadOnly => true;

  @override
  AgentActivityType get activityType => AgentActivityType.tooling;

  @override
  Map<String, dynamic> get parameters => {
    'type': 'object',
    'properties': {
      'round': {
        'type': 'integer',
        'description': language.isEnglish
            ? 'Current round number (for reference only; optional).'
            : '本轮轮号（仅供核对，可不传）。',
      },
    },
    'required': <String>[],
  };

  @override
  Future<AgentToolResult> run(Map<String, dynamic> arguments) async =>
      AgentToolResult(
        success: true,
        content: workingCopy.renderSection(section),
        summary: '已读取${section.label}（<${section.tag}> 块）',
      );
}

/// `narrchat_readWorldState`：读取 `<worldState>` 块。
class NarrchatReadWorldStateTool extends _SectionReadTool {
  NarrchatReadWorldStateTool(
    AgentStateWorkingCopy workingCopy, {
    PromptLanguage language = PromptLanguage.zh,
  }) : super(workingCopy, AgentStateSection.worldState, language);

  @override
  String get description => language.isEnglish
      ? 'Read-only: returns the current `<worldState>` block (world / scene '
            'state as of now). It is the only correct anchor source for '
            '$kEditWorldStateToolName; `before` must be copied verbatim from '
            'here. During the research phase, call it in the **same response** '
            'as the other section readers. Do not write this block into your '
            'reply—it is input for you, not an output format.'
      : '只读回当前 `<worldState>` 块（截至此刻的世界 / 场景状态）。'
            '它是 $kEditWorldStateToolName 唯一正确的锚点来源，`before` 必须从'
            '这里逐字复制。'
            '调研阶段须与其余栏目的读取器在**同一次响应**中一并调用；'
            '不要把这个块写进回复——它是给你读的材料，不是你要输出的格式。';
}

/// `narrchat_readHistory`：读取 `<memorySummary>` 块（历史 / 记忆总结）。
class NarrchatReadHistoryTool extends _SectionReadTool {
  NarrchatReadHistoryTool(
    AgentStateWorkingCopy workingCopy, {
    PromptLanguage language = PromptLanguage.zh,
  }) : super(workingCopy, AgentStateSection.memorySummary, language);

  @override
  String get description => language.isEnglish
      ? 'Read-only: returns the current `<memorySummary>` block (history / '
            'memory summary: one entry per round in the format '
            '`$kMemoryEntryFormat`). Read it **once before writing** each '
            'round—past rounds are the basis for this round\'s outline and new '
            'memory entry. It is the only correct anchor source for '
            '$kEditHistoryToolName; `before` must be copied verbatim from '
            'here. During the research phase, call it in the **same response** '
            'as the other section readers; repeat reads in the same round are '
            'rejected—reuse the block already in the conversation. Do not '
            'write this block into your reply.\n'
            '$kMemoryEntryFormatPrecedenceEn'
      : '只读回当前 `<memorySummary>` 块（历史 / 记忆总结：每轮一条 '
            '`$kMemoryEntryFormat`）。每轮**只在动笔前读一次**——以往轮次是本轮'
            '大纲与新记忆条目的依据；它是 $kEditHistoryToolName 唯一正确的锚点'
            '来源，`before` 必须从这里逐字复制。调研阶段须与其余栏目的读取器在'
            '**同一次响应**中一并调用；同一轮里重复读取会被拒绝，'
            '复用对话中已有的块；不要把这个块写进回复。\n'
            '$kMemoryEntryFormatPrecedence';
}

// -----------------------------------------------------------------------------
// 编辑器
// -----------------------------------------------------------------------------

/// 状态编辑器基类：锚定式文本替换（一次调用只改自己那一栏）。
///
/// 世界状态与历史两个编辑器**共用同一套文本编辑规则**：描述里的规则段来自
/// [stateEditRuleText]（文案单一真源），执行路径就是这里的 [run] + 工作副本的
/// `applyEdits`，报错也由同一处产出——差别只剩「本栏特有要求」那几句。
abstract class _SectionEditTool implements NarrAgentTool {
  _SectionEditTool(this.workingCopy, this.section, this.language);

  final AgentStateWorkingCopy workingCopy;
  final AgentStateSection section;
  final PromptLanguage language;

  @override
  String get name => agentEditToolName(section);

  @override
  AgentActivityType get activityType => AgentActivityType.tooling;

  /// 编辑器会改动工作副本：非只读（参与正文轮闭环判定与状态失败反馈）。
  @override
  bool get isReadOnly => false;

  @override
  Map<String, dynamic> get parameters => {
    'type': 'object',
    'properties': {
      'edits': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'op': {
              'type': 'string',
              'enum': const [
                'append',
                'set',
                'insertAfter',
                'delete',
                'noChange',
                'reset',
              ],
            },
            'before': {
              'type': 'string',
              'description': language.isEnglish
                  ? 'Anchor: the original line(s), copied verbatim from '
                        'that section\'s read result (join consecutive '
                        'lines with `\\n`); required for `set` / '
                        '`insertAfter` / `delete`.'
                  : '锚点：从该栏目读取结果里逐字复制的原文行'
                        '（`\\n` 连接连续多行）；`set` / `insertAfter` / '
                        '`delete` 必填。',
            },
            'newLine': {
              'type': 'string',
              'description': language.isEnglish
                  ? 'New content: a new line for `append` / '
                        '`insertAfter`, replacement text for `set`, or the '
                        'full new section text for `reset`.'
                  : '新内容：`append` / `insertAfter` 是新增行，'
                        '`set` 是替换文本，`reset` 是整栏新全文。',
            },
            'reason': {
              'type': 'string',
              'description': language.isEnglish
                  ? 'Required for `op=noChange`: one sentence explaining '
                        'why this section truly did not change this round.'
                  : '`op=noChange` 必填：一句话说明本轮确实没变的原因。',
            },
          },
          'required': ['op'],
        },
      },
    },
    'required': ['edits'],
  };

  @override
  Future<AgentToolResult> run(Map<String, dynamic> arguments) async {
    final rawEdits = arguments['edits'];
    if (rawEdits is! List) {
      final message = language.isEnglish
          ? 'edits must be an array.'
          : 'edits 必须是数组。';
      return AgentToolResult(
        success: false,
        content: message,
        summary: message,
      );
    }
    final edits = <AgentLineEdit>[];
    for (final e in rawEdits) {
      if (e is! Map) continue;
      // 旧版行号参数（line / after）：明确报错引导改用 before 锚点。
      if (e['line'] != null) {
        final message = language.isEnglish
            ? 'The line-number parameter (line) is deprecated: line-number '
                  'edits drift easily. Use op=set/insertAfter/delete + before '
                  '(the original line copied verbatim from the state snapshot) '
                  'or op=append (append to the end of the section).'
            : '行号参数（line）已弃用：行号编辑易错位，'
                  '请改用 op=set/insertAfter/delete + before（从状态快照逐字'
                  '复制原行）或 op=append（追加到栏目末尾）。';
        return AgentToolResult(
          success: false,
          content: message,
          summary: language.isEnglish
              ? 'Line-number parameter deprecated'
              : '行号参数（line）已弃用',
        );
      }
      edits.add(
        AgentLineEdit(
          op: '${e['op'] ?? ''}',
          before: '${e['before'] ?? ''}',
          newLine: '${e['newLine'] ?? ''}',
          reason: '${e['reason'] ?? ''}'.trim(),
        ),
      );
    }
    final result = workingCopy.applyEdits(section, edits);
    return AgentToolResult(
      success: result.applied,
      content: result.detail,
      summary: result.message,
    );
  }
}

/// `narrchat_editWorldState`：世界状态栏目的锚定式行编辑。
///
/// 规则文案与 `narrchat_editHistory` **同源**（[stateEditRuleText]），这里只补
/// 世界状态自己的要求；角色编辑器不参与本次收敛。
class NarrchatEditWorldStateTool extends _SectionEditTool {
  NarrchatEditWorldStateTool(
    AgentStateWorkingCopy workingCopy, {
    PromptLanguage language = PromptLanguage.zh,
  }) : super(workingCopy, AgentStateSection.worldState, language);

  @override
  String get description => language.isEnglish
      ? 'Edit the **world state** section (`<worldState>`) line by line: '
            '${stateEditRuleText(readToolName: kReadWorldStateToolName, language: PromptLanguage.en)}'
            'New plot points and changes to place / situation / environment '
            'in the body are real edits; do not use `noChange` to avoid them. '
            'For an empty section, append lines or use `reset` to write the '
            'full text at once. During the maintenance step, call this in the '
            'same response as `$kEditHistoryToolName`.'
      : '按行编辑**世界状态**栏目（`<worldState>`）：'
            '${stateEditRuleText(readToolName: kReadWorldStateToolName)}'
            '正文里新发生的情节要点、地点 / 局势 / 环境的变化就是真实编辑，'
            '不要用 `noChange` 回避；空栏目首次写入可逐行 `append`，'
            '或用 `reset` 一次写全。维护阶段须与 `$kEditHistoryToolName` '
            '在同一次响应中一并调用。';
}

/// `narrchat_editHistory`：历史（记忆总结）栏目的锚定式行编辑。
///
/// 与 `narrchat_editWorldState` 共用同一段规则文案（[stateEditRuleText]）与同一条
/// 执行路径，这里只补记忆栏独有的硬要求（每轮恰一条、不接受 `noChange`、合并）。
class NarrchatEditHistoryTool extends _SectionEditTool {
  NarrchatEditHistoryTool(
    AgentStateWorkingCopy workingCopy, {
    PromptLanguage language = PromptLanguage.zh,
  }) : super(workingCopy, AgentStateSection.memorySummary, language);

  @override
  String get description => language.isEnglish
      ? 'Edit the **history / memory summary** section (`<memorySummary>`) '
            'line by line: '
            '${stateEditRuleText(readToolName: kReadHistoryToolName, language: PromptLanguage.en)}'
            'This section has exactly one entry per round in the format '
            '`$kMemoryEntryFormat`. This round you must append **exactly one** '
            'entry with `op=append` (`{轮次}` = this round\'s bare number; '
            '`{时间}` = this round\'s body `## 当前时间`). `op=noChange` is '
            '**not accepted** here. Use `op=set` / `delete` to correct '
            'existing entries, and when this round\'s instruction requires a '
            'merge, replace the range with a merged entry '
            '`$kMemoryMergedEntryFormat` (one `op=set`, `before` = the '
            'original entries joined by `\\n`); only merge when instructed '
            'this round. During the maintenance step, call this in the same '
            'response as `$kEditWorldStateToolName`.\n'
            '$kMemoryEntryFormatPrecedenceEn'
      : '按行编辑**历史 / 记忆总结**栏目（`<memorySummary>`）：'
            '${stateEditRuleText(readToolName: kReadHistoryToolName)}'
            '本栏每轮一条 `$kMemoryEntryFormat`，本轮必须用 `op=append` 追加'
            '**恰好一条**（`{轮次}` = 本轮轮号的裸数字；`{时间}` = 本轮正文的 '
            '`## 当前时间`）；'
            '本栏**不接受** `op=noChange`；`op=set` / `delete` 用于修正既有条目，'
            '以及在本轮指令要求合并时把区间改成一条合并条目 '
            '`$kMemoryMergedEntryFormat`（一条 `op=set`，`before` = 那几行条目'
            '原文用 \\n 连接）——'
            '仅在本轮指令要求合并时才做。'
            '维护阶段须与 `$kEditWorldStateToolName` 在同一次响应中一并调用。'
            '\n$kMemoryEntryFormatPrecedence';
}
