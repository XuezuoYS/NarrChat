import 'character_state_merge.dart';

/// AI 回复解析结果（对应 6 个二级标题区块）。
class ParsedAiResponse {
  const ParsedAiResponse({
    this.aiNarrative = '',
    this.worldState = '',
    this.characterState = '',
    this.memorySummary = '',
    this.currentTime = '',
    this.recommendedAction = '',
  });

  final String aiNarrative;
  final String worldState;
  final String characterState;
  final String memorySummary;
  final String currentTime;
  final String recommendedAction;

  bool get isEmpty =>
      aiNarrative.isEmpty &&
      worldState.isEmpty &&
      characterState.isEmpty &&
      memorySummary.isEmpty &&
      currentTime.isEmpty &&
      recommendedAction.isEmpty;
}

/// 按二级标题（##）解析 AI 回复的容错解析器（核心逻辑）。
///
/// AI 必须严格返回以下 Markdown 结构，App 按 `##` 标题提取对应区块：
/// ```
/// ## 剧情演绎   -> ai_narrative
/// ## 世界状态   -> world_state
/// ## 角色状态   -> character_state（纯文本块，绝不解析内部结构）
/// ## 记忆总结   -> memory_summary
/// ## 当前时间   -> current_time
/// ## 推荐行动   -> recommended_action
/// ```
///
/// 容错策略：
/// - 某个标题缺失时，对应字段存为空字符串，绝不崩溃；
/// - 标题前多余空白、`#` 与标题之间缺少空格（如 `##剧情演绎`）、
///   标题层级不是严格的 `##`（如 `#` 或 `###`）均可容忍；
/// - 首个标题之后未匹配的杂散内容将被丢弃；首个标题之前的无标题内容
///   会被保留，仅在剧情演绎缺失时作为正文兜底；
/// - `## 角色状态` 的正文允许整体包在 ```markdown 围栏内（输出契约形态，
///   见 `PromptV3Sections.characterStateFormat` 的围栏要求）：提取时剥离该围栏
///   （无围栏同样兼容），入库 / 编辑器 / 面板一律只面对纯文本。
///
///   角色状态是**本轮增量**（默认模式只含出场 / 待删除角色）；按名字合并进
///   上一轮完整状态由 `CharacterStateMerge` 在落库前完成，本解析器不猜结构。
///
/// 剧情演绎缺失时的正文兜底（应对 AI 幻觉放弃输出 `## 剧情演绎`）：
/// 1. 存在 `正文` 标题区块时，将其内容视为正文（优先级次之）；
/// 2. 否则若响应开头存在「无标题直接开始生成」的内容，将其视为正文。
///
/// 反解析（[serialize]）：与 [parse] 互逆，将 [ParsedAiResponse] 还原为
/// 「原生返回」格式的 Markdown 文本（6 个 `##` 区块齐全）。
/// `characterStateAsReference: true` 是**历史输入形态**（默认模式）：去掉
/// `## 角色状态`、末尾追加 `<characterState>` 参考块，不属于 [parse] 的逆。
class AiResponseParser {
  AiResponseParser._();

  static const List<String> _sections = [
    '剧情演绎',
    '世界状态',
    '角色状态',
    '记忆总结',
    '当前时间',
    '推荐行动',
    '正文',
  ];

  /// 「正文」标题区块的内部标记字段名（不属于 [ParsedAiResponse] 的公开字段）。
  static const String _bodyField = '__body__';

  static const Map<String, String> _sectionToField = {
    '剧情演绎': 'aiNarrative',
    '世界状态': 'worldState',
    '角色状态': 'characterState',
    '记忆总结': 'memorySummary',
    '当前时间': 'currentTime',
    '推荐行动': 'recommendedAction',
    // 「正文」为内部兜底区块：仅在剧情演绎缺失时用作正文（见 [parse]）。
    '正文': _bodyField,
  };

  /// 字段 → 区块标题（反解析用），由 [_sectionToField] 派生，保持单一映射来源；
  /// 内部兜底区块（[_bodyField]）不属于 [ParsedAiResponse]，不参与反解析。
  static final Map<String, String> _fieldToSection = {
    for (final e in _sectionToField.entries)
      if (e.value != _bodyField) e.value: e.key,
  };

