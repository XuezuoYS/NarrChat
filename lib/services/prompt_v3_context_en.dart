/// **v3 上下文文案的英文版**：本轮 user 消息 + Agent 回合指令。
///
/// 与 `prompt_v3_context.dart` 的拼装结构逐字对应：
/// - 区段之间用 `---` 分隔，区段内成分之间空一行，空成分整段删除；
/// - 输出协议记号（`## 剧情演绎`、`## 当前时间`、`{轮次}` 等）保持中文；
/// - 用户内容（输入 / 前置词 / 后置词 / 设定）原样注入，不翻译。
library;

import '../models/prompt_language.dart';
import '../utils/memory_entry_format.dart';
import 'agent/state/agent_state_working_copy.dart';
import 'agent/state/state_tool_names.dart';
import 'memory_merge_planner.dart';
import 'prompt_text.dart';
import 'prompt_text_format.dart';
import 'prompt_v3_sections_en.dart';

/// v3 **user / 回合指令**的英文取用实现。
class PromptV3ContextEn implements UserPromptSource, StageDirectiveSource {
  const PromptV3ContextEn();

  // ---------------------------------------------------------------------------
  // 本轮 user 消息
  // ---------------------------------------------------------------------------

  @override
  String user(PromptRequest request) {
    final book = request.book;
    final rewrite = request.rewrite;
    final roundIndex =
        rewrite?.roundIndex ?? (request.lastRound?.roundIndex ?? 0) + 1;
    final sections = <String>[];

    // 1~2 头部 + 时间行（无时间 → 整行连同它前面的空行一起删）
    final head = StringBuffer(
      rewrite == null ? newRoundHead(roundIndex) : rewriteHead(roundIndex),
    );
    final time = lineText(
      rewrite == null ? request.lastRound?.currentTime : rewrite.roundTime,
    );
    if (time.isNotEmpty) {
      head
        ..writeln()
        ..writeln()
        ..writeln(timeLine(rewrite: rewrite != null, time: time));
    }
    sections.add(trimRightText(head.toString()));

    // 3 前置词区：用户前置词 → Mod 前置词
    final pre = joinParagraphs([
      book.globalPrePrompt,
      request.mods?.prePrompts,
    ]);
    if (pre.isNotEmpty) sections.add(pre);

    // 4 用户输入（边界标记保持英文）
    sections.add('$inputOpen\n\n${request.userInput}\n\n$inputClose');

    // 5 后置词区：Mod 后置词 → 用户后置词
    final post = joinParagraphs([
      request.mods?.postPrompts,
      book.globalPostPrompt,
    ]);
    if (post.isNotEmpty) sections.add(post);

    // 6 记忆合并（仅 Chat；Agent 走维护回合；无动作 → 整段删）
    if (request.mode == PromptMode.chat) {
      final merge = memoryMergeChatNote(
        planMemoryMerge(
          memoryText: request.lastRound?.memorySummary ?? '',
          tier: book.memorySummaryRounds,
          newRoundIndex: roundIndex,
        ),
      );
      if (merge.isNotEmpty) sections.add(merge.join('\n'));
    }

    // 7~8 文风口径 + 本轮输出契约
    sections.add(
      '$stylePriorityUser\n\n'
      '# This Round\'s Output Contract:\n\n'
      '${roundContract(request.mode, fullCharacterStateRewrite: request.fullCharacterStateRewrite)}',
    );

    return sections.join('\n\n---\n\n');
  }

  // ---------------------------------------------------------------------------
  // user 头部与固定句
  // ---------------------------------------------------------------------------

  /// 输入边界标记（英文标记；解析器不依赖它）。
  static const String inputOpen = '[User input]';
  static const String inputClose = '[End of user input]';

  /// 新建轮头部。
  static String newRoundHead(int roundIndex) =>
      'Create round $roundIndex according to the master\'s requirements:';

  /// 修改轮头部。
  static String rewriteHead(int roundIndex) =>
      'The previous output did not meet the master\'s requirements. '
      'Rewrite round $roundIndex:';

