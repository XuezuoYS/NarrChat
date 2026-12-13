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
/// - **兼容 `<characterState>` 参考块的模仿**（默认模式最常见）：模型看到历史里
///   的 `<characterState round="N">…</characterState>` 后，可能把它当成输出格式
///   照抄。解析侧把**含角色条目的**标签块当作角色状态的备用载体——标签与围栏
///   一并剥掉，正文照常落库；纯正文 / 说明文字的标签块只剥标签，内容留在原处；
///   `## 角色状态` 与标签的**组合**（标题在前 / 标签在前、同一行相邻）都兼容，
///   且标签块不会污染当前时间、世界状态等相邻区块。该兼容只放宽**输入**，
///   不改变输出契约；历史消息序列化会顺带剥掉旧数据里残留的标签，避免越套越深。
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

  /// 角色状态标签标记：`<characterState …>` / `</characterState>`。
  ///
  /// 容忍标签名大小写、标签内空白、属性（`round="2"` / `empty="true"`）与自闭合。
  /// 标签名以 [CharacterStateMerge.referenceTag] 为单一真源——它与历史参考块
  /// 必须始终一致。
  static final RegExp _characterStateMarker = RegExp(
    '<\\s*/?\\s*${RegExp.escape(CharacterStateMerge.referenceTag)}'
    '(?:\\s[^<>]*)?\\s*/?\\s*>',
    caseSensitive: false,
  );

  /// 关闭标签（配对用；不接受属性）。
  static final RegExp _characterStateClose = RegExp(
    '<\\s*/\\s*${RegExp.escape(CharacterStateMerge.referenceTag)}\\s*>',
    caseSensitive: false,
  );

  /// 标记以 `</` 开头 = 关闭标签。
  static final RegExp _closeMarkerPrefix = RegExp(r'^<\s*/');

  /// 标记以 `/>` 结尾 = 自闭合（允许 `/` 与 `>` 之间有空白）。
  static final RegExp _selfClosingMarker = RegExp(r'/\s*>$');

  /// 整行只有标题记号（如 `#` / `##`），用于判断标签是否处在「标题之后」。
  static final RegExp _headingOnly = RegExp(r'^#{1,6}$');

  /// `## 角色名` 行（恰好两个 `#`，允许行首空白与缺空格；`###` 及以下不算）。
  static final RegExp _stateEntryHeading = RegExp(r'^\s*##(?!#)\s*\S');

  static final RegExp _whitespace = RegExp(r'\s+');

  static ParsedAiResponse parse(String raw) {
    final buffers = <String, StringBuffer>{
      for (final field in _sectionToField.values) field: StringBuffer(),
    };

    if (raw.trim().isEmpty) {
      return const ParsedAiResponse();
    }

    // 先把 `<characterState>` 标签块摘出来（模型模仿历史参考块的形态）：
    // 标签块内容作为角色状态的备用载体，标签本身不再进入任何区块。
    final pulled = _pullCharacterStateBlocks(raw);

    // 当前正在写入的字段；未匹配到任何区块前为 null。
    String? currentField;
    // 响应开头、首个标题之前的无标题内容（可能为「无标题直接开始生成的正文」）。
    final preamble = StringBuffer();
    // 是否已遇到第一个标题：此后内容不再计入 [preamble]。
    var encounteredHeading = false;

    for (final line in pulled.text.split('\n')) {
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
      // 角色状态优先取 `## 角色状态` 区块（输出契约形态），取不到再看标签块：
      // 模型模仿参考块时会把增量写在 `<characterState>` 里。两处都做同一套清洗
      // （剥标签 / 围栏 / 重复的「角色状态」标题行）。
      characterState: _resolveCharacterState(
        fieldValue('characterState'),
        pulled.blocks,
      ),
      memorySummary: fieldValue('memorySummary'),
      currentTime: fieldValue('currentTime'),
      recommendedAction: fieldValue('recommendedAction'),
    );
  }

  /// 角色状态最终取值：`## 角色状态` 区块里有角色条目（`## 角色名`）时优先；
  /// 区块缺失 / 为空 / 只剩说明文字时，回退到 `<characterState>` 标签块。
  ///
  /// 两者同时存在「都有条目」时以区块为准——区块是输出契约形态，标签块更可能
  /// 只是模型照抄进来的上一轮参考内容。
  static String _resolveCharacterState(
    String sectionValue,
    List<String> tagBlocks,
  ) {
    final fromSection = sanitizeCharacterState(sectionValue);
    if (_hasStateHeadings(fromSection)) return fromSection;
    final fromTags = sanitizeCharacterState(tagBlocks.join('\n\n'));
    return fromTags.isNotEmpty ? fromTags : fromSection;
  }

  /// 是否含角色状态的结构行（`## 角色名`；`#` 只是类别、`###` 及以下算正文，
  /// 都不构成一次可用的增量）。
  static bool _hasStateHeadings(String text) {
    for (final line in text.split('\n')) {
      if (_stateEntryHeading.hasMatch(line)) return true;
    }
    return false;
  }

  /// 清洗角色状态正文：剥标签标记、可选围栏、重复的「角色状态」标题行。
  ///
  /// 历史消息（[fenceCharacterState] / [characterStateReferenceBlock]）也走同一
  /// 清洗：旧数据里残留的标签不会继续被模型模仿，也不会在下一轮里越套越深。
  static String sanitizeCharacterState(String text) {
    var value = text;
    // 交替剥「标签 → 围栏 → 重复标题」；最多三轮，正常输入一轮就稳定。
    for (var i = 0; i < 3; i++) {
      final before = value;
      value = value.replaceAll(_characterStateMarker, '').trim();
      value = stripOptionalFence(value).trim();
      value = _stripLeadingSectionHeading(value);
      if (value == before) break;
    }
    return value;
  }

  /// 去掉开头的「角色状态」标题行（`<characterState> ## 角色状态` 这类组合形态）。
  static String _stripLeadingSectionHeading(String text) {
    final lines = text.split('\n');
    if (lines.isEmpty) return text;
    final heading = _tryParseHeading(lines.first);
    if (heading == null) return text;
    if (heading.replaceAll(_whitespace, '') != '角色状态') return text;
    return lines.sublist(1).join('\n').trim();
  }

  /// 摘出响应里的 `<characterState>` 标签块。
  ///
  /// 返回「去掉标签块之后的文本」+「各块正文」。规则：
  /// - 只有**行首**（前面最多是标题标记或 `## 角色状态` 标题本身）的开启标签
  ///   才算候选——正文里顺口提到标签时原样保留，避免误吞剧情；
  /// - 只有含 `## 角色名` 条目、且不包着别的区块的候选才当角色状态摘走；
  ///   纯正文 / 说明文字只剥标签、内容留在原处参与正常解析；
  /// - 块内有配对关闭标签时整块摘除；未闭合时取到下一个已知区块标题之前；
  /// - 自闭合标签按空块处理；**独占一行**的孤立关闭标签剔除，行内提到的保留；
  /// - 块内若包着**别的**区块标题（如整份回复被套进标签），只去掉标签本身、
  ///   内容留在原处，交给正常解析，避免把正文误当角色状态吞掉。
  static ({String text, List<String> blocks}) _pullCharacterStateBlocks(
    String raw,
  ) {
    final kept = StringBuffer();
    final blocks = <String>[];
    var cursor = 0;
    while (cursor < raw.length) {
      final match = _characterStateMarker.firstMatch(raw.substring(cursor));
      if (match == null) break;
      final start = cursor + match.start;
      final end = cursor + match.end;
      final marker = match.group(0)!;

      // 孤立关闭标签：独占一行时剔除（防止旧残留污染相邻区块）；行内提到时保留。
      if (_closeMarkerPrefix.hasMatch(marker)) {
        final before = raw.substring(_lineStartOf(raw, start), start).trim();
        final after = raw.substring(end, _lineEndOf(raw, end)).trim();
        kept.write(
          before.isEmpty && after.isEmpty
              ? raw.substring(cursor, start)
              : raw.substring(cursor, end),
        );
        cursor = end;
        continue;
      }
      // 正文里的内联标签（如「模型会输出 <characterState>」）：不当块，原样保留。
      if (!_isCharacterStateBlockStart(raw, start)) {
        kept.write(raw.substring(cursor, end));
        cursor = end;
        continue;
      }
      kept.write(raw.substring(cursor, start));
      // 自闭合：无正文，直接剔除。
      if (_selfClosingMarker.hasMatch(marker)) {
        cursor = end;
        continue;
      }
      final close = _characterStateClose.firstMatch(raw.substring(end));
      if (close == null) {
        // 未闭合：内容取到下一个已知区块标题之前（或文末）。
        final stop = _nextSectionLineStart(raw, end) ?? raw.length;
        final content = raw.substring(end, stop);
        if (_looksLikeCharacterState(content)) {
          blocks.add(content);
        } else {
          kept.write(content);
        }
        cursor = stop;
        continue;
      }
      final closeStart = end + close.start;
      final closeEnd = end + close.end;
      final content = raw.substring(end, closeStart);
      if (_looksLikeCharacterState(content)) {
        blocks.add(content);
      } else {
        kept.write(content);
      }
      cursor = closeEnd;
    }
    kept.write(raw.substring(cursor));
    return (text: kept.toString(), blocks: blocks);
  }

  /// 标签块内容能否当角色状态增量：含 `## 角色名` 条目，且不包着别的区块。
  static bool _looksLikeCharacterState(String content) =>
      _hasStateHeadings(content) && !_containsOtherSectionHeading(content);

  /// [index] 所在行的行首偏移。
  static int _lineStartOf(String raw, int index) =>
      index == 0 ? 0 : raw.lastIndexOf('\n', index - 1) + 1;

  /// [index] 所在行的行尾（换行符之前）偏移。
  static int _lineEndOf(String raw, int index) {
    final newline = raw.indexOf('\n', index);
    return newline < 0 ? raw.length : newline;
  }

  /// 开启标签是否处在「块的位置」：行首，或紧跟标题标记 / `## 角色状态` 标题。
  static bool _isCharacterStateBlockStart(String raw, int tagStart) {
    final prefix = raw.substring(_lineStartOf(raw, tagStart), tagStart).trim();
    if (prefix.isEmpty || _headingOnly.hasMatch(prefix)) return true;
    final heading = _tryParseHeading(prefix);
    if (heading == null) return false;
    return _matchSection(heading) == 'characterState';
  }

  /// 从 [from] 起，下一个「已知区块」标题行的起点（行首的偏移）；没有返回 null。
  static int? _nextSectionLineStart(String raw, int from) {
    var lineStart = from;
    while (lineStart < raw.length) {
      final newline = raw.indexOf('\n', lineStart);
      final lineEnd = newline < 0 ? raw.length : newline;
      final atLineStart = lineStart == 0 || raw[lineStart - 1] == '\n';
      if (atLineStart) {
        final heading = _tryParseHeading(raw.substring(lineStart, lineEnd));
        if (heading != null && _matchSection(heading) != null) return lineStart;
      }
      if (newline < 0) break;
      lineStart = newline + 1;
    }
    return null;
  }

  /// 标签块内是否包着**别的**区块标题（角色状态除外）。
  static bool _containsOtherSectionHeading(String text) {
    for (final line in text.split('\n')) {
      final heading = _tryParseHeading(line);
      if (heading == null) continue;
      final field = _matchSection(heading);
      if (field != null && field != 'characterState') return true;
    }
    return false;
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
  /// 往返不变。写入前先做 [sanitizeCharacterState]：旧数据里残留的标签标记
  /// 不会带进历史消息，避免模型继续模仿标签。
  static String fenceCharacterState(String value) {
    final text = sanitizeCharacterState(value);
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
  ///
  /// 正文先经 [sanitizeCharacterState] 清洗：旧数据里残留的标签标记会被剥掉，
  /// 不会与参考块自身叠成嵌套标签再被模型模仿。
  static String characterStateReferenceBlock(
    String characterState, {
    int roundIndex = 0,
  }) {
    final tag = CharacterStateMerge.referenceTag;
    final head = roundIndex > 0 ? '<$tag round="$roundIndex"' : '<$tag';
    final text = sanitizeCharacterState(characterState);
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

  /// 这段文字是否就是一个「正文之后的区块标题」（推荐行动 / 当前时间 / 世界状态 /
  /// 角色状态 / 记忆总结，含 `##世界状态`、`#`/`###` 等容错形态）。
  ///
  /// 流式期间整份原始输出（剧情演绎 + 推荐行动 + 状态各栏）都渲染在同一段正文里，
  /// 落库后只留剧情演绎。生成结束的落点据此区分「读者在读正文」与「读者在读正文之后」：
  /// 后者对应的内容落库后要么被解析走、要么挪到气泡底部，跟着原位置没有意义。
  ///
  /// Markdown 渲染后标题只剩区块名本身（`##` 记号被吃掉），所以两种形态都认。
  static bool isPostBodySectionHeading(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final heading = _tryParseHeading(trimmed) ?? trimmed;
    final field = _matchSection(heading);
    return field != null && field != 'aiNarrative' && field != _bodyField;
  }

  /// 将标题文本与已知区块名匹配（忽略所有空白，提高容错性）。
  ///
  /// 先剥掉状态标签标记：`<characterState>` 与「角色状态」标题的组合
  /// （标签在前 / 标题在前）都能落到同一个区块。
  static String? _matchSection(String heading) {
    final normalized = _stripCharacterStateMarkers(heading)
        .replaceAll(_whitespace, '');
    for (final section in _sections) {
      if (normalized == section) {
        return _sectionToField[section];
      }
    }
    return null;
  }

  /// 去掉文本里的状态标签标记（保留其包围的内容）。
  static String _stripCharacterStateMarkers(String text) =>
      text.replaceAll(_characterStateMarker, '').trim();
}
