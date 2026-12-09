import '../../../models/prompt_language.dart';
import 'agent_state_working_copy.dart';
import 'state_tools.dart';

/// 状态维护缺口：正文产出后判断维护步还要修什么。
///
/// 判定完全基于应用侧工作副本（谁被编辑过 / 谁被声明过无变化 / 栏目是否逐字节
/// 没动），**不依赖模型自述**——模型说「已更新」不算更新。
/// 当前时间属于**正文**（`## 当前时间` 小节由模型输出、应用解析写入），
/// 故不在此判定范围内；时间缺失时正文沿用上一轮时间（不算缺口）。
///
/// 判定范围由 [inspectState] 的 `sections` 决定（档位差异）：
/// 当前唯一 Agent 档位（Lv.1）托管**世界状态 + 历史（记忆总结）**两栏。
/// 角色状态随正文携带，**没有工具、也没有角色块级别的检查**（Agent Lv.2 的角色
/// 工具与懒修改检查已随该档位一起删除）。
enum StateGapKind {
  /// 栏目本轮完全没被处理（既没编辑，也没 `op=noChange` 声明）。
  sectionUntouched,

  /// 栏目本轮与上一轮逐字节相同（含只声明 noChange 的情形）。
  sectionUnchanged,
}

/// 单个缺口：同时给出面向模型的指令行 [modelText] 与面向用户的提示行 [uiText]。
class StateGap {
  const StateGap({
    required this.kind,
    required this.section,
    this.language = PromptLanguage.zh,
  });

  final StateGapKind kind;

  /// 缺口所属栏目。
  final AgentStateSection section;

  /// 面向模型文案的语言（默认中文；与 system / 工具定义保持一致）。
  final PromptLanguage language;

  /// 面向模型：默认中文；英文模式给英文（协议块标签保持中文）。
  ///
  /// 工具名按栏目取（栏目拆分后，「该调哪个编辑器」本身也是信息）。
  /// 文案里保留 `<${section.tag}>` 小写标签，维护回合清单的优先级排序依赖它。
  String get modelText {
    final editTool = agentEditToolName(section);
    if (language.isEnglish) {
      return switch (kind) {
        StateGapKind.sectionUntouched =>
          'The "<${section.tag}>" section was neither edited nor declared '
              'unchanged this round. Call $editTool for it once (if it truly '
              'did not change, use `op=noChange` with a non-empty `reason`).',
        StateGapKind.sectionUnchanged =>
          'The "<${section.tag}>" section is byte-for-byte identical to the '
              'previous round, but the plot has advanced. Use $editTool with '
              'anchors copied from the latest read result to make a **real** '
              'edit.',
      };
    }
    return switch (kind) {
      StateGapKind.sectionUntouched =>
        '「<${section.tag}>」栏目本轮既没编辑、也没声明无变化。'
            '请对该栏目调用一次 $editTool'
            '（确实没变就写 `op=noChange` + 非空 `reason`）。',
      StateGapKind.sectionUnchanged =>
        '「<${section.tag}>」栏目与上一轮逐字节相同，可剧情已经推进了。'
            '请用 $editTool 按最新读取结果里的原文锚点做**实际**编辑。',
    };
  }

  /// 面向用户：维护回合用尽后仍存在的缺项（常驻提示）。
  String get uiText => switch (kind) {
    StateGapKind.sectionUntouched => '${section.label}本轮未更新',
    StateGapKind.sectionUnchanged => '${section.label}本轮无实际变化',
  };
}

/// 判定本轮状态维护缺口（返回空列表 = 维护步没有待修项）。
///
/// [copy] 是本轮工作副本（各步已执行过的状态工具结果）。[sections] 限定参与
/// 判定的栏目（缺省 = 两个工具栏目全部，即 [AgentStateSection.values]）。
/// 当前时间不参与判定（属于正文，见类文档）。
List<StateGap> inspectState({
  required AgentStateWorkingCopy copy,
  List<AgentStateSection>? sections,
  PromptLanguage language = PromptLanguage.zh,
}) {
  final gaps = <StateGap>[];
  for (final section in sections ?? AgentStateSection.values) {
    final touched = copy.touchedSections.contains(section);
    final declared = copy.declaredUnchanged.containsKey(section);
    if (!touched && !declared) {
      gaps.add(
        StateGap(
          kind: StateGapKind.sectionUntouched,
          section: section,
          language: language,
        ),
      );
      continue;
    }
    // 做过真实编辑却整栏一字未动（set 回原值 / 删了又加回来）：视为无效编辑。
    // 显式声明 noChange 属于合法路径；记忆栏目的「本轮条目」把关在 applyEdits 内
    // （失败会进模型反馈）。
    if (touched &&
        !declared &&
        section != AgentStateSection.memorySummary &&
        copy.sectionText(section) == copy.sectionBaseText(section)) {
      gaps.add(
        StateGap(
          kind: StateGapKind.sectionUnchanged,
          section: section,
          language: language,
        ),
      );
    }
  }
  return gaps;
}
