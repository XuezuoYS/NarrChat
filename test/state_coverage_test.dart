import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/models/round.dart';
import 'package:narrchat/services/agent/state/agent_state_working_copy.dart';
import 'package:narrchat/services/agent/state/state_coverage.dart';

/// `inspectState` 缺口判定单元测试：两类缺口的触发与放行条件。
///
/// 判定只看应用侧工作副本的事实（编辑过 / 声明过 / 栏目是否逐字节没动），
/// 是「要不要继续维护」的唯一依据，故逐条锁死。
/// 角色状态与当前时间属于**正文**，不参与缺口判定。
void main() {
  const lastRound = Round(
    id: 1,
    bookUuid: 'b1',
    roundIndex: 1,
    worldState: '- 地点：青云宗\n- 天气：晴',
    memorySummary: '- 第1轮｜日期：第一天 午时｜初入宗门',
    currentTime: '第一天 午时',
  );

  AgentStateWorkingCopy copy() => AgentStateWorkingCopy(
        roundIndex: 2,
        lastRound: lastRound,
      );

  /// 把某栏目改成真正不同于基座的一行。
  void editSection(
    AgentStateWorkingCopy c,
    AgentStateSection section,
    String before,
    String newLine,
  ) {
    final r = c.applyEdits(section, [
      AgentLineEdit(op: 'set', before: before, newLine: newLine),
    ]);
    expect(r.applied, isTrue, reason: r.message);
  }

  List<StateGapKind> kinds(List<StateGap> gaps) => [for (final g in gaps) g.kind];

  Set<AgentStateSection> sectionsOf(
    List<StateGap> gaps,
    StateGapKind kind,
  ) =>
      {for (final g in gaps) if (g.kind == kind) g.section};

  test('刚开播的工作副本：两栏目全部未触及（时间不参与判定）', () {
    final gaps = inspectState(copy: copy());
    expect(kinds(gaps), [
      StateGapKind.sectionUntouched,
      StateGapKind.sectionUntouched,
    ]);
    expect(
      sectionsOf(gaps, StateGapKind.sectionUntouched),
      AgentStateSection.values.toSet(),
    );
    // 面向模型：**简明中文**（不加语言标记）；面向用户：短提示。
    final first = gaps.first;
    expect(first.modelText, startsWith('「<worldState>」'));
    expect(first.modelText, contains('「<worldState>」栏目本轮既没编辑、也没声明无变化'));
    for (final marker in const ['【中】', '[EN]']) {
      expect(first.modelText, isNot(contains(marker)), reason: marker);
    }
    expect(first.uiText, '世界状态本轮未更新');
    expect(gaps.last.uiText, '记忆总结本轮未更新');
    for (final gap in gaps) {
      expect(gap.modelText, isNot(contains('【中】')), reason: gap.uiText);
      expect(gap.modelText, isNot(contains('[EN]')), reason: gap.uiText);
    }
  });

  test('全部补齐（世界实际编辑 + 历史追加）→ 无缺口；时间不触发缺口', () {
    final c = copy();
    editSection(c, AgentStateSection.worldState, '- 天气：晴', '- 天气：雨');
    c.applyEdits(AgentStateSection.memorySummary, [
      const AgentLineEdit(
        op: 'append',
        newLine: '- 第2轮｜日期：第一天 申时｜林远赴主峰',
      ),
    ]);
    // 时间来自正文（工作副本字段直接由正文解析写入），不参与缺口判定。
    c.currentTime = '第一天 申时';
    expect(inspectState(copy: c), isEmpty);
  });

  test('op=noChange + reason 是合法路径（不再被判为无效编辑）', () {
    final c = copy();
    expect(
      c
          .applyEdits(AgentStateSection.worldState, [
            const AgentLineEdit(op: 'noChange', reason: '本轮未涉及世界设定'),
          ])
          .applied,
      isTrue,
    );
    final gaps = inspectState(copy: c);
    expect(kinds(gaps), [StateGapKind.sectionUntouched]);
    // 声明过的世界状态不再被点名；只剩历史未处理。
    expect(
      sectionsOf(gaps, StateGapKind.sectionUntouched),
      {AgentStateSection.memorySummary},
    );
  });

  test('编辑过但整栏逐字节回到原值 → sectionUnchanged（记忆栏除外）', () {
    final c = copy();
    // set 回原值：视为无效编辑。
    editSection(c, AgentStateSection.worldState, '- 天气：晴', '- 天气：晴');
    final gaps = inspectState(copy: c);
    expect(
      sectionsOf(gaps, StateGapKind.sectionUnchanged),
      {AgentStateSection.worldState},
    );
    final unchangedText = gaps.firstWhere(
      (g) => g.kind == StateGapKind.sectionUnchanged,
    ).modelText;
    expect(unchangedText, contains('逐字节相同'));
    expect(unchangedText, contains('「<worldState>」栏目与上一轮逐字节相同'));
    expect(unchangedText, isNot(contains('【中】')));
    expect(unchangedText, isNot(contains('[EN]')));

    // 记忆栏目不参与 unchanged 判定：本轮条目缺失已被 applyEdits 硬拒，
    // 「改了又改回原值」在它那里根本不可能提交成功（故此处只登记为未触及）。
    final m = copy();
    m.applyEdits(AgentStateSection.memorySummary, [
      const AgentLineEdit(
        op: 'set',
        before: '- 第1轮｜日期：第一天 午时｜初入宗门',
        newLine: '- 第1轮｜日期：第一天 午时｜初入宗门',
      ),
    ]);
    expect(
      sectionsOf(
        inspectState(copy: m),
        StateGapKind.sectionUnchanged,
      ),
      isEmpty,
    );
  });

  test('时间属于正文：时间推进与否都不产生缺口', () {
    final c = copy();
    editSection(c, AgentStateSection.worldState, '- 天气：晴', '- 天气：雨');
    c.applyEdits(AgentStateSection.memorySummary, [
      const AgentLineEdit(
        op: 'append',
        newLine: '- 第2轮｜日期：第一天 午时｜林远登主峰',
      ),
    ]);
    // 时间未动（沿用上一轮）→ 不判缺口；推进后同样不判。
    expect(inspectState(copy: c), isEmpty);
    c.currentTime = '第一天 申时';
    expect(inspectState(copy: c), isEmpty);
  });

  test('档位范围：只判定传入的栏目（缺省 = 两个工具栏目）', () {
    final c = copy();
    // 只传世界状态：历史未处理也不报。
    final worldOnly = inspectState(
      copy: c,
      sections: const [AgentStateSection.worldState],
    );
    expect(kinds(worldOnly), [StateGapKind.sectionUntouched]);
    expect(worldOnly.single.section, AgentStateSection.worldState);

    // 世界声明无变化 + 历史补齐 → 无缺口。
    c.applyEdits(AgentStateSection.worldState, [
      const AgentLineEdit(op: 'noChange', reason: '本轮未改变世界设定'),
    ]);
    c.applyEdits(AgentStateSection.memorySummary, [
      const AgentLineEdit(
        op: 'append',
        newLine: '- 第2轮｜日期：第一天 申时｜林远赴主峰',
      ),
    ]);
    expect(
      inspectState(
        copy: c,
        sections: const [
          AgentStateSection.worldState,
          AgentStateSection.memorySummary,
        ],
      ),
      isEmpty,
    );
  });

  test('缺口指令点名对应编辑工具（拆分后按栏目）', () {
    final gaps = inspectState(copy: copy());
    final bySection = {
      for (final g in gaps) g.section: g.modelText,
    };
    expect(
      bySection[AgentStateSection.worldState],
      contains('narrchat_editWorldState'),
    );
    expect(
      bySection[AgentStateSection.memorySummary],
      contains('narrchat_editHistory'),
    );
    // 角色工具（Lv.2 遗留）已删除：缺口指令里不会再出现它。
    for (final text in bySection.values) {
      expect(text, isNot(contains('narrchat_editCharacterState')));
      expect(text, isNot(contains('narrchat_editSection')));
    }
  });
}
