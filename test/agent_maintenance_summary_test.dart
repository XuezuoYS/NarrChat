import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/services/agent/maintenance_summary.dart';
import 'package:narrchat/services/character_state_merge.dart';

/// 维护完成提示后缀的纯逻辑测试：
/// 记忆区间（替换 / 新增 / 删除）、世界行数（+/-）、角色名单与总文案。
void main() {
  const String baseSix =
      '- 1 | t1 | a\n'
      '- 2 | t2 | b\n'
      '- 3 | t3 | c\n'
      '- 4 | t4 | d\n'
      '- 5 | t5 | e\n'
      '- 6 | t6 | f';

  group('记忆条目差量', () {
    test('合并 1-5 + 追加 7：替换区间与新增轮各算一条', () {
      const finalText =
          '- 1 - 5 | t1 ~ t5 | a到e\n'
          '- 6 | t6 | f\n'
          '- 7 | t7 | g';
      final summary = summarizeMemoryChange(
        baseText: baseSix,
        finalText: finalText,
      );
      expect(summary.replaced.map((r) => r.label), ['1-5']);
      expect(summary.added.map((r) => r.label), ['7']);
      expect(summary.removed, isEmpty);
      expect(summary.changeCount, 2);
      expect(summary.text, '记忆条目：更新 2 条（替换 1-5 轮，新增 7 轮）');
    });

    test('只追加本轮条目', () {
      final summary = summarizeMemoryChange(
        baseText: '- 1 | t1 | a',
        finalText: '- 1 | t1 | a\n- 2 | t2 | b',
      );
      expect(summary.replaced, isEmpty);
      expect(summary.added.map((r) => r.label), ['2']);
      expect(summary.removed, isEmpty);
      expect(summary.text, '记忆条目：更新 1 条（新增 2 轮）');
    });

    test('改写既有单轮条目 → 替换该轮', () {
      final summary = summarizeMemoryChange(
        baseText: '- 1 | t1 | a\n- 2 | t2 | b',
        finalText: '- 1 | t1 | a\n- 2 | t2 | 改',
      );
      expect(summary.replaced.map((r) => r.label), ['2']);
      expect(summary.added, isEmpty);
      expect(summary.removed, isEmpty);
      expect(summary.text, '记忆条目：更新 1 条（替换 2 轮）');
    });

    test('删除两条独立条目：按条目各算一条', () {
      final summary = summarizeMemoryChange(
        baseText: '- 1 | t | a\n- 2 | t | b\n- 3 | t | c',
        finalText: '- 1 | t | a',
      );
      expect(summary.removed.map((r) => r.label), ['2', '3']);
      expect(summary.changeCount, 2);
      expect(summary.text, '记忆条目：更新 2 条（删除 2、3 轮）');
    });

    test('删除一条合并条目：区间算一条', () {
      final summary = summarizeMemoryChange(
        baseText: '- 1 - 3 | t1 ~ t3 | 这段事',
        finalText: '',
      );
      expect(summary.removed.map((r) => r.label), ['1-3']);
      expect(summary.changeCount, 1);
      expect(summary.text, '记忆条目：更新 1 条（删除 1-3 轮）');
    });

    test('完全没有变化', () {
      final summary = summarizeMemoryChange(
        baseText: baseSix,
        finalText: baseSix,
      );
      expect(summary.changeCount, 0);
      expect(summary.text, '记忆条目：无变化');
    });

    test('未命中条目格式的杂行忽略，不影响正常条目', () {
      final summary = summarizeMemoryChange(
        baseText: '备注：旧\n- 1 | t | a',
        finalText: '备注：新\n- 1 | t | a\n- 2 | t | b',
      );
      expect(summary.added.map((r) => r.label), ['2']);
      expect(summary.changeCount, 1);
    });

    test('区间文案：单轮与多轮', () {
      expect(const RoundRange(7, 7).label, '7');
      expect(const RoundRange(8, 12).label, '8-12');
    });
  });

  group('世界状态行数', () {
    test('纯新增', () {
      final stats = countLineChanges(before: '', after: '- a\n- b');
      expect(stats.added, 2);
      expect(stats.removed, 0);
      expect(stats.text, '世界状态：新增 2 行');
    });

    test('改一行 = 新增 1 + 删除 1', () {
      final stats = countLineChanges(before: '- a\n- b', after: '- a\n- c');
      expect(stats.added, 1);
      expect(stats.removed, 1);
      expect(stats.text, '世界状态：新增 1 行、删除 1 行');
    });

    test('纯删除', () {
      final stats = countLineChanges(before: '- a\n- b', after: '- a');
      expect(stats.added, 0);
      expect(stats.removed, 1);
      expect(stats.text, '世界状态：删除 1 行');
    });

    test('空行与行尾空白不计入', () {
      final stats = countLineChanges(
        before: '- a\n\n- b  ',
        after: '- a\n- b\n\n',
      );
      expect(stats.added, 0);
      expect(stats.removed, 0);
      expect(stats.text, '世界状态：无变化');
    });
  });

  group('完整后缀', () {
    test('记忆 / 世界 / 角色三段齐全', () {
      final summary = buildMaintenanceSummary(
        baseWorldState: '- 地点：山门',
        worldState: '- 地点：后山',
        baseMemorySummary: '- 1 | 第一天 | 出发',
        memorySummary: '- 1 | 第一天 | 出发\n- 2 | 第二天 | 抵达',
        characterMerge: const CharacterStateMergeResult(
          text: '',
          changedNames: ['李四'],
          addedNames: ['张三'],
          deletedNames: ['赵浩'],
        ),
      );
      expect(
        summary.detailText,
        '记忆条目：更新 1 条（新增 2 轮） · 世界状态：新增 1 行、删除 1 行 · '
        '角色：变更 李四；新增 张三；删除 赵浩',
      );
    });

    test('全量重写开启（characterMerge 为 null）→ 没有角色段', () {
      final summary = buildMaintenanceSummary(
        baseWorldState: '- a',
        worldState: '- a',
        baseMemorySummary: '- 1 | t | a',
        memorySummary: '- 1 | t | a',
        characterMerge: null,
      );
      expect(summary.detailText, '记忆条目：无变化 · 世界状态：无变化');
      expect(summary.detailText, isNot(contains('角色')));
    });

    test('全无变化时三段都保留', () {
      final summary = buildMaintenanceSummary(
        baseWorldState: '- a',
        worldState: '- a',
        baseMemorySummary: '- 1 | t | a',
        memorySummary: '- 1 | t | a',
        characterMerge: const CharacterStateMergeResult(text: ''),
      );
      expect(summary.detailText, '记忆条目：无变化 · 世界状态：无变化 · 角色：无变化');
    });

    test('角色只有新增时省略其它类别', () {
      final summary = buildMaintenanceSummary(
        baseWorldState: '',
        worldState: '- a',
        baseMemorySummary: '',
        memorySummary: '- 1 | t | a',
        characterMerge: const CharacterStateMergeResult(
          text: '',
          addedNames: ['顾青'],
        ),
      );
      expect(summary.detailText, contains('角色：新增 顾青'));
      expect(summary.detailText, isNot(contains('变更')));
      expect(summary.detailText, isNot(contains('删除')));
    });
  });
}
