/// Agent 第二步维护成功后的「完成详情」纯逻辑。
///
/// 只负责把「上一轮状态 → 本轮实际落库状态」的差量翻译成灰字后缀：
/// - **记忆条目**：按轮次区间统计替换 / 新增 / 删除；
/// - **世界状态**：按行 diff 统计新增 / 删除行数（忽略空行）；
/// - **角色状态**：「每轮全量重写角色状态栏」关闭时取
///   [CharacterStateMergeResult] 的变更 / 新增 / 删除名单。
///
/// 产出只用于内存态提示（`状态维护已完成 · …`），不落库、不参与云同步。
library;

import '../../utils/memory_entry_format.dart';
import '../character_state_merge.dart';

/// 记忆条目的轮次区间（单轮时 [start] == [end]）。
class RoundRange {
  /// 区间首轮 / 末轮（含两端）。
  final int start;
  final int end;

  const RoundRange(this.start, this.end);

  /// 徽标文案：单轮 `17`，区间 `8-12`。
  String get label => start == end ? '$start' : '$start-$end';
}

/// 记忆条目的变更摘要（替换 / 新增 / 删除的轮次区间）。
class MemoryChangeSummary {
  /// 被替换的轮次区间（合并条目 / 改写既有条目）。
  final List<RoundRange> replaced;

  /// 新增的轮次区间（通常是本轮追加的那一条）。
  final List<RoundRange> added;

  /// 被删除的轮次区间（上一轮有、本轮完全没覆盖）。
  final List<RoundRange> removed;

  const MemoryChangeSummary({
    this.replaced = const [],
    this.added = const [],
    this.removed = const [],
  });

  /// 变更条目数：每个区间算 1 条（合并条目替换多轮也只算 1 条）。
  int get changeCount => replaced.length + added.length + removed.length;

  /// 面向用户的文案（`记忆条目：…`）。
  String get text {
    if (changeCount == 0) return '记忆条目：无变化';
    final parts = <String>[
      if (replaced.isNotEmpty) '替换 ${_rangeLabels(replaced)} 轮',
      if (added.isNotEmpty) '新增 ${_rangeLabels(added)} 轮',
      if (removed.isNotEmpty) '删除 ${_rangeLabels(removed)} 轮',
    ];
    return '记忆条目：更新 $changeCount 条（${parts.join('，')}）';
  }
}

/// 世界状态的行数变化。
class LineChangeStats {
  /// 新增行数。
  final int added;

  /// 删除行数。
  final int removed;

  const LineChangeStats({required this.added, required this.removed});

  /// 面向用户的文案（`世界状态：…`）。
  String get text {
    if (added == 0 && removed == 0) return '世界状态：无变化';
    final parts = <String>[
      if (added > 0) '新增 $added 行',
      if (removed > 0) '删除 $removed 行',
    ];
    return '世界状态：${parts.join('、')}';
  }
}

/// 一轮维护成功的完整详情（灰字后缀）。
class MaintenanceSummary {
  final MemoryChangeSummary memory;
  final LineChangeStats world;

  /// 角色状态变更名单；null = 全量重写开启，不统计、不展示。
  final CharacterStateMergeResult? characters;

  const MaintenanceSummary({
    required this.memory,
    required this.world,
    this.characters,
  });

  /// 灰字后缀：`记忆条目… · 世界状态… [· 角色…]`。
  String get detailText => [
    memory.text,
    world.text,
    if (characters != null) _characterText(characters!),
  ].join(' · ');
}

/// 组装一轮维护成功的详情。
///
/// [baseWorldState] / [baseMemorySummary] 取上一轮落库值，
/// [worldState] / [memorySummary] 取本轮**实际落库值**；
/// [characterMerge] 为全量重写开启时的 null（角色不统计）。
MaintenanceSummary buildMaintenanceSummary({
  required String baseWorldState,
  required String worldState,
  required String baseMemorySummary,
  required String memorySummary,
  CharacterStateMergeResult? characterMerge,
}) => MaintenanceSummary(
  memory: summarizeMemoryChange(
    baseText: baseMemorySummary,
    finalText: memorySummary,
  ),
  world: countLineChanges(before: baseWorldState, after: worldState),
  characters: characterMerge,
);