  /// 时间行：新建轮写「上轮时间」、修改轮写「此轮时间」。
  static String timeLine({required bool rewrite, required String time}) =>
      '- ${rewrite ? 'Current round time' : 'Previous round time'}: $time '
      '(`## 当前时间` must keep this format and only advance the content with '
      'the plot; do not change the format arbitrarily)';

  /// user 侧文风口径。
  static const String stylePriorityUser =
      'Before writing the body, confirm the priority order of style: '
      '**this round\'s user instruction > writing style reference > writing '
      'requirements > everything else**. The wording and style of previous '
      'assistant messages are not a basis; only format correctness and plot / '
      'state continuity matter.';

  /// `# This Round's Output Contract` 下的正文。
  static String roundContract(
    PromptMode mode, {
    bool fullCharacterStateRewrite = false,
  }) {
    if (mode != PromptMode.chat) {
      return 'Start now and execute in two steps: in the first step, call '
          '`$kReadWorldStateToolName` and `$kReadHistoryToolName` once each '
          '**in the same response** (both sections must be issued in the same '
          'batch of tool calls; if real-world material is needed, search in '
          'the same batch). After research, immediately determine the outline '
          'in the thinking channel and write the body, outputting only the 4 '
          'level-2 headings: '
          '${PromptV3SectionsEn.sectionChain(PromptV3SectionsEn.agentBodySectionOrder)}. '
          '`## 当前时间` is the end-of-round in-story time, keeping the '
          'historical format. In the first step, do not output '
          '`## ${PromptV3SectionsEn.worldStateSection}` or '
          '`## ${PromptV3SectionsEn.memorySection}`, and do not call any state '
          'editor. The app sends the second step separately: **issue the two '
          'edit calls together in the same response**, using '
          '`$kEditWorldStateToolName` to update the world state and '
          '`$kEditHistoryToolName` to append this round\'s memory entry; do '
          'not modify the body, character state, or time. Do not restate '
          'history, tool results, or this instruction.';
    }
    final characterLine = fullCharacterStateRewrite
        ? '`## 角色状态` is a full rewrite: important characters must be '
              'retained; unimportant supporting / background characters may '
              'be omitted (omission deletes them); '
        : '`## 角色状态` writes only characters that appear this round (or must '
              'be deleted); characters that do not appear need not be written, '
              'and the app preserves their previous state. Every written '
              'character must include all attribute items of its category '
              'format with concrete values, and must not use words such as '
              '"unchanged" or "same as above"; ';
    return 'Start output now: directly provide the 6 level-2 heading sections '
        '(${PromptV3SectionsEn.sectionChain(PromptV3SectionsEn.sectionOrder)}), '
        'starting with `## 剧情演绎`; $characterLine'
        '`## 记忆总结` must restate every round as entries according to '
        '"Memory Entry Format" with no gaps. Do not restate instructions, do '
        'not explain, and do not output anything outside the sections.';
  }

  /// Chat 的本轮记忆合并指令（无动作 → 空列表）。
  static List<String> memoryMergeChatNote(MemoryMergePlan? plan) {
    if (plan == null || !plan.hasAction) return const [];
    return [
      '[Memory merge requirement] This round must complete the following '
          'merges; do not change any other entry:',
      for (final range in plan.ranges)
        '  - Rounds ${range.startRound}~${range.endRound} '
            '(${range.roundCount} entries) merge into one line: '
            '`${memoryMergedEntryTemplate(startRound: range.startRound, endRound: range.endRound, startTime: range.startTime, endTime: range.endTime)}`',
      '`{记忆内容}` must state the key events and causal relations in that '
          'range (any length). Replace those entries as a whole with the line '
          'above; keep every other line of `## 记忆总结` verbatim and in the '
          'same order. If this round\'s [User input] explicitly requires a '
          'different merge (or no merge), follow the user\'s requirement '
          'instead of the default merge above.',
    ];
  }

  // ---------------------------------------------------------------------------
  // Agent 回合指令
  // ---------------------------------------------------------------------------

