import '../../../models/prompt_language.dart';
import '../../../models/round.dart';
import '../../../utils/memory_entry_format.dart';
import 'state_tool_names.dart';

/// 状态节区（工具 `section` 参数的合法取值）。
///
/// 只包含**由工具维护**的两栏：世界状态与历史（记忆总结）。角色状态与当前时间
/// 仍随正文携带（角色状态在正文 `## 角色状态` 小节、时间在 `## 当前时间` 小节），
/// 不在本枚举里。
enum AgentStateSection {
  worldState,
  memorySummary;

  String get id => switch (this) {
    AgentStateSection.worldState => 'worldState',
    AgentStateSection.memorySummary => 'memorySummary',
  };

  String get label => switch (this) {
    AgentStateSection.worldState => '世界状态',
    AgentStateSection.memorySummary => '记忆总结',
  };

  /// 模型面向的栏目名（英文模式下给英文；中文模式与 [label] 一致）。
  ///
  /// 仅用于说明文字；状态块标签 `<worldState>` / `<memorySummary>` 与提示词
  /// 标题仍用中文协议记号。
  String modelLabel(PromptLanguage language) => switch (this) {
    AgentStateSection.worldState => language.isEnglish ? 'World state' : label,
    AgentStateSection.memorySummary =>
      language.isEnglish ? 'Memory summary' : label,
  };

  /// 快照块标签（与 [id] 同义，单独留出以便渲染格式将来调整时解耦）。
  String get tag => id;

  /// 本栏目的读取器工具名（映射的唯一真源；提示词与工具注册共用）。
  String get readToolName => switch (this) {
    AgentStateSection.worldState => kReadWorldStateToolName,
    AgentStateSection.memorySummary => kReadHistoryToolName,
  };

  /// 本栏目的编辑器工具名。
  String get editToolName => switch (this) {
    AgentStateSection.worldState => kEditWorldStateToolName,
    AgentStateSection.memorySummary => kEditHistoryToolName,
  };

  static AgentStateSection? parse(String? raw) {
    for (final s in AgentStateSection.values) {
      if (s.id == raw) return s;
    }
    return null;
  }
}

/// 单条锚定式行级编辑指令（编辑文件式，但**不用行号**）。
///
/// 定位的唯一依据是 [before]：当前状态快照（对应栏目读取工具的输出）中的
/// 某行（或连续多行）。应用侧按下述优先级匹配（见 `AgentStateWorkingCopy`
/// 的 `_findAnchor`）：整行逐字 → 归一化整行 → 归一化行内子串，并要求**唯一**
/// 命中。模型不需要（也不应该）计算行号。
class AgentLineEdit {
  /// op：
  /// - `append`：把 [newLine] 追加到栏目**末尾**（记忆条目等追加场景首选，
  ///   无需任何定位）；
  /// - `set`：以 [before] 锚定（唯一匹配）整段行后替换为 [newLine]；
  /// - `insertAfter`：以 [before] 锚定后在其后插入 [newLine]；
  /// - `delete`：以 [before] 锚定后删除该段行；
  /// - `noChange`：声明本轮无变化（[reason] 必填）；
  /// - `reset`：整栏目替换（仅限空栏目 / 首次填入 / 明确重排）。
  final String op;

  /// 锚点：必须与快照中某行（或连续多行，用 `\n` 连接）**逐字相同**
  /// （空白与全半角标点宽容；`set / insertAfter / delete` 必备）。
  final String before;

  /// 新内容：`append` / `insertAfter` 为新增行文本；`set` 为替换后文本；
  /// `reset` 为栏目新全文（均可含 `\n`）。
  final String newLine;

  /// `noChange` 的理由（一句话）：未变更必须**声明原因**，
  /// 不再允许用空 `noChange` 蒙过完整性检查。
  final String reason;

  const AgentLineEdit({
    required this.op,
    this.before = '',
    this.newLine = '',
    this.reason = '',
  });
}

/// 行级状态修改结果。
class StateLineResult {
  /// 是否应用成功。
  final bool applied;

  /// **UI 摘要**（工具卡片一行展示用，短）。
  final String message;

  /// **回传模型**的完整内容（含编辑后的栏目当前全文，供后续锚点逐字复制）。
  final String detail;

