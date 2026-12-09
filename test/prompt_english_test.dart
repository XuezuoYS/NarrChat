import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/models/agent_mode_level.dart';
import 'package:narrchat/models/book.dart';
import 'package:narrchat/models/mod.dart';
import 'package:narrchat/models/preset_mods.dart';
import 'package:narrchat/models/prompt_language.dart';
import 'package:narrchat/models/role_category.dart';
import 'package:narrchat/models/round.dart';
import 'package:narrchat/services/agent/fetch_page_tool.dart';
import 'package:narrchat/services/agent/state/agent_state_working_copy.dart';
import 'package:narrchat/services/agent/state/state_coverage.dart';
import 'package:narrchat/services/agent/web_search_tool.dart';
import 'package:narrchat/services/agent/web_tool_names.dart';
import 'package:narrchat/services/mods_bundle_builder.dart';
import 'package:narrchat/services/prompt_interface.dart';
import 'package:narrchat/services/prompt_v3_sections_en.dart';
import 'package:narrchat/services/wire_messages.dart';

/// 英文内置提示词验收：
/// - system / user / Agent 回合指令 / 工具描述与模型反馈全部英文；
/// - 只允许输出协议记号保留中文（见 [kAllowedProtocolTokens]）；
/// - 内置预置 Mod 的注入内容零中文，用户 Mod 原样保留。
void main() {
  /// 允许保留的中文协议记号（用户明确要求输出格式标题 / 占位符不变）。
  const allowedProtocolTokens = <String>[
    // 输出区块标题。
    '剧情演绎',
    '推荐行动',
    '当前时间',
    '世界状态',
    '角色状态',
    '记忆总结',
    // 推荐行动末条固定文案（UI 按字面量识别）。
    '自定义行动',
    // 角色状态格式里的占位说明。
    '类别名',
    '角色名',
    '属性名',
    '属性值',
    // 记忆条目模板占位符。
    '开头轮时间',
    '结尾轮时间',
    '开头轮',
    '结尾轮',
    '记忆内容',
    '轮次',
    '时间',
  ];

  String stripAllowed(String text) {
    var value = text;
    // 长的先替换，避免「开头轮时间」被「时间」提前拆掉。
    final sorted = [...allowedProtocolTokens]
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final token in sorted) {
      value = value.replaceAll(token, '');
    }
    return value;
  }

  bool hasUnexpectedHan(String text) =>
      RegExp(r'[\u3400-\u9fff]').hasMatch(stripAllowed(text));

  const book = Book(
    uuid: 'b1',
    title: 'Test Book',
    category: 'Fantasy',
    baseSetting: 'A mountain sect stands in the northern realm.',
    writingRequirements: 'Use dialogue to advance the plot.',
    writingStyle: 'Keep sentences short and concrete.',
    globalPrePrompt: 'Keep the suspense.',
    globalPostPrompt: 'Leave a hook at the end.',
    historyRounds: 2,
    memorySummaryRounds: 5,
    roleHierarchy: 'Lead > Supporting',
    roleCategories: [
      RoleCategory(name: 'Lead', format: '- Name:\n- Status:'),
      RoleCategory(name: 'Supporting', format: '- Name:\n- Attitude:'),
    ],
  );

  const lastRound = Round(
    id: 1,
    bookUuid: 'b1',
    roundIndex: 1,
    userInput: 'I walk into the sect.',
    aiNarrative: 'The gate towers in the mist.',
    worldState: '- Location: Green Cloud Sect\n- Weather: clear',
    characterState: '## Lead\n### Lian\n- Status: calm',
    memorySummary: '- 1 | Day 1 | The lead enters the sect.',
    currentTime: 'Day 1, noon',
  );

  ModsBundle englishMods() => const ModsBundleBuilder().build(
    mods: [...PresetMods.all, PresetMods.example],
    userInput: 'I enter the sect gate.',
    historyRounds: const [lastRound],
    language: PromptLanguage.en,
  );

  PromptRequest requestOf({
    PromptMode mode = PromptMode.chat,
    bool includeMods = true,
  }) => PromptRequest(
    book: book,
    mode: mode,
    lastRound: lastRound,
    userInput: 'I approach the main hall.',
    worldBookEntries: 'Green Cloud Sect is the largest sect in the north.',
    mods: includeMods ? englishMods() : null,
    toolNames: const [
      'narrchat_readWorldState',
      'narrchat_editWorldState',
      'narrchat_readHistory',
      'narrchat_editHistory',
      kWebSearchToolName,
      kWebFetchPageToolName,
    ],
    fullCharacterStateRewrite: false,
    language: PromptLanguage.en,
  );

  test('system：英文模块齐全，旧中文文案不再出现，协议记号之外无中文', () {
    final system = promptInterface.system(requestOf());
    expect(system, contains('You are an author who loves creation'));
    expect(system, contains('# General Output Contract:'));
    expect(system, contains('# General Constraints:'));
    expect(system, contains('# Book Information:'));
    expect(system, contains('# Brief Tool Guide:'));
    expect(system, contains('Do not retell the plot'));
    expect(system, isNot(contains('你是一名喜爱创作')));
    expect(system, isNot(contains('主人的要求')));
    expect(hasUnexpectedHan(system), isFalse, reason: '协议记号之外不得有中文');
  });

  test('system 模块顺序与中文版一致，mustReverse 是英文 must 的逆序', () {
    final request = requestOf();
    final sections = promptInterface.systemSections(request);
    expect(sections.map((s) => s.name), [
      'must',
      'accord',
      'extra',
      'about',
      'setting',
      'writingStyle',
      'accordEnding',
      'mustReverse',
    ]);
    final must = sections.firstWhere((s) => s.name == 'must').text;
    final reverse = sections.firstWhere((s) => s.name == 'mustReverse').text;
    final blocks = PromptV3SectionsEn.mustBlocks(request.mods);
    expect(reverse, blocks.reversed.join('\n\n'));
    expect(must, blocks.join('\n\n'));
  });

  test('Agent system：状态工具契约与区块契约同为英文', () {
    final system = promptInterface.system(requestOf(mode: PromptMode.agentLv1));
    expect(system, contains('# State Tool Contract:'));
    expect(system, contains('State edits are allowed only in the second step'));
    expect(system, contains('`op=noChange`'));
    expect(system, contains('`## 世界状态`'));
    expect(hasUnexpectedHan(system), isFalse);
  });

  test('全量重写角色状态形态：英文版同样可切换且无中文泄漏', () {
    final request = PromptRequest(
      book: book,
      mode: PromptMode.chat,
      lastRound: lastRound,
      userInput: 'I approach the main hall.',
      worldBookEntries: 'Green Cloud Sect is the largest sect in the north.',
      mods: englishMods(),
      fullCharacterStateRewrite: true,
      language: PromptLanguage.en,
    );
    final system = promptInterface.system(request);
    final user = promptInterface.user(request);
    expect(system, contains('This round rewrite the character state in full'));
    expect(user, contains('`## 角色状态` is a full rewrite'));
    expect(hasUnexpectedHan(system), isFalse);
    expect(hasUnexpectedHan(user), isFalse);
  });

  test('user：英文头部 / 时间行 / 输出契约，协议标题保留', () {
    final user = promptInterface.user(requestOf(mode: PromptMode.agentLv1));
    expect(user, contains('Create round 2 according to the master'));
    expect(user, contains('Previous round time: Day 1, noon'));
    expect(user, contains('# This Round\'s Output Contract:'));
    expect(user, contains('## 剧情演绎'));
    expect(user, contains('narrchat_readWorldState'));
    expect(hasUnexpectedHan(user), isFalse);
  });

  test('Agent 回合指令：英文且使用同一语言', () {
    final copy = AgentStateWorkingCopy(
      roundIndex: 2,
      lastRound: lastRound,
      language: PromptLanguage.en,
    );
    final prepare = promptInterface.stagePrepare(
      const AgentStageRequest(language: PromptLanguage.en),
    );
    final story = promptInterface.stageStory(
      AgentStageRequest(language: PromptLanguage.en),
    );
    final state = promptInterface.stageState(
      AgentStageRequest(
        workingCopy: copy,
        first: true,
        problems: const ['<worldState> is unchanged'],
        language: PromptLanguage.en,
      ),
    );
    for (final text in [prepare, story, state]) {
      expect(text, contains('['));
      expect(hasUnexpectedHan(text), isFalse);
    }
    expect(prepare, contains('[Research turn]'));
    expect(story, contains('[Body turn]'));
    expect(state, contains('[State-maintenance turn]'));
  });

  test('工具集：描述 / 参数说明 / 模型反馈全英文，顺序稳定', () {
    final copy = AgentStateWorkingCopy(
      roundIndex: 2,
      lastRound: lastRound,
      language: PromptLanguage.en,
    );
    final tools = promptInterface.tools(
      AgentToolsRequest(
        level: AgentModeLevel.lv1,
        language: PromptLanguage.en,
        workingCopy: copy,
        useSearch: true,
        webSearch: WebSearchTool(language: PromptLanguage.en),
        fetchPage: FetchPageTool(language: PromptLanguage.en),
      ),
    );
    expect(tools.map((t) => t.name), [
      'narrchat_readWorldState',
      'narrchat_readHistory',
      'narrchat_editWorldState',
      'narrchat_editHistory',
      kWebSearchToolName,
      kWebFetchPageToolName,
    ]);
    for (final tool in tools) {
      expect(tool.description, isNotEmpty);
      expect(hasUnexpectedHan(tool.description), isFalse, reason: tool.name);
      expect(hasUnexpectedHan(jsonEncode(tool.parameters)), isFalse);
    }
  });

  test('状态工具反馈：读取头 / 编辑报错 / 缺口提示均为英文', () {
    final copy = AgentStateWorkingCopy(
      roundIndex: 2,
      lastRound: lastRound,
      language: PromptLanguage.en,
    );
    final read = copy.renderSection(AgentStateSection.worldState);
    expect(read, contains('This is the app-side state of truth'));
    expect(hasUnexpectedHan(read), isFalse);

    final failed = copy.applyEdits(AgentStateSection.worldState, const [
      AgentLineEdit(op: 'set', before: 'missing line', newLine: '- x'),
    ]);
    expect(failed.applied, isFalse);
    expect(failed.message, contains('No line matches before'));
    expect(hasUnexpectedHan(failed.detail), isFalse);

    final gap = StateGap(
      kind: StateGapKind.sectionUntouched,
      section: AgentStateSection.memorySummary,
      language: PromptLanguage.en,
    );
    expect(gap.modelText, contains('was neither edited'));
    expect(hasUnexpectedHan(gap.modelText), isFalse);
    // 面向用户的提示仍保持中文（UI 不随提示词语言切换）。
    expect(gap.uiText, contains('本轮未更新'));
  });

  test('历史消息占位与内置预置 Mod：统一英文且不丢协议结构', () {
    final history = buildHistoryMessages(const [
      Round(
        id: 1,
        bookUuid: 'b1',
        roundIndex: 1,
        userInput: '',
        aiNarrative: '',
      ),
    ], language: PromptLanguage.en);
    expect(history.single['content'], '(no content)');

    final bundle = englishMods();
    final allInjected = [
      bundle.prePrompts,
      bundle.postPrompts,
      bundle.mustPrompts,
      bundle.systemPrompts,
      bundle.settingPrompts,
      bundle.worldBooks,
      bundle.writingStylePrompts,
    ].join('\n');
    expect(allInjected.trim(), isNotEmpty);
    expect(hasUnexpectedHan(allInjected), isFalse, reason: '预置 Mod 注入内容不得有中文');
  });

  test('预置定义结构：key 唯一，每个条目都有显式 def / en', () {
    // key 只在 PresetModSpec 写一次；这里反向确认没有重复 key。
    final keys = [for (final spec in PresetMods.specs) spec.presetKey];
    expect(keys.toSet().length, keys.length, reason: '预置 key 不得重复');
    expect(keys, isNot(contains(PresetMods.exampleSpec.presetKey)));

    for (final spec in [...PresetMods.specs, PresetMods.exampleSpec]) {
      final entries = [
        spec.prePrompt,
        spec.postPrompt,
        spec.systemMust,
        spec.systemPrompt,
        spec.systemSetting,
        spec.systemWritingStyle,
        for (final entry in spec.worldBookEntries) entry.content,
      ];
      for (final entry in entries) {
        // 只检查结构：en 必填、def/en 各自是独立的 PresetModText。
        expect(entry.def, isA<PresetModText>());
        expect(entry.en, isA<PresetModText>());
        expect(entry.def.isEnSame, isFalse, reason: 'enSame 只能用于 en');
      }
    }

    // enSame 标记本身可被识别；不比较具体文本。
    const sameEntry = PresetModEntry(
      def: PresetModText('default'),
      en: PresetModText.enSame(),
    );
    expect(sameEntry.isJustEnglish, isTrue);
    expect(const PresetModEntry.empty().en, isA<PresetModText>());
  });

  test('用户自定义 Mod 在英文模式下原样注入，不翻译、不裁剪', () {
    const userMod = Mod(
      name: 'My Mod',
      prePrompt: '用户前置词',
      systemPrompt: '用户通用约束',
      worldBookEntries: [ModWorldBookEntry(keyword: '宗门', content: '用户世界书')],
    );
    final bundle = const ModsBundleBuilder().build(
      mods: const [userMod],
      userInput: '宗门',
      language: PromptLanguage.en,
    );
    expect(bundle.prePrompts, '用户前置词');
    expect(bundle.systemPrompts, '用户通用约束');
    expect(bundle.worldBooks, '用户世界书');
  });
}
