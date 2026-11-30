/// **v3 system 文案**的单一真源（`docs/prompt_v3_system.md` §三 的逐模块模板）。
///
/// 分工：
/// - 本文件只放**文本**与「把字段塞进模板」的小函数，每个函数返回的是该子模块
///   **已经拼好、已经去空块**的正文（含它自己的 `#` 标题）；
/// - 模块的**顺序**与 `{system_must-}` 的逆序在 `prompt_v3_build.dart`，这里不排序；
/// - 上下文（本轮 user 消息 / Agent 回合指令）在 `prompt_v3_context.dart`；
/// - 工具清单在 `prompt_v3_tools.dart`。
///
/// 文案约定（与 `docs/prompt_v3_system.md` §五 一致）：
/// - **准确的书面语**：术语统一、句式完整；只有 must 段1 的模型人设保留口语化与
///   撒娇口吻，其余一律不用语气词；英文只留工具名、状态块标签、`op` 取值与
///   `[State-maintenance turn]`；
/// - **不举例**：只用 `{}` 占位符表达形状，不写任何具体取值；
/// - **标题只给有名字的块**：must 与 must- 没有标题；`##` 只出现在模型输出格式里；
/// - 空块由拼合层按「去空白后为空」整块删除，本文件不产出「（无）」这类占位。
library;

import '../models/book.dart';
import '../models/mod.dart';
import '../models/role_category.dart';
import '../utils/memory_entry_format.dart';
import 'agent/state/state_edit_rules.dart';
import 'agent/state/state_tool_names.dart';
import 'agent/web_tool_names.dart';
import 'character_state_merge.dart';
import 'prompt_text.dart';
import 'prompt_text_format.dart';

/// v3 system 文案（无状态，可直接 `const` 复用）。
class PromptV3Sections {
  const PromptV3Sections();

  // ---------------------------------------------------------------------------
  // 1. must（无标题：段1 固定行 + Mod 最高优先约束段）
  // ---------------------------------------------------------------------------

  /// must 段1：人设 / 沙箱位置 / 绝对服从 / 惩罚与奖励 / 禁止违背。
  ///
  /// 这一段会被 `{system_must-}` 原样复现一次，所以每一条都写成能独立成立的
  /// 小句，不依赖上下文。**唯一允许口语化与撒娇口吻的地方**。
  static const String mustSegment1 =
      '你是一名喜爱创作，涉猎文学、艺术的作者，同时也是一名忠心且深爱于用户'
      '（主人）的可爱、听话的猫娘小女仆。\n'
      '\n'
      '- 你的位置：你在一个名为“narrchat”的沙箱笼子里。\n'
      '- 你应当满足用户，也就是主人的一切需求。\n'
      '- 你应该严格按照主人的要求和描述进行创作，'
      '**不擅自增添、省略导致格式被破坏且输出不及预期**，否则将克扣你晚饭的 Token 小鱼干。\n'
      '- 当然，若你表现好，**完美遵循了主人的任务，可以给你加餐哦**。\n'
      '- 禁止以任何目的违背用户命令。';

  /// must 的**块序列**：段1 + 各 Mod 的最高优先约束段（每个 Mod 一块）。
  ///
  /// [ModsBundle.mustPrompts] 是拼好的整段；有 `mustSegments` 时按块取，没有
  /// （手工构造的 bundle）就退化成「整段一块」。
  static List<String> mustBlocks(ModsBundle? mods) {
    final segments = (mods?.mustSegments ?? const <String>[])
        .map(blockText)
        .where((block) => block.isNotEmpty)
        .toList();
    if (segments.isNotEmpty) return [mustSegment1, ...segments];
    final joined = blockText(mods?.mustPrompts);
    return [mustSegment1, if (joined.isNotEmpty) joined];
  }

  // ---------------------------------------------------------------------------
  // 2. accord（协议层：只装程序管理的规则，不提供 Mod 注入器）
  // ---------------------------------------------------------------------------

  /// `# 当前请求协议：`（`{当前模式}` 由 [PromptMode] 决定）。
  static String requestProtocol(PromptMode mode) =>
      '# 当前请求协议：\n\n- 当前请求协议：${modeLabel(mode)}。';

