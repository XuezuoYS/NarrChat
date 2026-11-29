import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/models/agent_mode_level.dart';
import 'package:narrchat/models/book.dart';
import 'package:narrchat/models/mod.dart';
import 'package:narrchat/models/round.dart';
import 'package:narrchat/services/agent/fetch_page_tool.dart';
import 'package:narrchat/services/agent/state/agent_state_working_copy.dart';
import 'package:narrchat/services/agent/state/state_coverage.dart';
import 'package:narrchat/services/agent/state/state_tools.dart';
import 'package:narrchat/services/agent/web_search_tool.dart';
import 'package:narrchat/services/character_state_merge.dart';
import 'package:narrchat/services/memory_merge_planner.dart';
import 'package:narrchat/services/prompt_interface.dart';
import 'package:narrchat/services/prompt_v3_build.dart';
import 'package:narrchat/services/prompt_v3_context.dart';
import 'package:narrchat/services/prompt_v3_sections.dart';
import 'package:narrchat/utils/memory_entry_format.dart';

/// 内置提示词（Mod 除外）的**占位符约定**守护（v3）。
///
/// 约定（真源：`docs/prompt_v3_system.md` §五「不举例」+ `prompt_v3_sections.dart`）：
/// - 涉及具体取值的位置一律写成 `{中文名}`——`{轮次}` / `{时间}` / `{记忆内容}` /
///   `{开头轮}` / `{开头轮时间}` / `{类别名}` / `{角色名}` / `{属性名}` / `{属性值}`；
/// - **不得出现具体案例示例**（写死的角色名 / 类别名 / 日期取值），也不得回退到
///   旧写法（`<时间>` / `<一句话概括>` / `xxx` / `{name}`）。
///
/// 理由：示例只表达**形状**，写死的取值会被模型当成设定照抄，也与用户实际书籍
/// 设定冲突。覆盖范围 = v3 全部文本块与两种模式的真实组装产物、8 个工具的
/// `description`、缺口指令（[StateGap.modelText]）；Mod 文案不受本约定约束。
void main() {
  const book = Book(title: '占位符书', category: '玄幻');
  const lastRound = Round(
    id: 1,
    bookUuid: 'b1',
    roundIndex: 1,
    currentTime: '第一天',
  );

  AgentStateWorkingCopy workingCopy() => AgentStateWorkingCopy(
    roundIndex: 2,
    lastRound: const Round(id: 1, bookUuid: 'b1', roundIndex: 1),
  );

  /// 全部内置（Mod 除外）模型面向文案。
  List<String> modelFacingTexts() {
    final mergePlan = planMemoryMerge(
      memoryText: [
        for (var i = 1; i <= 10; i++) '- $i | 第$i天 | 事件$i。',
      ].join('\n'),
      tier: 5,
      newRoundIndex: 11,
    );
    final texts = <String>[
      PromptV3Sections.mustSegment1,
      PromptV3Sections.generalOutputContract,
      PromptV3Sections.characterStateFormat,
      PromptV3Sections.characterStateFormatFull,
      PromptV3Sections.characterStateCompleteness,
      PromptV3Sections.characterStateCompletenessFull,
      PromptV3Sections.memoryEntryFormat(),
      PromptV3Sections.memoryMergePolicy(0),
      PromptV3Sections.memoryMergePolicy(5),
      PromptV3Sections.memoryMergePolicy(10),
      PromptV3Sections.stateToolContract(),
      PromptV3Sections.styleReferenceLead,
      PromptV3Sections.writingRequirementsTitle,
      PromptV3Sections.styleToneClosing,
      ...PromptV3Sections.toolGuideLines.values,
      ...PromptV3Context.memoryMergeChatNote(mergePlan),
      PromptV3Context.stylePriorityUser,
      PromptV3Context.stagePrepareText,
      PromptV3Context.stagePrepareRepairText(
        const [AgentStateSection.memorySummary],
      ),
      PromptV3Context.stageStoryText,
      PromptV3Context.stageStoryTextFull,
      const PromptV3Context().stageStory(
        const AgentStageRequest(
          missingSections: [AgentStateSection.worldState],
        ),
      ),
      PromptV3Context.stateHeadMain,
      PromptV3Context.stateHeadFix,
      PromptV3Context.stateHeadEntryExists,
    ];
    for (final mode in PromptMode.values) {
      final request = PromptRequest(
        book: book,
        mode: mode,
        lastRound: lastRound,
        userInput: '输入',
        toolNames: promptToolNames(
          level: mode == PromptMode.chat
              ? AgentModeLevel.off
              : AgentModeLevel.lv1,
          useSearch: true,
        ),
      );
      texts
        ..add(PromptV3Sections.accord(mode, 0))
        ..add(PromptV3Sections.accord(mode, 5))
        ..add(PromptV3Context.roundContract(mode))
        ..add(
          PromptV3Sections.accord(mode, 0, fullCharacterStateRewrite: true),
        )
        ..add(
          PromptV3Context.roundContract(
            mode,
            fullCharacterStateRewrite: true,
          ),
        )
        ..add(const PromptV3Build().system(request))
        ..add(
          const PromptV3Build().system(
            PromptRequest(
              book: book,
              mode: mode,
              lastRound: lastRound,
              userInput: '输入',
              fullCharacterStateRewrite: true,
            ),
          ),
        )
        ..add(const PromptV3Context().user(request))
        ..add(
          const PromptV3Context().user(
            PromptRequest(
              book: book,
              mode: mode,
              lastRound: lastRound,
              userInput: '输入',
              fullCharacterStateRewrite: true,
            ),
          ),
        )
        // 修改轮（按意见重写某轮）：与新建轮同构的另一份 user 模板，同样受
        // 「不举例 / 只用中文占位符」约束。
        ..add(
          const PromptV3Context().user(
            PromptRequest(
              book: book,
              mode: mode,
              lastRound: lastRound,
              userInput: '输入',
              rewrite: RewriteTarget(roundIndex: 2, roundTime: '第一天'),
            ),
          ),
        );
    }
    final copy = workingCopy();
    texts
      ..add(WebSearchTool().description)
      ..add(FetchPageTool().description)
      ..addAll(
        buildStateTools(
          copy,
          sections: AgentStateSection.values,
        ).map((tool) => tool.description),
      );
    for (final kind in StateGapKind.values) {
      texts.add(
        StateGap(
          kind: kind,
          section: AgentStateSection.worldState,
        ).modelText,
      );
    }
    return texts;
  }

  /// 具体案例示例与旧占位写法（出现在内置文案里即失败）。
  const banned = [
    '# 主角', // 具体类别名（示例应写 {类别名}）
    '林远', // 具体角色名（示例应写 {角色名}）
    '苏清月',
    '第三天', // 具体日期取值（示例应写 {当前时间}）
    '午时',
    'xxx', // 旧占位写法
    '<时间>',
    '<当前时间>',
    '<一句话概括>',
    '{name}', // 旧占位写法（占位名统一用中文）
  ];

  test('内置文案（含 v3 两种模式实发文本）不含具体案例示例与旧占位写法', () {
    for (final text in modelFacingTexts()) {
      for (final token in banned) {
        expect(text, isNot(contains(token)), reason: '出现「$token」：$text');
      }
    }
  });

  test('记忆条目模板与格式优先级在 v3 两种模式与历史工具中统一', () {
    // 单一真源：新格式（带 `- ` 列表符）+ 合并条目模板。
    const template = kMemoryEntryFormat;
    expect(template, startsWith('- '));
    expect(template, contains('{轮次}'));
    expect(template, contains('{时间}'));
    expect(template, contains('{记忆内容}'));

    // 共用部分：单轮 + 合并两种形态都在，并声明「冲突时以本格式为准」。
    final format = PromptV3Sections.memoryEntryFormat();
    expect(format, contains(template));
    expect(format, contains(kMemoryMergedEntryFormat));
    expect(format, contains('以本格式为准'));

    // 两种模式组装出的 system 都带同一模板与合并策略。
    for (final mode in PromptMode.values) {
      final system = const PromptV3Build().system(
        PromptRequest(
          book: book,
          mode: mode,
          lastRound: lastRound,
          userInput: '输入',
        ),
      );
      expect(system, contains(template), reason: mode.name);
      expect(system, contains('# 记忆总结轮次合并：'), reason: mode.name);
    }

    // 历史读取器与编辑器描述引用同一模板（锚点来源与追加格式一致），
    // 并各自带上格式优先级行。
    final descriptions = {
      for (final tool in buildStateTools(
        workingCopy(),
        sections: AgentStateSection.values,
      ))
        tool.name: tool.description,
    };
    for (final name in const [kReadHistoryToolName, kEditHistoryToolName]) {
      expect(descriptions[name], contains(template), reason: name);
      expect(
        descriptions[name],
        contains(kMemoryEntryFormatPrecedence),
        reason: name,
      );
    }
  });

  test('角色状态形态：围栏内结构用中文占位符表达（不写死取值）', () {
    final delta = PromptV3Sections.characterStateFormat;
    final full = PromptV3Sections.characterStateFormatFull;
    for (final shared in [delta, full]) {
      for (final placeholder in const [
        '`# 类别名`',
        '`## 角色名`',
        '`- 属性名：属性值`',
      ]) {
        expect(shared, contains(placeholder), reason: '缺：$placeholder');
      }
      expect(shared, contains('围栏'), reason: '必须点明 `## 角色状态` 的围栏要求');
    }
    // 默认模式：只写出场角色 + 删除标记；全量模式：重要角色保留、配角可省略。
    expect(delta, contains('只写**本轮出场**的角色'));
    expect(delta, contains(CharacterStateMerge.deleteMarker));
    expect(delta, isNot(contains('未登场（本轮未出现）')));
    expect(full, contains('未登场（本轮未出现）'));
    expect(full, isNot(contains(CharacterStateMerge.deleteMarker)));
    // 默认模式的历史参考块：提示词必须点名 `<characterState>`；
    // 全量模式历史回归 `## 角色状态` 成品格式，不再提参考块。
    expect(delta, contains('<${CharacterStateMerge.referenceTag}>'));
    expect(delta, isNot(contains('历史消息里的 `## 角色状态`')));
    expect(full, isNot(contains('<${CharacterStateMerge.referenceTag}>')));
    // 容错点是应用侧实现细节，不写进给目标 AI 的提示词。
    expect(delta, isNot(contains('大小写与符号全半角')));
    expect(delta, isNot(contains('空格与换行不限')));
  });

  test('角色状态完整性要求：正向表述「无需写出 / 删除用标记」', () {
    final text = PromptV3Sections.characterStateCompleteness;
    expect(text, contains('未出场的角色无需在此写出'));
    expect(text, contains('应用会保留其上一轮状态'));
    expect(text, contains(CharacterStateMerge.deleteMarker));
    expect(text, contains('应用会删除该角色'));
    // 旧写法容易被模型读成「不能省略未出场角色来删除它」，不得再出现。
    expect(text, isNot(contains('不能用省略表示删除')));
    expect(text, isNot(contains('其它写法一律无效')));
    // 容错点不给目标 AI 看。
    expect(text, isNot(contains('大小写与符号全半角')));
    expect(text, isNot(contains('空格与换行不限')));
  });

  test('记忆合并档位文案带上 2T 上限口径（5 / 10）', () {
    expect(PromptV3Sections.memoryMergePolicy(5), contains('10（= 2 × 5）'));
    expect(PromptV3Sections.memoryMergePolicy(10), contains('20（= 2 × 10）'));
    expect(PromptV3Sections.memoryMergePolicy(0), contains('档位 0（关闭）'));
  });

  test('Mod 文案不受占位符约定约束（原样注入，不做替换）', () {
    const mods = ModsBundle(
      mustPrompts: '写死的角色名：林远',
      mustSegments: ['写死的角色名：林远'],
    );
    final system = const PromptV3Build().system(
      const PromptRequest(
        book: book,
        mode: PromptMode.chat,
        userInput: '输入',
        mods: mods,
      ),
    );
    expect(system, contains('写死的角色名：林远'));
  });
}