  /// 调研回合：两栏各读一次 + 按需联网；不写状态 / 正文，文本通道零输出。
  static const String stagePrepareText =
      '[Research turn] This turn only performs research: in the **same '
      'response**, call `$kReadWorldStateToolName` and '
      '`$kReadHistoryToolName` **once each** (both sections must be issued in '
      'the same batch of tool calls; past rounds\' world state and memory have '
      'only these two sources). If real-world material is needed, search '
      'online or open pages to read the body in this turn (multiple steps '
      'allowed; search and page opening may be issued together). **Do not '
      'output anything in the text channel**: progress reports, "ready", and '
      'similar messages are forbidden, and this turn\'s text will not be '
      'adopted. Stop calling tools once both sections are read and research '
      'is sufficient; the app will immediately start the body turn, where you '
      'write the body directly (state maintenance is left to the second '
      'step).';

  /// 调研缺栏时的补读指令。
  static String stagePrepareRepairText(Iterable<AgentStateSection> missing) {
    return '[Supplementary read] The previous step did not complete both '
        'reads in the same response; still missing: '
        '${_sectionReadList(missing)}. Call the missing readers in this turn '
        '(if several are missing, issue them together in the same response); '
        'do not re-read sections already read, do not output the body, and do '
        'not edit state. Stop calling tools after completing them; the app '
        'will start the body turn as soon as both sections are present.';
  }

  /// 缺读栏目的展示串。
  static String _sectionReadList(Iterable<AgentStateSection> missing) => [
    for (final section in missing)
      '${section.modelLabel(PromptLanguage.en)} '
          '(`${section.readToolName}`, <${section.tag}>)',
  ].join(', ');

  /// 正文回合（唯一上屏步）。
  static String get stageStoryText => _stageStoryText(full: false);

  /// 正文回合（全量模式）。
  static String get stageStoryTextFull => _stageStoryText(full: true);

  static String _stageStoryText({required bool full, bool missing = false}) {
    final characterLine = full
        ? '`## 角色状态` is a full rewrite: important characters must be '
              'retained; unimportant supporting / background characters may be '
              'omitted; '
        : '`## 角色状态` writes only characters that appear this round (or '
              'must be deleted); characters that do not appear need not be '
              'written. Every written character must include all attribute '
              'items of its category format with concrete values, and must not '
              'use words such as "unchanged" or "same as above"; ';
    final lead = missing
        ? '[Body turn] The research phase is over, but some sections are still '
              'unread. Read them first, then write the body based on the '
              'research, this round\'s input, and the book\'s setting / style '
              'reference:'
        : '[Body turn] Research is complete. Now write the body based on the '
              'research, this round\'s input, and the book\'s setting / style '
              'reference:';
    return '$lead First determine the outline in the thinking channel and '
        'output only the 4 level-2 headings '
        '(${PromptV3SectionsEn.sectionChain(PromptV3SectionsEn.agentBodySectionOrder)}); '
        '$characterLine'
        '`## 当前时间` is the in-story time at the **end** of this round, '
        'keeping the historical format. In the first step, do **not** write '
        '`## ${PromptV3SectionsEn.worldStateSection}` or '
        '`## ${PromptV3SectionsEn.memorySection}`, and do not call any state '
        'editor (state maintenance is left to the second step). Do not '
        'restate history, tool results, or this instruction.';
  }

  /// 维护回合指令头（主回合）。
  static const String stateHeadMain =
      '[State-maintenance turn] The body is complete. Enter the second step: '
      'maintain **world state and memory summary**. **Issue the two edit '
      'calls together in the same response**: ① use '
      '`$kEditWorldStateToolName` to update the world-state lines that '
      '**actually changed** according to the plot (only if truly unchanged use '
      '`op=noChange` + a non-empty `reason`); ② use `$kEditHistoryToolName` '
      'with `op=append` to append **exactly one** memory entry for this round '
      '(`{轮次}` = this round\'s bare number, `{时间}` = the body\'s '
      '`## 当前时间`; the history section does not accept `op=noChange`; if '
      'merging is required, add `op=set` in the **same call** according to '
      'the merge instruction below). This turn must not output the body, '
      'access the internet, or modify character state / current time. If the '
      'first step already read both sections, their '
      '`<worldState>` / `<memorySummary>` results are already in context, and '
      'repeat reads in the maintenance step will be rejected; a repeat read '
      'is allowed only if the first step missed a section.';