  static ParsedAiResponse parse(String raw) {
    final buffers = <String, StringBuffer>{
      for (final field in _sectionToField.values) field: StringBuffer(),
    };

    if (raw.trim().isEmpty) {
      return const ParsedAiResponse();
    }

    // 当前正在写入的字段；未匹配到任何区块前为 null。
    String? currentField;
    // 响应开头、首个标题之前的无标题内容（可能为「无标题直接开始生成的正文」）。
    final preamble = StringBuffer();
    // 是否已遇到第一个标题：此后内容不再计入 [preamble]。
    var encounteredHeading = false;

    for (final line in raw.split('\n')) {
      final heading = _tryParseHeading(line);
      if (heading != null) {
        encounteredHeading = true;
        final field = _matchSection(heading);
        if (field != null) {
          currentField = field;
          continue;
        }
        // 未知标题：不重置当前区块（角色状态内部结构需原样保留），
        // 标题行随之下沉写入当前区块；若尚未进入任何区块则继续丢弃。
      }
      if (currentField != null) {
        buffers[currentField]!.writeln(line);
      } else if (!encounteredHeading) {
        preamble.writeln(line);
      }
    }

    String fieldValue(String key) => buffers[key]!.toString().trim();

    // 剧情演绎正文兜底：剧情演绎 → 正文区块 → 无标题开头内容。
    var aiNarrative = fieldValue('aiNarrative');
    if (aiNarrative.isEmpty) {
      aiNarrative = fieldValue(_bodyField);
    }
    if (aiNarrative.isEmpty) {
      aiNarrative = preamble.toString().trim();
    }

    return ParsedAiResponse(
      aiNarrative: aiNarrative,
      worldState: fieldValue('worldState'),
      // 角色状态按契约可能带 ```markdown 围栏：提取即剥离（无围栏也兼容）。
      characterState: stripOptionalFence(fieldValue('characterState')),
      memorySummary: fieldValue('memorySummary'),
      currentTime: fieldValue('currentTime'),
      recommendedAction: fieldValue('recommendedAction'),
    );
  }

  /// ``` 围栏开启行（``` / ```markdown / ```md，允许前后空白）。
  static final RegExp _fenceOpen = RegExp(r'^```\s*(?:markdown|md)?\s*$');

  /// 剥离可选围栏：**仅当**「首行是围栏开启、末行是围栏关闭」成对出现时剥离，
  /// 其余情况原样返回（无围栏形态 = 与带围栏形态等效）。
  static String stripOptionalFence(String text) {
    final lines = text.split('\n');
    if (lines.length < 2) return text;
    if (lines.last.trim() != '```') return text;
    if (!_fenceOpen.hasMatch(lines.first.trim())) return text;
    return lines.sublist(1, lines.length - 1).join('\n').trim();
  }

  /// 按契约给角色状态正文补回 ```markdown 围栏（空字段保持空区块形态）。
  ///
  /// 反解析（历史 assistant 消息）与正文契约同形，模型在历史里看到的形状与
  /// 系统指令要求的一致；[parse] 提取时会再次剥离，故 `parse(serialize(x))`
  /// 往返不变。
  static String fenceCharacterState(String value) {
    final text = stripOptionalFence(value).trim();
    if (text.isEmpty) return '';
    return '```markdown\n$text\n```';
  }

  /// 反解析：将 [ParsedAiResponse] 还原为「原生返回」格式的 Markdown 文本。
  ///
  /// 区块顺序为 AI 被要求的输出顺序（与 `PromptV3Sections.sectionOrder` 一致）：
  /// 剧情演绎 → 推荐行动 → 当前时间 → 世界状态 → 角色状态 → 记忆总结。
  /// 空字段也输出对应的空 `## 标题` 区块，保持 6 区块齐全形态；
  /// 字段值原样写入（[parse] 的产物字段均已 trim），因此
  /// `parse(serialize(x))` 可还原出相同的 [ParsedAiResponse]（round-trip）。
  /// 角色状态按输出契约补回 ```markdown 围栏（见 [fenceCharacterState]）。
  ///
  /// [characterStateAsReference] = true 时改为**历史输入形态**（默认模式）：
  /// 去掉 `## 角色状态` 区块，改为在消息末尾追加 `<characterState>` 参考块
  /// （见 [characterStateReferenceBlock]）。该形态只用于发给模型的历史消息，
  /// **不是** [parse] 的逆；全量模式（设置开）用默认形态 = 成品格式。
  static String serialize(
    ParsedAiResponse parsed, {
    bool characterStateAsReference = false,
    int roundIndex = 0,
  }) {
    final body = _serializeBlocks([
      ('aiNarrative', parsed.aiNarrative),
      ('recommendedAction', parsed.recommendedAction),
      ('currentTime', parsed.currentTime),
      ('worldState', parsed.worldState),
      if (!characterStateAsReference)
        ('characterState', fenceCharacterState(parsed.characterState)),
      ('memorySummary', parsed.memorySummary),
    ]);
    if (!characterStateAsReference) return body;
    return _appendCharacterReference(
      body,
      parsed.characterState,
      roundIndex: roundIndex,
    );
  }