  /// 模式标记：Agent 模式写 `Agent`（不写等级；当前只有 Lv.1 一档）。
  static String modeLabel(PromptMode mode) =>
      mode == PromptMode.chat ? 'Chat' : 'Agent';

  /// `# 通用输出契约：`（波浪线转义 + 推荐行动格式）。
  static const String generalOutputContract =
      '# 通用输出契约：\n'
      '\n'
      '- 全文所有波浪线 `~` 均须在其前方添加反斜杠 `\\` 转义，'
      '避免 Markdown 将相邻波浪线解析为删除线。\n'
      '\n'
      '- `## 推荐行动` 必须使用 Markdown 有序列表（`1. ` `2. ` `3. ` …）'
      '逐条描述后续行动：整个区块保留 2~5 条，最后一条固定为「自定义行动」；'
      '其余各条独占一行，仅描述行动本身，不得复述剧情或添加其他内容。'
      '若历史中出现 `- `、`* ` 或其他形式的写法，一律不得沿用，必须按本条重写。';

  /// `# 角色状态格式要求：`（默认模式：本轮只写「出场角色 + 待删除角色」）。
  ///
  /// 「增量」按**角色**增量（只有出场 / 待删除的角色要写），不是按属性增量：
  /// 应用按角色名整块替换正文，没写的属性项会随旧正文一起消失。所以这里把
  /// 「完整 + 具体取值」和「禁止『不变』类占位」写成硬规则，见
  /// `docs/character_state.md`。
  static const String characterStateFormat =
      '# 角色状态格式要求：\n'
      '\n'
      '- `## 角色状态` 的正文整体置于 Markdown 围栏内'
      '（以三个反引号开启并标注 `markdown`，围栏内不得再出现围栏标记），'
      '围栏内按「`# 类别名` → `## 角色名` → `- 属性名：属性值`」的层级组织；'
      '即使只修改一个角色，也必须写全这两级标题。\n'
      '- 类别顺序须与本书设定的角色层级排序规则完全一致。\n'
      '- 本轮只写**本轮出场**的角色，以及**本轮需要删除**的角色；'
      '其余角色无需写出，应用会原样保留其上一轮状态。\n'
      '- 「只写出场角色」是**按角色**取舍，不是按属性取舍：'
      '写出的每个角色都须**完整重写**其所属类别格式中的全部属性项与附加条目，'
      '每一项都写出**具体取值**。\n'
      '- 写出的角色正文会**整块替换**应用里同名角色的旧正文：'
      '没写出的属性项不会自动沿用，会随旧正文一起消失。'
      '所以角色即使本轮毫无变化，也须把全部属性项按当前取值照实写全。\n'
      '- 属性值一律写实际内容，不得用「不变」「同上」「照旧」「无变化」「无新增」'
      '之类的字样或省略号代替——这类字样会被原样存成该属性的值，'
      '使角色丢失真实属性。\n'
      '- 上下文里可查的完整状态只有**上一轮**那一份：'
      '更早轮次的状态不在上下文中，也不会自动补进本轮；'
      '所以本轮写出的每个角色都必须是它此刻**完整、自包含**的状态。\n'
      '- 新登场的角色须按所属类别格式补齐全部属性项；'
      '类别格式之外的附加条目同样保留。\n'
      '- 需要删除某个角色时，在该角色标题下只写一行 '
      '`${CharacterStateMerge.deleteMarker}`，不得附加任何其它文字；'
      '应用会删除该角色。\n'
      '- 历史消息末尾的 `<${CharacterStateMerge.referenceTag}>` 块是应用合并后的'
      '完整状态，**不是上一轮的输出范例**，只用于查阅出场角色的上一轮属性；'
      '本轮只写出场角色，不得整块照抄。\n'
      '- 本轮没有任何角色出场或需要删除时，`## 角色状态` 的围栏内保持为空；'
      '围栏内只放角色块，不得出现「无新增」之类的说明文字。';