/// 记忆栏「上一轮 → 本轮」的差量。
///
/// 只统计能解析成标准条目（新 / 旧 / 合并区间）的行；未命中的杂行忽略。
MemoryChangeSummary summarizeMemoryChange({
  required String baseText,
  required String finalText,
}) {
  final baseLines = <int, String>{};
  final baseEntries = <_MemoryLine>[];
  for (final line in _parseMemoryLines(baseText)) {
    baseEntries.add(line);
    for (var round = line.entry.round; round <= line.entry.roundMax; round++) {
      baseLines[round] = line.text;
    }
  }
  final finalLines = _parseMemoryLines(finalText);
  final finalCovered = <int>{};
  for (final line in finalLines) {
    for (var round = line.entry.round; round <= line.entry.roundMax; round++) {
      finalCovered.add(round);
    }
  }

  // 同一个轮次只按本轮**首次出现**的那条目判定，避免重复行重复计数。
  final handled = <int>{};
  final replaced = <RoundRange>[];
  final added = <RoundRange>[];
  for (final line in finalLines) {
    final existing = <int>[];
    final fresh = <int>[];
    for (var round = line.entry.round; round <= line.entry.roundMax; round++) {
      if (!handled.add(round)) continue;
      if (baseLines.containsKey(round)) {
        existing.add(round);
      } else {
        fresh.add(round);
      }
    }
    if (existing.isEmpty && fresh.isEmpty) continue;
    added.addAll(_contiguousRanges(fresh));
    replaced.addAll(
      _contiguousRanges([
        for (final round in existing)
          if (baseLines[round] != line.text) round,
      ]),
    );
  }

  // 上一轮有、本轮完全没覆盖的轮次 → 删除；按上一轮条目分组，
  // 一个条目（含合并条目）算一条删除变更。
  final removed = <RoundRange>[];
  final removedRounds = <int>{};
  for (final line in baseEntries) {
    final missing = <int>[];
    for (var round = line.entry.round; round <= line.entry.roundMax; round++) {
      if (!finalCovered.contains(round) && removedRounds.add(round)) {
        missing.add(round);
      }
    }
    removed.addAll(_contiguousRanges(missing));
  }

  return MemoryChangeSummary(
    replaced: List.unmodifiable(replaced),
    added: List.unmodifiable(added),
    removed: List.unmodifiable(removed),
  );
}

/// 世界状态「上一轮 → 本轮」的行数变化（忽略空行）。
LineChangeStats countLineChanges({
  required String before,
  required String after,
}) {
  final oldLines = _contentLines(before);
  final newLines = _contentLines(after);
  final common = _commonLineCount(oldLines, newLines);
  return LineChangeStats(
    added: newLines.length - common,
    removed: oldLines.length - common,
  );
}

/// 一条可解析的记忆条目 + 它所在的原始行（比较用，已去首尾空白）。
class _MemoryLine {
  const _MemoryLine(this.entry, this.text);

  final MemoryEntry entry;
  final String text;
}

List<_MemoryLine> _parseMemoryLines(String text) {
  final result = <_MemoryLine>[];
  for (final line in text.split('\n')) {
    final entry = parseMemoryEntryLine(line);
    if (entry != null) result.add(_MemoryLine(entry, line.trim()));
  }
  return result;
}

/// 把轮次列表按「连续」聚成区间（升序；单轮也是区间）。
List<RoundRange> _contiguousRanges(List<int> rounds) {
  if (rounds.isEmpty) return const [];
  final sorted = [...rounds]..sort();
  final ranges = <RoundRange>[];
  var start = sorted.first;
  var end = start;
  for (var i = 1; i < sorted.length; i++) {
    final round = sorted[i];
    if (round == end + 1) {
      end = round;
      continue;
    }
    ranges.add(RoundRange(start, end));
    start = round;
    end = round;
  }
  ranges.add(RoundRange(start, end));
  return ranges;
}

String _rangeLabels(List<RoundRange> ranges) =>
    ranges.map((range) => range.label).join('、');

/// 角色名单段：`角色：变更 A、B；新增 C；删除 D`（空类别省略）。
String _characterText(CharacterStateMergeResult merge) {
  final parts = <String>[
    if (merge.changedNames.isNotEmpty) '变更 ${merge.changedNames.join('、')}',
    if (merge.addedNames.isNotEmpty) '新增 ${merge.addedNames.join('、')}',
    if (merge.deletedNames.isNotEmpty) '删除 ${merge.deletedNames.join('、')}',
  ];
  return parts.isEmpty ? '角色：无变化' : '角色：${parts.join('；')}';
}

/// 参与行数统计的内容行：去掉空行与行尾空白。
List<String> _contentLines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trimRight(),
];

/// 两行序列的公共子序列长度；过大时退回多重集交集（只求数量）。
int _commonLineCount(List<String> oldLines, List<String> newLines) {
  if (oldLines.isEmpty || newLines.isEmpty) return 0;
  // 正常状态栏只有几十行，O(n*m) 足够；异常巨大的栏目退回多重集，
  // 结果只差“移动行”的判定，不会卡住界面。
  if (oldLines.length * newLines.length > 400000) {
    final counts = <String, int>{};
    for (final line in oldLines) {
      counts[line] = (counts[line] ?? 0) + 1;
    }
    var common = 0;
    for (final line in newLines) {
      final left = counts[line] ?? 0;
      if (left <= 0) continue;
      counts[line] = left - 1;
      common++;
    }
    return common;
  }
  var prev = List<int>.filled(newLines.length + 1, 0);
  var curr = List<int>.filled(newLines.length + 1, 0);
  for (var i = 1; i <= oldLines.length; i++) {
    curr[0] = 0;
    for (var j = 1; j <= newLines.length; j++) {
      curr[j] = oldLines[i - 1] == newLines[j - 1]
          ? prev[j - 1] + 1
          : (prev[j] >= curr[j - 1] ? prev[j] : curr[j - 1]);
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[newLines.length];
}