  const StateLineResult({
    required this.applied,
    required this.message,
    String? detail,
  }) : detail = detail ?? message;
}

/// 锚点匹配结果：命中的行区间（含）。
typedef _AnchorMatch = ({int start, int end});

/// 本轮 AGENT 生成的状态「工作副本」。
///
/// 以最新一轮快照（[lastRound]）为基座；世界状态与历史两个状态工具只作用于本
/// 副本；本轮成功时由调用方（`RoundProvider._mergedSnapshot`）按栏拼装落库，
/// 失败 / 取消时整体丢弃。
///
/// 【只托管两栏】世界状态与历史（记忆总结）由工具维护；**角色状态与当前时间仍随
/// 正文携带**（正文 `## 角色状态` / `## 当前时间` 小节），不进入本副本——因此本类
/// 没有角色字段，也没有角色块级别的校验。
///
/// 【锚定式编辑】模型只提供**变更的行**（op=set/insertAfter/delete 以 `before`
/// 原文锚定 + 唯一匹配校验；op=append 追加到栏目末尾），未触及的行一字不动。
/// 匹配按「整行逐字 → 归一化整行 → 归一化行内子串」三级放宽（归一化 = 折叠
/// 空白 + 全半角标点统一 + 列表前导符统一），**仅用于比较**，存储仍保留原文
/// 字节。失败时回传该栏目当前全文，让下一帧的锚点必然命中。
///
/// 【结构性校验】记忆总结每轮必须**恰好一条**本轮（轮次 = N）条目；
/// `noChange` 必须附 `reason`（记忆总结不允许 noChange）。
/// 条目解析与计数复用 `utils/memory_entry_format.dart`（新格式与旧格式兼容）。
class AgentStateWorkingCopy {
  AgentStateWorkingCopy({
    required this.roundIndex,
    Round? lastRound,
    this.language = PromptLanguage.zh,
  }) : worldState = lastRound?.worldState ?? '',
       memorySummary = lastRound?.memorySummary ?? '',
       currentTime = lastRound?.currentTime ?? '',
       baseWorldState = lastRound?.worldState ?? '',
       baseMemorySummary = lastRound?.memorySummary ?? '';

  final int roundIndex;

  /// 模型面向反馈的语言（默认中文）。
  ///
  /// 只影响本工作副本生成的说明 / 报错文字；状态正文本身是用户数据，原样保留。
  final PromptLanguage language;

  String worldState;
  String memorySummary;
  String currentTime;

  /// 上一轮的原始快照（世界状态「逐字节未变 = 无效编辑」的比对基线，不随编辑
  /// 变化）。
  final String baseWorldState;
  final String baseMemorySummary;

  /// 本轮被「触及」的栏目（编辑或 noChange 声明均计入；完整性检查用）。
  final Set<AgentStateSection> touchedSections = {};

  /// 以 `op=noChange` 声明无变化的栏目 → 理由（空理由不计入 touched）。
  final Map<AgentStateSection, String> declaredUnchanged = {};

  /// 本轮编辑失败的栏目（锚点未命中 / 不唯一 / 校验不过）；
  /// 修复反馈只重发这些栏目的当前全文。
  final Set<AgentStateSection> failedSections = {};

  String sectionText(AgentStateSection section) => switch (section) {
    AgentStateSection.worldState => worldState,
    AgentStateSection.memorySummary => memorySummary,
  };

  String sectionBaseText(AgentStateSection section) => switch (section) {
    AgentStateSection.worldState => baseWorldState,
    AgentStateSection.memorySummary => baseMemorySummary,
  };

  void _setSection(AgentStateSection section, String value) {
    switch (section) {
      case AgentStateSection.worldState:
        worldState = value;
      case AgentStateSection.memorySummary:
        memorySummary = value;
    }
  }

  // ---------------------------------------------------------------------------
  // 快照渲染（读取工具结果；时间属于正文，快照不含时间块）
  // ---------------------------------------------------------------------------