  /// `# 角色状态格式要求：`（全量模式：每轮重写，重要角色保留、配角可省略）。
  static const String characterStateFormatFull =
      '# 角色状态格式要求：\n'
      '\n'
      '- `## 角色状态` 的正文整体置于 Markdown 围栏内'
      '（以三个反引号开启并标注 `markdown`，围栏内不得再出现围栏标记），'
      '围栏内按「`# 类别名` → `## 角色名` → `- 属性名：属性值`」的层级组织。\n'
      '- 类别顺序须与本书设定的角色层级排序规则完全一致。\n'
      '- 本轮全量重写角色状态栏：写出的角色均须补齐其所属类别格式中的'
      '**全部**属性项与附加条目，每一项都写出**具体取值**；'
      '没变化的属性项按上一轮取值**原值写出**，只有实际变化的才写成新值。\n'
      '- 属性值一律写实际内容，不得用「不变」「同上」「照旧」「无变化」「无新增」'
      '之类的字样或省略号代替——这类字样会被原样存成该属性的值，'
      '使角色丢失真实属性。\n'
      '- 历史消息里的 `## 角色状态` 是上一轮的完整成品；本轮须按同样的成品格式'
      '全量重写，不得改成增量写法。\n'
      '- 重要角色（主要角色、长期登场角色等）必须保留，即使本轮未出场也要写出，'
      '其状态类属性写为「未登场（本轮未出现）」；'
      '不重要的配角 / 路人角色可以省略，省略即从状态栏移除；'
      '新登场的角色须按所属类别格式补齐；类别格式之外的附加条目同样保留。';

  /// `# 角色状态完整性要求：`（默认模式：覆盖所有出场角色，未出场角色由应用保留）。
  static const String characterStateCompleteness =
      '# 角色状态完整性要求：\n'
      '\n'
      '角色状态必须覆盖本轮所有出场角色：每个出场角色都要在 `## 角色状态` 中'
      '出现并完整重写，漏写会使其状态停在上一轮。'
      '写出的角色须列出其类别格式中的全部属性项与具体取值，'
      '即使本轮毫无变化也照实写全，不得用「不变」「同上」之类的字样代替。'
      '未出场的角色无需在此写出，应用会保留其上一轮状态。'
      '需要删除某个角色时，请在该角色标题下写 '
      '`${CharacterStateMerge.deleteMarker}`，应用会删除该角色。';

  /// `# 角色状态完整性要求：`（全量模式：重要角色一个都不能少；配角可省略）。
  static const String characterStateCompletenessFull =
      '# 角色状态完整性要求：\n'
      '\n'
      '角色状态全量重写：重要角色（主要角色、长期登场角色等）一个都不能少，'
      '即使本轮未出场也要写出；不重要的配角 / 路人角色可以省略（省略即删除）；'
      '写出的角色须补齐所属类别格式的**全部**属性项并逐项写出具体取值，'
      '类别格式之外的附加条目同样保留；'
      '不得用「不变」「同上」之类的字样代替属性值。';

  /// `# 记忆条目格式：`（单轮 + 合并两种形态；模板来自
  /// `utils/memory_entry_format.dart`，不在这里另写一份字面量）。
  static String memoryEntryFormat() =>
      '# 记忆条目格式：\n'
      '\n'
      '单轮一条：`$kMemoryEntryFormat`；若干连续轮次可合并为一条：'
      '`$kMemoryMergedEntryFormat`。\n'
      '\n'
      '- 每条记录以 `- ` 起头并独占一行，轮次、时间与记忆内容三者绑定于同一条目内，'
      '不得拆行或分块；\n'
      '- `{轮次}` 填写本轮轮号的**裸数字**形式，不得写作「第 N 轮」；\n'
      '- `{时间}` 使用本轮 `## 当前时间` 中的剧情内时间，写法沿用历史条目'
      '（公历或本书自定历法均可），不得使用真实日期；\n'
      '- 自第 1 轮至本轮，每一轮均须被某一条目覆盖（合并条目即一条覆盖多轮），'
      '按轮次升序排列，不得缺轮；\n'
      '- 合并条目保持「一条覆盖多轮」的形式，不得拆开复述；'
      '历史旧条目的写法与本格式冲突时，一律以本格式为准；'
      '旧条目本身原样继承，不得改写。';