  /// 修复回合指令。
  static const String stateHeadFix =
      '[State-maintenance turn] Fix only the items below; call tools only and '
      'do not output the body. Copy anchors from the section result blocks '
      'already in the conversation (`<worldState>` / `<memorySummary>`) and '
      'from the full section text returned by a failure; use `op=reset` to '
      'rewrite a whole section only when you truly cannot locate the anchor. '
      'Maintain only the world state and memory summary, and complete every '
      'item in the list.';

  /// 历史栏已有本轮条目时的维护补充句。
  static const String stateHeadEntryExists =
      'Note: the history section already contains this round\'s entry; **do '
      'not append it again**. Only check the format and merge requirements, '
      'and add `op=set` if a merge is missing.';

  /// 维护回合清单一次最多下发的条数（与中文版一致）。
  static const int maxStateProblems = 8;

  /// 清单项优先级（数值越小越靠前）：历史 > 世界 > 其他。
  static int problemPriority(String line) {
    if (line.contains('memorySummary')) return 0;
    if (line.contains('worldState')) return 1;
    return 2;
  }

  @override
  String stagePrepare(AgentStageRequest request) =>
      request.missingSections.isEmpty
      ? stagePrepareText
      : stagePrepareRepairText(request.missingSections);

  @override
  String stageStory(AgentStageRequest request) {
    final story = _stageStoryText(
      full: request.fullCharacterStateRewrite,
      missing: request.missingSections.isNotEmpty,
    );
    if (request.missingSections.isEmpty) return story;
    return '$story\n[Supplementary read reminder] Research is still missing '
        '${_sectionReadList(request.missingSections)}. '
        'Call the missing readers first (if several are missing, issue them '
        'together in the same response), then write the body; the read '
        'results will enter context, and you must not write from guesswork.';
  }

  @override
  String stageState(AgentStageRequest request) => _stateDirective(request);

  String _stateDirective(AgentStageRequest request) {
    final copy = request.workingCopy;
    final alreadyHasEntry =
        request.first &&
        copy != null &&
        memoryEntryCount(copy.memorySummary, copy.roundIndex) == 1;
    final items = [...request.problems]
      ..sort((a, b) => problemPriority(a).compareTo(problemPriority(b)));
    final trimmed = items.take(maxStateProblems).join('\n- ');
    final merge = _pendingMergeLines(request);
    final parts = <String>[
      request.first ? stateHeadMain : stateHeadFix,
      if (alreadyHasEntry) stateHeadEntryExists,
      if (trimmed.isNotEmpty) '- $trimmed',
      if (merge.isNotEmpty) merge.join('\n'),
    ];
    return parts.join('\n');
  }

  /// 尚未落地的合并指令（无动作 / 已落地 → 空）。
  static List<String> _pendingMergeLines(AgentStageRequest request) {
    final workingCopy = request.workingCopy;
    final plan = request.memoryMergePlan;
    if (workingCopy == null || plan == null || !plan.hasAction) return const [];
    if (isMemoryMergeApplied(workingCopy.memorySummary, plan)) return const [];
    return [
      'Pending merges (one `op=set` per range: `before` = the original '
          'entries of that range, joined by newlines and copied verbatim from '
          'the read result; `newLine` = the merged line below; then still use '
          '`op=append` to append this round\'s entry):',
      for (final range in plan.ranges)
        '- Rounds ${range.startRound}~${range.endRound} '
            '(${range.roundCount} entries) → '
            '`${memoryMergedEntryTemplate(startRound: range.startRound, endRound: range.endRound, startTime: range.startTime, endTime: range.endTime)}`',
    ];
  }
}