  /// 渲染**单个栏目**的当前快照块（该栏目读取工具的返回；也是模型复制
  /// `before` 锚点的唯一来源）。**不含时间**——时间在正文 `## 当前时间`
  /// 小节里，上一轮时间经用户消息的【上轮时间】前置提供。
  ///
  /// 只渲染被请求的那一栏：读取工具按栏目拆分后，上下文里不该出现模型没有
  /// 请求的其它栏目（省 token，也让「锚点来自哪一栏」的对应关系唯一）。
  String renderSection(AgentStateSection section) => _renderSections(
    roundIndex: roundIndex,
    sections: {section: sectionText(section)},
    language: language,
  );

  /// 渲染 [sections] 中列出的栏目（顺序按 [AgentStateSection] 声明顺序稳定）。
  static String _renderSections({
    required int roundIndex,
    required Map<AgentStateSection, String> sections,
    required PromptLanguage language,
  }) {
    final buf = StringBuffer();
    buf.writeln('<<<NARRCHAT_STATE round=$roundIndex>>>');
    buf.writeln(
      language.isEnglish
          ? 'This is the app-side state of truth (just read back). The '
                '`before` anchor must be copied verbatim from this block; '
                '**do not** output this block again in the reply (it is input, '
                'not an output format).'
          : '这是应用侧状态真值（刚读取回来的）。`before` 锚点必须从本块'
                '逐字复制；**禁止**把本块重复输出到回复里（它是输入，不是输出格式）。',
    );
    for (final s in AgentStateSection.values) {
      if (!sections.containsKey(s)) continue;
      final text = sections[s] ?? '';
      if (text.trim().isEmpty) {
        buf.writeln('<${s.tag} empty="true"></${s.tag}>');
        continue;
      }
      buf.writeln('<${s.tag}>');
      buf.writeln(text.trim());
      buf.writeln('</${s.tag}>');
    }
    buf.write('<<<END_NARRCHAT_STATE>>>');
    return buf.toString();
  }

  // ---------------------------------------------------------------------------
  // 编辑应用
  // ---------------------------------------------------------------------------

  /// 应用一组锚定式编辑（按数组顺序逐条应用；每条锚点在**应用时刻**的
  /// 当前文本中唯一匹配，先插入的内容可被后续编辑引用；事务化：
  /// 任一失败则整体不提交，并把该栏目登记为失败栏目）。
  StateLineResult applyEdits(
    AgentStateSection section,
    List<AgentLineEdit> edits,
  ) {
    final label = section.modelLabel(language);
    if (edits.isEmpty) {
      return _fail(
        section,
        language.isEnglish
            ? '$label: edits must not be empty.'
            : '$label：edits 不能为空。',
      );
    }
    if (edits.every((e) => e.op == 'noChange')) {
      if (section == AgentStateSection.memorySummary) {
        return _fail(
          section,
          language.isEnglish
              ? '$label must add this round\'s entry each round and cannot '
                    'declare noChange; use op=append to append '
                    '`$kMemoryEntryFormat` (round = $roundIndex).'
              : '$label每轮必须补充本轮条目，不能声明 noChange；'
                    '请用 op=append 追加 `$kMemoryEntryFormat`'
                    '（{轮次} = $roundIndex）。',
        );
      }
      final reason = edits
          .map((e) => e.reason.trim())
          .firstWhere((r) => r.isNotEmpty, orElse: () => '');
      if (reason.isEmpty) {
        return _fail(
          section,
          language.isEnglish
              ? '$label: op=noChange requires a reason (one sentence '
                    'explaining why this section truly did not change this '
                    'round). If the plot changed this section, use op=set / '
                    'op=append instead.'
              : '$label：op=noChange 必须给出 reason（一句话说明为何本轮'
                    '确实无变化）。若本轮剧情涉及该栏目内容变化，请改用 '
                    'op=set / op=append 更新对应行。',
        );
      }
      touchedSections.add(section);
      declaredUnchanged[section] = reason;
      return StateLineResult(
        applied: true,
        message: language.isEnglish
            ? '$label: no change this round (${_clip(reason, 40)})'
            : '$label：本轮无变化（${_clip(reason, 40)}）',
        detail: language.isEnglish
            ? '$label: recorded no change this round (reason=$reason). '
                  'If a later frame needs to modify this section, copy the '
                  'anchor from the state snapshot block as usual.'
            : '$label：已记录本轮无变化（reason=$reason）。'
                  '如后续帧需要修改该栏目，锚点仍从状态快照块复制。',
      );
    }
    final lines = <String>[...sectionText(section).split('\n')];
    try {
      for (final edit in edits) {
        _applyOne(section, lines, edit);
      }
    } on StateEditException catch (e) {
      return _fail(
        section,
        language.isEnglish ? '$label: ${e.message}' : '$label：${e.message}',
      );
    }
    final result = _join(lines);
    if (section == AgentStateSection.memorySummary) {
      final count = memoryEntryCount(result, roundIndex);
      if (count == 0) {
        return _fail(
          section,
          language.isEnglish
              ? '$label must contain this round\'s entry (round $roundIndex) '
                    'after the change; format: `$kMemoryEntryFormat`. Use '
                    'op=append to append an entry (it is appended to the end '
                    'of the section).'
              : '$label变更后必须包含本轮（第 $roundIndex 轮）条目，'
                    '格式：`$kMemoryEntryFormat`；'
                    '追加条目请用 op=append（自动追加到栏目末尾）。',
        );
      }
      if (count > 1) {
        return _fail(
          section,
          language.isEnglish
              ? '$label contains $count entries for this round (round '
                    '$roundIndex): **exactly one** is required. Delete the '
                    'extra entries (op=delete with duplicate lines) or merge '
                    'them into one line with op=set; do not append again.'
              : '$label中本轮（第 $roundIndex 轮）条目出现 $count 条：'
                    '每轮**恰好一条**。请删除多余条目（op=delete 锚定重复行），'
                    '或用 op=set 把它们合并为一行；不要再次 op=append。',
        );
      }
    }
    _setSection(section, result);
    touchedSections.add(section);
    declaredUnchanged.remove(section);
    failedSections.remove(section);
    return StateLineResult(
      applied: true,
      message: language.isEnglish
          ? '$label updated (${edits.length} edits)'
          : '$label已更新（${edits.length} 条编辑）',
      // 回传该栏目当前全文：同轮后续帧的锚点必须打在**已改过**的文本上，
      // 否则会出现「锚点未命中 → 修复 → reset 兜底」的无谓循环。
      detail: language.isEnglish
          ? '$label updated (${edits.length} edits). Current full text (copy '
                'anchors verbatim from here):\n'
                '<${section.tag}>\n${_clipForModel(result)}\n</${section.tag}>'
          : '$label已更新（${edits.length} 条编辑）。'
                '当前全文（后续锚点请从这里逐字复制）：\n'
                '<${section.tag}>\n${_clipForModel(result)}\n</${section.tag}>',
    );
  }