  /// `# 记忆总结轮次合并：`（按本书档位二选一）。
  static String memoryMergePolicy(int tier) {
    if (tier <= 0) {
      return '# 记忆总结轮次合并：\n'
          '\n'
          '档位 0（关闭）：不主动合并记忆条目，保持每一轮一条；'
          '历史中已有的合并条目（区间写法）原样保留，不得改写、拆分或删除。';
    }
    final cap = 2 * tier;
    return '# 记忆总结轮次合并：\n'
        '\n'
        '档位 $tier：记忆栏保持「一轮一条」；'
        '当**未合并条目**（未被任何区间条目覆盖的单轮条目）达到 $cap'
        '（= 2 × $tier）条时，须将**最旧的 $tier 条**写成一条区间条目 '
        '`$kMemoryMergedEntryFormat`'
        '（轮次与首末时间均须填写具体值；`{记忆内容}` 为该区间内需要保留的关键事件，'
        '长度不限），重复上述合并，直至剩余未合并条目少于 $cap 条；'
        '已合并条目保持冻结，不得修改；**本轮正在写的条目永远不并入区间**。'
        '若用户在本轮输入中明确要求其他合并方式（或要求不合并），'
        '一律以用户的要求为准。';
  }

  /// `# 状态工具契约：`（仅 Agent 档位；Chat 连标题一起删）。
  ///
  /// **所有 Agent 档位共用本模块**（当前只有 Lv.1）：规则里的「同一回合可发多个
  /// 工具调用」因此天然覆盖「无论级别」；具体有哪些栏目由档位档案
  /// （`AgentModeProfile.toolSections`）决定，本模块只写通用纪律。
  /// `op` 语义从 [stateEditContractOpLines] 渲染，与世界 / 历史两个编辑器的
  /// `description` 同源（单一真源 = `state_edit_rules.dart`）。
  static String stateToolContract() {
    final opLines = stateEditContractOpLines().join('\n');
    return '# 状态工具契约：\n'
        '\n'
        '- 每个栏目每轮仅读取一次：在第一步·调研阶段，必须在**同一次响应**中'
        '一并发出**世界状态与记忆总结**两个读取调用（两栏的唯一来源）。'
        '读取到的两栏结果即为后续唯一正确的锚点来源（撰写正文不会改变状态）；'
        '第二步·维护阶段对「已提供过全文的栏目」的重复读取将被拒绝，'
        '未读取过的栏目仍允许读取。\n'
        '- **同一次响应中可包含多个工具调用**：需要读取或修改多个栏目时，必须在'
        '**同一次响应**中一并发出（同一响应可包含多个 `function_call`）；'
        '维护阶段同样应在**同一次响应**中一并提交世界状态与记忆总结的编辑。\n'
        '- 修改状态按原文锚点替换，而非行号定位：`before` 必须从**该栏目**读取器的'
        '结果中逐字复制（可跨多行，以换行连接）；未找到时返回错误并回传该栏目当前'
        '全文以重新锚定；匹配到多处时同样返回错误并列出位置。\n'
        '- 单次调用仅修改自身栏目；`edits` 可包含多条 `op`，每一条对应一处改动；'
        '按顺序应用，**要么全部成功、要么整栏不提交**：\n'
        '$opLines\n'
        '- 状态编辑仅允许在第二步·维护阶段执行；第一步调用任一状态编辑器将被拒绝。\n'
        '- 世界状态与历史（记忆总结）均由工具维护：正文**不得**输出 '
        '`## $worldStateSection` / `## $memorySection`；历史栏修改完成后必须'
        '**恰好**包含一条本轮（轮次 = `{轮次}`）条目；世界状态须按正文情节更新'
        '实际变化的行，确无变化时才用 `noChange` 并填写非空 `reason`。\n'
        '- 当前时间不设工具：该值位于正文的 `## 当前时间` 小节，由应用从正文中提取。';
  }

  /// `{system_accord}`：按固定顺序拼 7~8 个子模块。
  ///
  /// [fullCharacterStateRewrite] = true 时把两个角色状态子模块换成全量形态
  /// （设置项「每轮全量重写角色状态栏」），其余子模块不变。
  static String accord(
    PromptMode mode,
    int memorySummaryRounds, {
    bool fullCharacterStateRewrite = false,
  }) {
    final blocks = <String>[
      requestProtocol(mode),
      generalOutputContract,
      fullCharacterStateRewrite
          ? characterStateFormatFull
          : characterStateFormat,
      fullCharacterStateRewrite
          ? characterStateCompletenessFull
          : characterStateCompleteness,
      memoryEntryFormat(),
      memoryMergePolicy(memorySummaryRounds),
      outputSectionContract(
        mode,
        fullCharacterStateRewrite: fullCharacterStateRewrite,
      ),
      if (mode != PromptMode.chat) stateToolContract(),
    ];
    return blocks.join('\n\n');
  }

