import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/services/ai_response_parser.dart';
import 'package:narrchat/services/prompt_v3_sections.dart';

/// 完整 6 字段的解析结果（供 serialize 多组用例复用）。
const _fullParsed = ParsedAiResponse(
  aiNarrative: '主角踏入山门。',
  worldState: '晴天。',
  characterState: '疲惫。',
  memorySummary: '- 第1轮｜日期：第三天 午时｜已入山门',
  currentTime: '第三天 午时',
  recommendedAction: '继续前进。',
);

void main() {
  group('AiResponseParser 正常解析', () {
    test('完整 6 区块正常解析', () {
      const raw = '''
## 剧情演绎
主角踏入山门。

## 世界状态
晴天。

## 角色状态
疲惫。

## 记忆总结
已入山门。

## 当前时间
第三天 午时

## 推荐行动
继续前进。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '主角踏入山门。');
      expect(result.worldState, '晴天。');
      expect(result.characterState, '疲惫。');
      expect(result.memorySummary, '已入山门。');
      expect(result.currentTime, '第三天 午时');
      expect(result.recommendedAction, '继续前进。');
    });

    test('标题容错：无空格、层级不严、前后空白', () {
      const raw = '''
##剧情演绎
正文一

### 当前时间
中午

# 推荐行动
行动一
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '正文一');
      expect(result.currentTime, '中午');
      expect(result.recommendedAction, '行动一');
    });

    test('空输入返回空结果', () {
      final result = AiResponseParser.parse('');
      expect(result.isEmpty, isTrue);
      expect(result.aiNarrative, isEmpty);
    });

    test('只含空白输入返回空结果', () {
      final result = AiResponseParser.parse('  \n \t ');
      expect(result.isEmpty, isTrue);
    });
  });

  group('AiResponseParser 剧情演绎缺失兜底', () {
    test('无剧情演绎但有「正文」标题区块时，正文区块作为正文', () {
      const raw = '''
## 正文
主角直接开始行动的描写，这是正文内容。

## 当前时间
中午

## 推荐行动
继续。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '主角直接开始行动的描写，这是正文内容。');
      expect(result.currentTime, '中午');
      expect(result.recommendedAction, '继续。');
    });

    test('「正文」标题变体（无空格）同样识别', () {
      const raw = '''
##正文
无空格标题的正文内容。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '无空格标题的正文内容。');
    });

    test('整个响应只有「正文」区块时全部作为正文', () {
      const raw = '''
## 正文
全部内容都是正文。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '全部内容都是正文。');
    });

    test('无剧情演绎、无「正文」标题但有开头无标题内容时，开头内容作为正文', () {
      const raw = '''
主角在无标题情况下直接开始生成正文内容。

## 当前时间
午后
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '主角在无标题情况下直接开始生成正文内容。');
      expect(result.currentTime, '午后');
    });

    test('整个响应完全没有标题时，全部内容作为正文', () {
      const raw = '''
主角完全放弃格式，直接生成剧情正文的第一段。
第二段也继续。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, contains('第一段'));
      expect(result.aiNarrative, contains('第二段'));
    });

    test('无剧情演绎、有「正文」区块且有开头无标题内容时，正文区块优先', () {
      const raw = '''
开头无标题的杂散文字。

## 正文
正文区块的优先内容。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '正文区块的优先内容。');
    });

    test('「正文」标题在多个位置出现时内容累积（保留区块间空行）', () {
      const raw = '''
## 正文
第一段正文。

## 正文
第二段正文。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '第一段正文。\n\n第二段正文。');
    });

    test('有剧情演绎时，正文区块与开头无标题内容不覆盖剧情演绎', () {
      const raw = '''
开头杂散文字。

## 剧情演绎
真正的剧情正文。

## 正文
不应被采用的正文区块。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '真正的剧情正文。');
    });

    test('剧情演绎区块即使出现在正文区块之后仍优先', () {
      const raw = '''
## 正文
正文区块内容。

## 剧情演绎
剧情演绎内容。
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '剧情演绎内容。');
    });
  });

  group('AiResponseParser 角色状态围栏契约', () {
    test('带 ```markdown 围栏的角色状态：提取时剥离围栏', () {
      const raw = '''
## 剧情演绎
主角踏入山门。

## 角色状态
```markdown
# 主角
## 张三
- 体力：100
```
''';
      final result = AiResponseParser.parse(raw);
      expect(result.characterState, '# 主角\n## 张三\n- 体力：100');
    });

    test('不带围栏的角色状态：与带围栏形态等效（兼容）', () {
      const raw = '''
## 角色状态
# 主角
## 张三
- 体力：100
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 张三\n- 体力：100',
      );
    });

    test('裸围栏（```）同样剥离；围栏内角色名标题不被当成区块', () {
      const raw = '''
## 剧情演绎
正文。

## 角色状态
```
## 张三
- 体力：100
```

## 记忆总结
- 第1轮｜日期：第一天｜入门
''';
      final result = AiResponseParser.parse(raw);
      expect(result.characterState, '## 张三\n- 体力：100');
      expect(result.memorySummary, '- 第1轮｜日期：第一天｜入门');
    });

    test('只有单侧围栏（未闭合）时原样保留，不做剥离', () {
      const raw = '''
## 角色状态
```markdown
# 主角
- 体力：100
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '```markdown\n# 主角\n- 体力：100',
      );
    });

    test('反解析按契约补回围栏（serialize / serializeAgentBodyWithCharacter）', () {
      const parsed = ParsedAiResponse(
        aiNarrative: '正文。',
        characterState: '# 主角\n## 张三\n- 体力：100',
        worldState: '晴天。',
      );
      expect(
        AiResponseParser.serialize(parsed),
        contains('## 角色状态\n```markdown\n# 主角\n## 张三\n- 体力：100\n```'),
      );
      // Agent Lv.1 的正文形态：角色状态仍在正文里，世界 / 记忆不在。
      final agentBody = AiResponseParser.serializeAgentBodyWithCharacter(parsed);
      expect(
        agentBody,
        contains('## 角色状态\n```markdown\n# 主角\n## 张三\n- 体力：100\n```'),
      );
      expect(agentBody, isNot(contains('## 世界状态')));
      expect(agentBody, isNot(contains('## 记忆总结')));
      expect(agentBody, isNot(contains('晴天。')));
      // 空角色状态不补围栏，保持空区块形态。
      expect(
        AiResponseParser.serialize(const ParsedAiResponse(aiNarrative: '正文。')),
        contains('## 角色状态\n\n## 记忆总结'),
      );
    });

    test('围栏形态 round-trip：解析 → 反解析 → 解析不变', () {
      const raw = '''
## 角色状态
```markdown
# 主角
## 张三
- 体力：100
```
''';
      final once = AiResponseParser.parse(raw);
      final twice =
          AiResponseParser.parse(AiResponseParser.serialize(once));
      expect(twice.characterState, once.characterState);
    });

    test('stripOptionalFence / fenceCharacterState 直接调用（单一真源）', () {
      expect(AiResponseParser.stripOptionalFence('```\nA\n```'), 'A');
      expect(AiResponseParser.stripOptionalFence('```md\nA\n```'), 'A');
      expect(AiResponseParser.stripOptionalFence('A'), 'A');
      expect(AiResponseParser.fenceCharacterState('A'), '```markdown\nA\n```');
      expect(AiResponseParser.fenceCharacterState('  '), isEmpty);
      expect(
        AiResponseParser.fenceCharacterState('```markdown\nA\n```'),
        '```markdown\nA\n```',
      );
    });
  });

  group('AiResponseParser 角色状态标签宽容解析（默认模式模仿参考块）', () {
    test('只写 <characterState> 标签块：取块内容，且不污染其它区块', () {
      const raw = '''
## 剧情演绎
正文一。

## 推荐行动
继续前进。

## 当前时间
第三天 午时

<characterState round="2">
# 主角

## 林远

- 气血：70
</characterState>

## 世界状态
晴天。

## 记忆总结
- 第2轮｜日期：第三天 午时｜继续
''';
      final result = AiResponseParser.parse(raw);
      expect(result.characterState, '# 主角\n\n## 林远\n\n- 气血：70');
      expect(result.currentTime, '第三天 午时');
      expect(result.worldState, '晴天。');
      expect(result.memorySummary, '- 第2轮｜日期：第三天 午时｜继续');
      expect(result.aiNarrative, '正文一。');
      expect(result.recommendedAction, '继续前进。');
    });

    test('标题在前 + 标签块：剥掉两处标记，正文不残留标签', () {
      const raw = '''
## 角色状态
<characterState round="2">
# 主角
## 林远
- 气血：70
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('标签在前 + `#角色状态`（同一行相邻、无空格）：剥掉标题与标签', () {
      const raw = '''
<characterState> #角色状态
# 主角
## 林远
- 气血：70
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('`## 角色状态 <characterState>`（双 #、同一行）：兼容', () {
      const raw = '''
## 角色状态 <characterState>
# 主角
## 林远
- 气血：70
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('`#角色状态 <characterState>`（标题在前、同一行、无空格）：兼容', () {
      const raw = '''
#角色状态 <characterState>
# 主角
## 林远
- 气血：70
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('标签块内套围栏：围栏与标签一起剥掉', () {
      const raw = '''
## 角色状态
<characterState round="2">
```markdown
# 主角
## 林远
- 气血：70
```
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('标签块被区块围栏包住：同样剥干净', () {
      const raw = '''
## 角色状态
```markdown
<characterState round="2">
# 主角
## 林远
- 气血：70
</characterState>
```
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('标签未闭合：取到下一个已知区块标题之前', () {
      const raw = '''
## 当前时间
第三天 午时

<characterState round="2">
# 主角
## 林远
- 气血：70

## 记忆总结
- 第2轮｜日期：第三天 午时｜继续
''';
      final result = AiResponseParser.parse(raw);
      expect(result.characterState, '# 主角\n## 林远\n- 气血：70');
      expect(result.currentTime, '第三天 午时');
      expect(result.memorySummary, '- 第2轮｜日期：第三天 午时｜继续');
    });

    test('空标签（empty="true"）：角色状态为空，标签不污染其它区块', () {
      const raw = '''
## 当前时间
第三天 午时

<characterState round="1" empty="true"></characterState>

## 记忆总结
- 第1轮｜日期：第三天 午时｜入门
''';
      final result = AiResponseParser.parse(raw);
      expect(result.characterState, isEmpty);
      expect(result.currentTime, '第三天 午时');
      expect(result.memorySummary, '- 第1轮｜日期：第三天 午时｜入门');
    });

    test('标签属性 / 大小写 / 自闭合容错', () {
      const raw = '''
## 剧情演绎
正文一。

<CHARACTERSTATE ROUND="2">
# 主角
## 林远
- 气血：70
</characterState>

<characterState />

## 当前时间
第三天 午时
''';
      final result = AiResponseParser.parse(raw);
      expect(result.characterState, '# 主角\n## 林远\n- 气血：70');
      expect(result.aiNarrative, '正文一。');
      expect(result.currentTime, '第三天 午时');
    });

    test('`## 角色状态` 与标签块同时有结构：以区块为准', () {
      const raw = '''
## 角色状态
# 主角
## 林远
- 气血：70

<characterState round="1">
# 主角
## 林远
- 气血：80
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('区块只剩说明文字（或无角色条目）时回退到标签块', () {
      const raw = '''
## 角色状态
# 主角

<characterState round="1">
# 主角
## 林远
- 气血：70
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('区块只剩说明文字（无角色结构）时回退到标签块', () {
      const raw = '''
## 角色状态
（本轮无新增角色）

<characterState round="1">
# 主角
## 林远
- 气血：70
</characterState>
''';
      expect(
        AiResponseParser.parse(raw).characterState,
        '# 主角\n## 林远\n- 气血：70',
      );
    });

    test('整份回复被标签包住：只去标签，不把正文误当角色状态吞掉', () {
      const raw = '''
<characterState>
## 剧情演绎
正文一。

## 当前时间
第三天 午时
</characterState>
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '正文一。');
      expect(result.currentTime, '第三天 午时');
      expect(result.characterState, isEmpty);
    });

    test('无标题整段正文被标签包住：正文保留，不误当角色状态', () {
      const raw = '''
<characterState>
主角踏入山门。
</characterState>
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, '主角踏入山门。');
      expect(result.characterState, isEmpty);
    });

    test('行内提到的标签原样保留；独占一行的关闭标签剔除', () {
      const raw = '''
## 剧情演绎
模型会输出 <characterState> 和 </characterState>。

## 角色状态
# 主角
## 林远
- 气血：70
</characterState>
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, contains('和 </characterState>'));
      expect(result.characterState, '# 主角\n## 林远\n- 气血：70');
    });

    test('正文里内联提到标签：原样保留，不触发吞并', () {
      const raw = '''
## 剧情演绎
模型会输出 <characterState> 这个标签。

## 当前时间
第三天 午时
''';
      final result = AiResponseParser.parse(raw);
      expect(result.aiNarrative, contains('<characterState>'));
      expect(result.currentTime, '第三天 午时');
    });

    test('历史消息里的参考块剥掉旧数据残留标签（不嵌套、不传染）', () {
      const dirty =
          '<characterState round="2">\n# 主角\n## 林远\n- 气血：70\n'
          '</characterState>';
      expect(
        AiResponseParser.characterStateReferenceBlock(dirty, roundIndex: 3),
        '<characterState round="3">\n# 主角\n## 林远\n- 气血：70\n'
        '</characterState>',
      );
      expect(
        AiResponseParser.fenceCharacterState(dirty),
        '```markdown\n# 主角\n## 林远\n- 气血：70\n```',
      );
    });
  });

  group('AiResponseParser serialize 反解析', () {
    test('完整 6 字段反解析为原生 6 标题格式（顺序与 v2 契约一致）', () {
      expect(
        AiResponseParser.serialize(_fullParsed),
        '## 剧情演绎\n主角踏入山门。\n\n'
        '## 推荐行动\n继续前进。\n\n'
        '## 当前时间\n第三天 午时\n\n'
        '## 世界状态\n晴天。\n\n'
        '## 角色状态\n```markdown\n疲惫。\n```\n\n'
        '## 记忆总结\n- 第1轮｜日期：第三天 午时｜已入山门',
      );
    });

    test('反解析区块顺序与 PromptV3Sections.sectionOrder 一致', () {
      final raw = AiResponseParser.serialize(_fullParsed);
      final headings = RegExp(r'^## (.+)$', multiLine: true)
          .allMatches(raw)
          .map((m) => m.group(1)!)
          .toList();
      expect(headings, PromptV3Sections.sectionOrder);
    });

    test('空字段输出对应的空 `## 标题` 区块，6 区块齐全', () {
      const parsed = ParsedAiResponse(aiNarrative: '只有正文。');
      expect(
        AiResponseParser.serialize(parsed),
        '## 剧情演绎\n只有正文。\n\n'
        '## 推荐行动\n\n'
        '## 当前时间\n\n'
        '## 世界状态\n\n'
        '## 角色状态\n\n'
        '## 记忆总结',
      );
    });

    test('空 ParsedAiResponse 反解析为 6 个空标题区块，可再解析为空结果', () {
      final raw = AiResponseParser.serialize(const ParsedAiResponse());
      expect(
        raw,
        '## 剧情演绎\n\n## 推荐行动\n\n## 当前时间\n\n'
        '## 世界状态\n\n## 角色状态\n\n## 记忆总结',
      );
      expect(AiResponseParser.parse(raw).isEmpty, isTrue);
    });

    test('完整字段 round-trip：反解析后再解析得到相同字段', () {
      final reparsed =
          AiResponseParser.parse(AiResponseParser.serialize(_fullParsed));
      expect(reparsed.aiNarrative, _fullParsed.aiNarrative);
      expect(reparsed.worldState, _fullParsed.worldState);
      expect(reparsed.characterState, _fullParsed.characterState);
      expect(reparsed.memorySummary, _fullParsed.memorySummary);
      expect(reparsed.currentTime, _fullParsed.currentTime);
      expect(reparsed.recommendedAction, _fullParsed.recommendedAction);
    });

    test('角色状态含二级标题（角色名）时 round-trip 原样保留', () {
      const parsed = ParsedAiResponse(
        aiNarrative: '正文。',
        characterState: '# 主角\n## 张三\n- 体力：100',
      );
      final reparsed =
          AiResponseParser.parse(AiResponseParser.serialize(parsed));
      expect(reparsed.aiNarrative, '正文。');
      expect(reparsed.characterState, '# 主角\n## 张三\n- 体力：100');
      expect(reparsed.recommendedAction, isEmpty);
    });
  });

  group('角色状态参考块（默认模式的历史输入形态）', () {
    const parsed = ParsedAiResponse(
      aiNarrative: '正文。',
      worldState: '晴天。',
      currentTime: '第三天 午时',
      characterState: '# 主角\n## 张三\n- 体力：100',
      memorySummary: '- 第1轮｜日期：第三天 午时｜已入山门',
      recommendedAction: '继续。',
    );

    test('Chat：去掉 `## 角色状态`，末尾追加 `<characterState round="2">`', () {
      final raw = AiResponseParser.serialize(
        parsed,
        characterStateAsReference: true,
        roundIndex: 2,
      );
      expect(raw, isNot(contains('## 角色状态')));
      expect(raw, contains('## 世界状态\n晴天。'));
      expect(raw, contains('## 记忆总结\n- 第1轮'));
      expect(
        raw,
        endsWith(
          '<characterState round="2">\n# 主角\n## 张三\n- 体力：100\n'
          '</characterState>',
        ),
      );
    });

    test('Agent：3 区块 + 参考块，世界 / 记忆不出现', () {
      final raw = AiResponseParser.serializeAgentBodyWithCharacter(
        parsed,
        characterStateAsReference: true,
        roundIndex: 2,
      );
      expect(raw, isNot(contains('## 世界状态')));
      expect(raw, isNot(contains('## 记忆总结')));
      expect(raw, isNot(contains('## 角色状态')));
      expect(
        raw,
        contains(
          '<characterState round="2">\n# 主角\n## 张三\n- 体力：100\n'
          '</characterState>',
        ),
      );
    });

    test('空角色状态：`empty="true"`（round 属性保留）', () {
      final raw = AiResponseParser.serialize(
        const ParsedAiResponse(aiNarrative: '正文。'),
        characterStateAsReference: true,
        roundIndex: 1,
      );
      expect(
        raw,
        contains('<characterState round="1" empty="true"></characterState>'),
      );
    });

    test('参考块内不带围栏：围栏被剥离、内容原样落在标签内', () {
      final raw = AiResponseParser.characterStateReferenceBlock(
        '```markdown\n# 主角\n## 张三\n- 体力：100\n```',
        roundIndex: 3,
      );
      expect(raw, startsWith('<characterState round="3">\n# 主角'));
      expect(raw, isNot(contains('```')));
    });
  });
}