  StateLineResult _fail(AgentStateSection section, String message) {
    failedSections.add(section);
    // 失败时回传该栏目**当前全文**：把「重新逐字复制锚点」的成本降到零
    // （否则模型要跨几千 token 的正文去回忆原文，必然再错一次）。
    final current = sectionText(section);
    final label = section.modelLabel(language);
    return StateLineResult(
      applied: false,
      message: message,
      detail: language.isEnglish
          ? '$message\nCurrent full text of $label (copy the before anchor '
                'verbatim from here; if it still cannot be located, use '
                'op=reset to rewrite the whole section):\n'
                '<${section.tag}>\n${_clipForModel(current)}\n</${section.tag}>'
          : '$message\n$label当前全文（请从这里逐字复制 before 锚点；'
                '仍无法定位时改用 op=reset 整栏目重写）：\n'
                '<${section.tag}>\n${_clipForModel(current)}\n</${section.tag}>',
    );
  }

  /// 回传模型时的长度上限保护（异常巨大的栏目不该整块灌进上下文）。
  String _clipForModel(String text, {int maxLines = 400}) {
    if (text.trim().isEmpty) {
      return language.isEnglish ? '(empty)' : '（空）';
    }
    final lines = text.split('\n');
    if (lines.length <= maxLines) return text;
    return language.isEnglish
        ? '${lines.take(maxLines).join('\n')}\n… (${lines.length} lines in '
              'total, truncated; use op=append or a smaller anchor)'
        : '${lines.take(maxLines).join('\n')}\n…（共 ${lines.length} 行，'
              '已截断；请改用 op=append 或更小的锚点粒度）';
  }

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max)}…';

  // ---------------------------------------------------------------------------
  // 内部：单条锚定编辑（字节级保留）
  // ---------------------------------------------------------------------------

  void _applyOne(
    AgentStateSection section,
    List<String> lines,
    AgentLineEdit edit,
  ) {
    switch (edit.op) {
      case 'reset':
        if (edit.newLine.trim().isEmpty) {
          throw StateEditException(
            language.isEnglish
                ? 'reset: newLine must not be empty'
                : 'reset 的 newLine 不能为空',
          );
        }
        lines
          ..clear()
          ..addAll(edit.newLine.split('\n'));
      case 'noChange':
        break;
      case 'append':
        if (edit.newLine.trim().isEmpty) {
          throw StateEditException(
            language.isEnglish
                ? 'append: newLine must not be empty'
                : 'append 的 newLine 不能为空',
          );
        }
        _appendLines(lines, edit.newLine);
      case 'set':
        final m = _findAnchor(section, lines, edit.before);
        lines.removeRange(m.start, m.end);
        lines.insertAll(m.start, edit.newLine.split('\n'));
      case 'insertAfter':
        final m = _findAnchor(section, lines, edit.before);
        lines.insertAll(m.end, edit.newLine.split('\n'));
      case 'delete':
        final m = _findAnchor(section, lines, edit.before);
        lines.removeRange(m.start, m.end);
      default:
        throw StateEditException(
          language.isEnglish
              ? 'Unknown op: ${edit.op} (available: append / set / insertAfter '
                    '/ delete / noChange / reset).'
              : '未知 op：${edit.op}（可用 append / set / insertAfter / delete / '
                    'noChange / reset）。',
        );
    }
  }

  /// 锚点查找：`before`（可含 `\n`，即连续多行）在 [lines] 中的**唯一**匹配。
  ///
  /// 三级放宽（都要求唯一命中）：
  /// 1. 整行逐字（仅行尾空白宽容）；
  /// 2. 归一化整行（折叠空白 + 全半角标点统一 + 列表前导符统一）；
  /// 3. 归一化**行内子串**（单行锚点命中某行的一部分 → 视为命中该行）。
  /// 命中层级越靠后越宽松，但一律拒绝多命中（歧义时报出命中行原文）。
  _AnchorMatch _findAnchor(
    AgentStateSection section,
    List<String> lines,
    String before,
  ) {
    if (before.trim().isEmpty) {
      throw StateEditException(
        language.isEnglish
            ? 'before must not be empty: copy the line(s) to change verbatim '
                  'from the state snapshot block (the output of that section\'s '
                  'reader).'
            : 'before 不能为空：请从状态快照块（对应栏目读取工具的输出）中'
                  '逐字复制要修改的行。',
      );
    }
    final anchor = [for (final l in before.split('\n')) l.trimRight()];
    final exact = <int>[];
    final loose = <int>[];
    for (var i = 0; i <= lines.length - anchor.length; i++) {
      if (_linesMatch(lines, i, anchor, _rawLine)) {
        exact.add(i);
      } else if (_linesMatch(lines, i, anchor, _normalizeLine)) {
        loose.add(i);
      }
    }
    final wholeLine = exact.isNotEmpty ? exact : loose;
    if (wholeLine.isNotEmpty) {
      if (wholeLine.length > 1) throw _ambiguous(section, lines, wholeLine);
      return (start: wholeLine.single, end: wholeLine.single + anchor.length);
    }
    // 行内子串（仅单行锚点）：模型常只抄半句，允许命中其所在整行。
    if (anchor.length == 1) {
      final needle = _normalizeLine(anchor.single);
      if (needle.isNotEmpty) {
        final hits = <int>[];
        for (var i = 0; i < lines.length; i++) {
          if (_normalizeLine(lines[i]).contains(needle)) hits.add(i);
        }
        if (hits.length == 1) {
          return (start: hits.single, end: hits.single + 1);
        }
        if (hits.length > 1) throw _ambiguous(section, lines, hits);
      }
    }
    throw StateEditException(
      language.isEnglish
          ? 'No line matches before (tried exact / whitespace and '
                'full-width normalization / in-line substring matching). Copy '
                'the line(s) to change **verbatim** from the state snapshot '
                'block (watch list markers and punctuation); the section '
                'currently has ${_addressableLineCount(lines)} lines.'
          : '未找到与 before 匹配的行（已尝试逐字 / 空白与全半角归一 / '
                '行内子串三级匹配）。'
                '请从状态快照块**逐字复制**要修改的行（注意列表前导符与标点）；'
                '当前栏目共 ${_addressableLineCount(lines)} 行。',
    );
  }

  StateEditException _ambiguous(
    AgentStateSection section,
    List<String> lines,
    List<int> hits,
  ) {
    final detail = hits
        .map(
          (i) => language.isEnglish
              ? '  line ${i + 1}: ${lines[i].trim()}'
              : '  第 ${i + 1} 行：${lines[i].trim()}',
        )
        .join('\n');
    return StateEditException(
      language.isEnglish
          ? 'before is not unique: matched lines '
                '${hits.map((i) => i + 1).join(', ')} '
                '(currently ${_addressableLineCount(lines)} lines).\n'
                '$detail\nUse the **complete original text** of one of those '
                'lines as before, or include consecutive lines in before '
                '(joined by \\n) to remove the ambiguity.'
          : 'before 不唯一：匹配到第 ${hits.map((i) => i + 1).join('、')} 行'
                '（当前 ${_addressableLineCount(lines)} 行）。\n$detail\n'
                '请改用其中某一行的**完整原文**作为 before，或把连续多行一起'
                '写入 before（用 \\n 连接）以消除歧义。',
    );
  }

  /// 可寻址行数：忽略「结尾换行」产生的尾部空行。
  static int _addressableLineCount(List<String> lines) {
    var count = lines.length;
    if (count > 0 && lines.last.isEmpty) count--;
    return count;
  }

  static bool _linesMatch(
    List<String> lines,
    int start,
    List<String> anchor,
    String Function(String) map,
  ) {
    for (var k = 0; k < anchor.length; k++) {
      if (map(lines[start + k]) != map(anchor[k])) return false;
    }
    return true;
  }

  static String _rawLine(String line) => line.trimRight().replaceAll('\r', '');

  /// 归一化：折叠空白 + 全半角标点统一 + 列表前导符统一（仅用于比较）。
  static String _normalizeLine(String line) {
    final s = _foldPunctuation(line.trim().replaceAll(RegExp(r'\s+'), ' '));
    if (s.length > 1 &&
        (s.startsWith('- ') || s.startsWith('* ') || s.startsWith('+ '))) {
      return '- ${s.substring(2)}';
    }
    return s;
  }

  static const Map<String, String> _punctFolds = {
    '：': ':',
    '，': ',',
    '；': ';',
    '！': '!',
    '？': '?',
    '（': '(',
    '）': ')',
    '【': '[',
    '】': ']',
    '“': '"',
    '”': '"',
    '‘': "'",
    '’': "'",
    '—': '-',
    '–': '-',
    '－': '-',
    '　': ' ',
    '、': ',',
    '｜': '|',
  };

  static String _foldPunctuation(String s) {
    var out = s;
    _punctFolds.forEach((from, to) {
      out = out.replaceAll(from, to);
    });
    return out;
  }

  /// append 语义：移除结尾空行占位后追加（保证追加发生在真实末行之后）。
  static void _appendLines(List<String> lines, String newLine) {
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    lines.addAll(newLine.split('\n'));
  }

  static String _join(List<String> lines) => lines.join('\n');
}

/// 锚定定位失败（携带回传模型的错误消息）。
class StateEditException implements Exception {
  final String message;
  const StateEditException(this.message);
}

/// 本轮落库用的状态快照（**按栏拼装**，单一构造点是
/// `RoundProvider._mergedSnapshot`）：
/// - 世界状态 / 记忆总结 = 工作副本（工具维护的事实）；
/// - 角色状态 = 正文解析（`## 角色状态` 小节，随正文携带；这里只是模型本轮
///   写出的**增量**，合并 / 全量落库由 `RoundProvider` 在生成结束后完成）；
/// - 当前时间 = 正文解析（缺失时沿用工作副本的上一轮时间）。
///
/// `aiNarrative` / `recommendedAction` 由调用方另行从正文解析。
class RoundSnapshot {
  final String worldState;
  final String characterState;
  final String memorySummary;
  final String currentTime;

  const RoundSnapshot({
    required this.worldState,
    required this.characterState,
    required this.memorySummary,
    required this.currentTime,
  });
}