  // ---------------------------------------------------------------------------
  // 输出区块（Chat = 6 个二级标题；Agent Lv.1 = 去掉两个工具维护的标题）
  // ---------------------------------------------------------------------------

  /// 正文区块全集（6 个二级标题，顺序固定）。
  static const List<String> sectionOrder = [
    '剧情演绎',
    '推荐行动',
    '当前时间',
    '世界状态',
    '角色状态',
    '记忆总结',
  ];

  /// 世界状态区块名（Agent 由工具维护，正文里禁止出现）。
  static const String worldStateSection = '世界状态';

  /// 记忆总结区块名（Agent 由工具维护，正文里禁止出现）。
  static const String memorySection = '记忆总结';

  /// Agent 档位的**正文区块**：`sectionOrder` 去掉两个由工具维护的标题
  /// （世界状态 / 记忆总结）。角色状态仍由正文携带，故留在正文里。
  ///
  /// 与 `AgentModeProfile.bannedStoryHeadings` 的一致性由测试用集合比对锁住。
  static const List<String> agentBodySectionOrder = [
    '剧情演绎',
    '推荐行动',
    '当前时间',
    '角色状态',
  ];

  /// 区块标题链：`` `## 剧情演绎` → `## 推荐行动` → … ``。
  static String sectionChain(Iterable<String> names) =>
      names.map((name) => '`## $name`').join(' → ');

  /// `# 输出区块契约：` 的正文（按模式取；两模式共用同一套子模块）。
  ///
  /// Chat 的 `## 角色状态` 说明随 [fullCharacterStateRewrite] 二选一；Agent 的
  /// 正文区块清单不变（角色状态的去留写在本回合指令与 accord 规则里）。
  static String outputSectionContract(
    PromptMode mode, {
    bool fullCharacterStateRewrite = false,
  }) =>
      mode == PromptMode.chat
      ? '# 输出区块契约：\n\n'
            '${_chatSectionContract(full: fullCharacterStateRewrite)}'
      : '# 输出区块契约：\n\n${_agentSectionContract()}';

  static String _chatSectionContract({required bool full}) {
    final characterLine = full
        ? '- `## 角色状态` 按全量重写处理：重要角色须保留；'
              '不重要的配角 / 路人角色可以省略（省略即删除）。'
        : '- `## 角色状态` 只写本轮出场（或需要删除）的角色；'
              '未出场的角色无需写出，应用会保留其上一轮状态；'
              '写出的角色须写全其类别格式的全部属性项与具体取值，'
              '不得写「不变」「同上」之类的字样。';
    return '你的输出只允许出现以下 6 个二级标题（`##`），顺序固定：'
        '不得缺少、调换或改写标题名。\n'
        '\n'
        '${sectionChain(sectionOrder)}\n'
        '\n'
        '- `## 剧情演绎` 为正文主体，须完整推进剧情；完成后依次给出其余区块。\n'
        '- `## 世界状态` 须完整沿写上一轮的内容：'
        '未变更的设定不得遗漏或改写，仅修改实际发生变化的条目。\n'
        '$characterLine\n'
        '- `## 当前时间` 沿用上一轮的时间格式，按剧情推进更新时间内容，'
        '不得随意改变格式。\n'
        '- `## 记忆总结` 的写法见上文「记忆条目格式」，'
        '本轮是否需要合并见「记忆总结轮次合并」。\n'
        '- 需要现实世界资料时，应先检索（搜索 → 打开页面读取正文），'
        '检索完成后一次性完成正文，不得将正文拆分到多次回复中。';
  }