  /// Agent **Lv.1** 正文序列化：四个小节（`## 剧情演绎` → `## 推荐行动` →
  /// `## 当前时间` → `## 角色状态`）。
  ///
  /// 与 [serialize] 的差别：**不含 `## 世界状态` 与 `## 记忆总结`**——这两栏
  /// 由状态工具读写，历史里出现它们会让模型照抄。角色状态仍由正文携带，故保留；
  /// 角色状态同样按契约补回 ```markdown 围栏（见 [fenceCharacterState]）。
  ///
  /// [characterStateAsReference] = true 时与 [serialize] 同一口径：去掉
  /// `## 角色状态`，末尾追加 `<characterState>` 参考块（默认模式）。
  static String serializeAgentBodyWithCharacter(
    ParsedAiResponse parsed, {
    bool characterStateAsReference = false,
    int roundIndex = 0,
  }) {
    final body = _serializeBlocks([
      ('aiNarrative', parsed.aiNarrative),
      ('recommendedAction', parsed.recommendedAction),
      ('currentTime', parsed.currentTime),
      if (!characterStateAsReference)
        ('characterState', fenceCharacterState(parsed.characterState)),
    ]);
    if (!characterStateAsReference) return body;
    return _appendCharacterReference(
      body,
      parsed.characterState,
      roundIndex: roundIndex,
    );
  }

  /// 历史消息里的角色状态**参考块**（「每轮全量重写角色状态栏」关闭时）。
  ///
  /// 形态：`<characterState round="N">…</characterState>`；空状态带
  /// `empty="true"`（如 `<characterState round="1" empty="true"></characterState>`）。
  /// 它是**输入**，不是输出格式：不带 `## 角色状态` 标题与围栏，也不参与
  /// [parse] 的反解析——模型本轮仍按正文契约写 `## 角色状态` 增量。
  static String characterStateReferenceBlock(
    String characterState, {
    int roundIndex = 0,
  }) {
    final tag = CharacterStateMerge.referenceTag;
    final head = roundIndex > 0 ? '<$tag round="$roundIndex"' : '<$tag';
    final text = stripOptionalFence(characterState).trim();
    if (text.isEmpty) return '$head empty="true"></$tag>';
    return '$head>\n$text\n</$tag>';
  }

  /// 把参考块追加到历史消息末尾（已有正文时空一行）。
  static String _appendCharacterReference(
    String body,
    String characterState, {
    required int roundIndex,
  }) {
    final block = characterStateReferenceBlock(
      characterState,
      roundIndex: roundIndex,
    );
    return body.isEmpty ? block : '$body\n\n$block';
  }

  /// [serialize] / [serializeAgentBodyWithCharacter] 的共同实现：按给定字段
  /// 顺序输出 `## 标题` 区块（空字段仍输出空标题，保持形态稳定）。
  static String _serializeBlocks(List<(String, String)> blocks) {
    final buf = StringBuffer();
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) {
        buf.write('\n\n');
      }
      final (field, value) = blocks[i];
      buf.write('## ${_fieldToSection[field]!}');
      if (value.isNotEmpty) {
        buf.write('\n$value');
      }
    }
    return buf.toString();
  }

  /// 尝试把一行解析为 Markdown 标题，返回标题文本；非标题行返回 null。
  static String? _tryParseHeading(String line) {
    final trimmed = line.trimLeft();
    final match = RegExp(r'^(#{1,6})\s*(.+)$').firstMatch(trimmed);
    if (match == null) return null;
    return match.group(2)!.trim();
  }

  /// 返回首个「正文类标题」（`## 剧情演绎` / `## 正文`，含 `##剧情演绎`、
  /// `#`/`###` 等容错形态）在原文本中的**行起点偏移**；未找到返回 null。
  ///
  /// 用于 AGENT 帧级正文分类：标题帧才算「正文已产出」，无标题的说明性文字
  ///（如「我先搜索一下…」）只是开场白，不作为正文、也不阻塞后续真正正文。
  static int? storyHeadingStart(String raw) {
    if (raw.trim().isEmpty) return null;
    var lineStart = 0;
    for (final line in raw.split('\n')) {
      final heading = _tryParseHeading(line);
      if (heading != null) {
        final field = _matchSection(heading);
        if (field == 'aiNarrative' || field == _bodyField) return lineStart;
      }
      lineStart += line.length + 1;
    }
    return null;
  }

  /// 将标题文本与已知区块名匹配（忽略所有空白，提高容错性）。
  static String? _matchSection(String heading) {
    final normalized = heading.replaceAll(RegExp(r'\s+'), '');
    for (final section in _sections) {
      if (normalized == section) {
        return _sectionToField[section];
      }
    }
    return null;
  }
}