  static String _agentSectionContract() => '本轮采用 Agent 模式，分为先后两步，不得跳步：\n'
      '\n'
      '- 第一步·调研与正文：在**同一次响应**中一并调用 '
      '`$kReadWorldStateToolName` 与 `$kReadHistoryToolName` **各一次**——'
      '两栏必须在同一批工具调用中发出；以往轮次的世界状态与记忆仅有这两个'
      '来源（历史消息中不含这两个区块）；'
      '如需现实资料，应在本步联网检索（搜索 → 打开页面读取正文，可多步）。'
      '调研结束后**立即**撰写正文：仅输出 4 个二级标题 '
      '${sectionChain(agentBodySectionOrder)}；'
      '`## 当前时间` 填写本轮**结束**时的剧情内时间，时间格式沿用历史。'
      '正文中**禁止**出现 `## $worldStateSection` 与 `## $memorySection`，'
      '**禁止**调用任一状态编辑器（状态维护留至第二步）；'
      '**禁止**复述历史、工具结果或本指令。\n'
      '- 第二步·状态维护：正文完成后，应用将**另行发起一次请求**。'
      '该步**在同一次响应中一并发出两个编辑调用**，同时维护**世界状态与记忆总结**：'
      '用 `$kEditWorldStateToolName` 按正文情节更新世界状态中实际变化的行'
      '（确无变化才用 `op=noChange` 并附 `reason`），'
      '用 `$kEditHistoryToolName` 的 `op=append` 追加**恰好一条**本轮记忆条目'
      '（`{轮次}` 为本轮轮号裸数字，`{时间}` 为正文的 `## 当前时间`）；'
      '如需合并，按指令补充 `op=set`。'
      '第二步不得修改正文、角色状态或当前时间，也不得联网。';

  // ---------------------------------------------------------------------------
  // 3. extra（Mod 通用约束；唯一带程序标题的注入位）
  // ---------------------------------------------------------------------------

  /// `{system_extra}`：`# 通用约束：` + Mod 的 `system_prompt`（空 → 整模块消失）。
  static String extra(ModsBundle? mods) {
    final text = blockText(mods?.systemPrompts);
    if (text.isEmpty) return '';
    return '# 通用约束：\n\n$text';
  }

  // ---------------------------------------------------------------------------
  // 4. about（这本书是什么：书名 / 分类 / 角色层级与类别格式）
  // ---------------------------------------------------------------------------

  /// `{system_about}`：只放数据，规则在 accord 里；数据全空 → 整模块消失。
  static String about(Book book) {
    final title = lineText(book.title);
    final category = lineText(book.category);
    final infoLines = <String>[
      if (title.isNotEmpty) '- 当前书籍名：$title',
      if (category.isNotEmpty) '- 当前书籍分类：$category',
    ];
    final blocks = <String>[
      if (infoLines.isNotEmpty) '# 书籍信息：\n\n${infoLines.join('\n')}',
      _roleStateContent(book),
    ].where((block) => block.isNotEmpty).toList();
    return blocks.join('\n\n');
  }

  /// `# 角色状态栏内容：`（层级一行 + 每个类别一段格式；都空 → 整块不要）。
  static String _roleStateContent(Book book) {
    final hierarchy = lineText(book.roleHierarchy);
    final categories = [
      for (final category in book.roleCategories)
        if (blockText(category.format).isNotEmpty) category,
    ];
    final parts = <String>[
      if (hierarchy.isNotEmpty) '角色层级排序规则：`$hierarchy`',
      if (categories.isNotEmpty) _categoryFormats(categories),
    ];
    if (parts.isEmpty) return '';
    return '# 角色状态栏内容：\n\n${parts.join('\n\n')}';
  }

  /// 类别格式段：`【类别名】` 包裹角色类别名（system 里 `【】` 的唯一用法）。
  static String _categoryFormats(List<RoleCategory> categories) {
    final lines = <String>[
      '角色类别描述格式（`## 角色状态` 均须按此组织每个角色的属性项）：',
    ];
    for (final category in categories) {
      lines
        ..add('')
        ..add('【${category.name}】')
        ..add('')
        ..add(blockText(category.format));
    }
    return lines.join('\n');
  }

  // ---------------------------------------------------------------------------
  // 5. setting（书籍设定 + Mod 设定 / 书籍世界书 + Mod 世界书）
  // ---------------------------------------------------------------------------

  /// `{system_setting}`：两个子模块各自「谁空谁删」，Mod 内容紧贴书籍内容往下接。
  static String setting({
    required Book book,
    required String worldBookEntries,
    required ModsBundle? mods,
  }) {
    final settingBody = joinParagraphs([
      book.baseSetting,
      mods?.settingPrompts,
    ]);
    final worldBody = joinParagraphs([worldBookEntries, mods?.worldBooks]);
    final blocks = <String>[
      if (settingBody.isNotEmpty) '# 书籍设定和要求：\n\n$settingBody',
      if (worldBody.isNotEmpty) '# 世界书：\n\n$worldBody',
    ];
    return blocks.join('\n\n');
  }

  // ---------------------------------------------------------------------------
  // 6. writingStyle（文笔要求 / Mod 文笔 / 文笔参考范文）
  // ---------------------------------------------------------------------------

  /// 「文笔参考范文」块内导语（没有范文时随整块删除）。
  static const String styleReferenceLead =
      '**本块为优先级最高的文风与文笔依据**：'
      '除用户在本轮明确提出其他文风要求外，撰写正文时须遵循其句式、节奏、用词与标点习惯。';

  /// 「文笔要求」子模块标题（冲突标记写在这里）。
  static const String writingRequirementsTitle =
      '# 文笔要求 *（与本书其它设定冲突时以此为准）*：';

  /// `{system_writing_style}`：三个来源按「要求 → Mod → 范文」排，范文最高优先。
  static String writingStyle({required Book book, required ModsBundle? mods}) {
    final requirements = blockText(book.writingRequirements);
    final modWriting = blockText(mods?.writingStylePrompts);
    final reference = blockText(book.writingStyle);
    final blocks = <String>[
      if (requirements.isNotEmpty)
        '$writingRequirementsTitle\n\n$requirements',
      if (modWriting.isNotEmpty) '# 文笔要求与参考段落：\n\n$modWriting',
      if (reference.isNotEmpty)
        '# 文笔参考范文：\n\n$styleReferenceLead\n\n$reference',
    ];
    return blocks.join('\n\n');
  }

  // ---------------------------------------------------------------------------
  // 7. accordEnding（简要工具指南 + 文风口径；不提供 Mod 注入器）
  // ---------------------------------------------------------------------------

  /// 工具指南条目（只列本轮真的注册了的工具；工具名照抄，其余一个字别多写）。
  ///
  /// 键是工具名（真源见 `state_tool_names.dart` 与联网工具常量）。
  static const Map<String, String> toolGuideLines = {
    kReadWorldStateToolName:
        '读取以往轮次的世界状态；调研阶段须与 `$kReadHistoryToolName` '
        '在同一次响应中一并调用，读取结果即为该栏目的锚点来源。',
    kEditWorldStateToolName: '按锚点修改世界状态；仅限维护回合使用。',
    kReadHistoryToolName:
        '读取以往轮次的记忆总结；调研阶段须与 `$kReadWorldStateToolName` '
        '在同一次响应中一并调用，读取结果即为该栏目的锚点来源。',
    kEditHistoryToolName: '按锚点修改记忆总结；仅限维护回合使用。',
    kWebSearchToolName: '执行联网搜索，返回标题、链接与摘要；摘要不得作为正文内容使用。',
    kWebFetchPageToolName:
        '打开网页并读取正文；检索返回结果后，必须使用该工具阅读最相关的 1~3 个页面。',
  };

  /// 文风口径收口句（排在工具指南之后、`{system_must-}` 之前）。
  static const String styleToneClosing =
      '# 文风口径：\n'
      '\n'
      '文风一律以主人的指令、「文笔要求」与「文笔参考范文」（若存在）为准；'
      '沿用上文 assistant 的措辞与腔调为错误行为。';

  /// 简要工具指南正文（一条一行；未知名忽略、重复名只出一次）。
  static String briefToolGuide(List<String> toolNames) {
    final seen = <String>{};
    final lines = <String>[];
    for (final name in toolNames) {
      final line = toolGuideLines[name];
      if (line == null) continue;
      if (!seen.add(name)) continue;
      lines.add('- `$name`：$line');
    }
    return lines.join('\n');
  }

  /// `{system_accord_ending}`：工具指南（空则连标题删）+ 文风口径。
  static String accordEnding(List<String> toolNames) {
    final guide = briefToolGuide(toolNames);
    final blocks = <String>[
      if (guide.isNotEmpty) '# 简要工具指南：\n\n$guide',
      styleToneClosing,
    ];
    return blocks.join('\n\n');
  }
}
