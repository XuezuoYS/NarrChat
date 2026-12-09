import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/models/book.dart';
import 'package:narrchat/models/role_category.dart';
import 'package:narrchat/models/round.dart';
import 'package:narrchat/providers/prompt_settings_provider.dart';
import 'package:narrchat/providers/round_provider.dart';
import 'package:narrchat/services/character_state_merge.dart';

import 'helpers/fakes.dart';

/// 角色状态**落库策略**的往返测试（Chat 模式）：
/// - 默认：模型只回增量，应用按名字合并进上一轮；
/// - 全量：模型回全量，应用原样落库（空块保留上一轮）；
/// - 两种形态的系统提示词 / 本轮提醒同步切换。
void main() {
  /// 紧凑写法：顺便验证合并后规范成空行格式。
  const baseState =
      '# 主角\n## 林远\n- 气血：80\n\n'
      '# 女主角\n## 苏浅浅\n- 心情：平静';

  const book = Book(
    uuid: 'b1',
    title: '测试书',
    historyRounds: 2,
    roleCategories: [
      RoleCategory(name: '主角', format: '- 气血：'),
      RoleCategory(name: '女主角', format: '- 心情：'),
    ],
  );

  String chatResponse({String characterState = ''}) =>
      '## 剧情演绎\n第二章正文\n\n'
      '## 推荐行动\n继续\n\n'
      '## 当前时间\n第二天 辰时\n\n'
      '## 世界状态\n\n'
      '## 角色状态\n$characterState\n\n'
      '## 记忆总结\n- 2 | 第二天 辰时 | 继续';

  /// 模型模仿历史参考块的形态：不写 `## 角色状态`，只在末尾追加
  /// `<characterState>`（当前 bug 的触发形态）。
  String taggedChatResponse() =>
      '## 剧情演绎\n第二章正文\n\n'
      '## 推荐行动\n继续\n\n'
      '## 当前时间\n第二天 辰时\n\n'
      '## 世界状态\n\n'
      '<characterState round="1">\n# 主角\n## 林远\n- 气血：70\n'
      '</characterState>\n\n'
      '## 记忆总结\n- 2 | 第二天 辰时 | 继续';

  Future<({RoundProvider provider, RecordingAiService ai})> build({
    bool full = false,
    String baseCharacterState = baseState,
  }) async {
    final stack = await TestStack.create();
    addTearDown(stack.dispose);
    await stack.seedBook(uuid: 'b1', title: '测试书');
    final first = await stack.seedRound(
      'b1',
      roundIndex: 1,
      userInput: '第一章',
      aiNarrative: '第一章正文',
    );
    await stack.repos.rounds.updateContent(
      bookUuid: 'b1',
      generationUuid: first.uuid,
      fields: {'character_state': baseCharacterState},
    );
    final ai = RecordingAiService(content: chatResponse());
    final provider = RoundProvider(
      rounds: stack.repos.rounds,
      books: stack.repos.books,
      aiService: ai,
      aiSettingsProvider: ChatCompatibleSettings(),
      promptSettings: PromptSettingsProvider(
        initialFullCharacterStateRewrite: full,
      ),
      retryDelay: Duration.zero,
    );
    await provider.loadRounds('b1');
    return (provider: provider, ai: ai);
  }

  Round roundOf(RoundProvider provider, int roundIndex) =>
      provider.rounds.firstWhere((r) => r.roundIndex == roundIndex);

  List<Map<String, dynamic>> messagesOf(Map<String, dynamic> body) =>
      (body['messages'] as List).cast<Map<String, dynamic>>();

  test('默认模式：增量按名字合并，未出场角色保留；提示词用增量形态', () async {
    final built = await build();
    built.ai.content = chatResponse(characterState: '# 主角\n## 林远\n- 气血：70');

    expect(
      await built.provider.sendRound(userInput: '第二章', book: book),
      isTrue,
    );
    final round = roundOf(built.provider, 2);
    expect(round.characterState, '''
# 主角

## 林远

- 气血：70

# 女主角

## 苏浅浅

- 心情：平静''');

    final messages = messagesOf(built.ai.bodies.single);
    final system = '${messages.first['content']}';
    expect(system, contains('只写**本轮出场**的角色'));
    expect(system, contains('<<< Delete. >>>'));
    expect(system, isNot(contains('未登场（本轮未出现）')));
    // 默认模式：历史里的完整状态改成 `<characterState>` 参考块（不再是成品格式）。
    final historyAssistant = messages.firstWhere(
      (m) => m['role'] == 'assistant',
    );
    final historyContent = '${historyAssistant['content']}';
    expect(historyContent, contains('<characterState round="1">'));
    expect(historyContent, contains('# 主角\n## 林远\n- 气血：80'));
    expect(historyContent, isNot(contains('## 角色状态')));
    final user = '${messages.last['content']}';
    expect(user, contains('只写本轮出场（或需要删除）的角色'));
    expect(user, isNot(contains('按全量重写处理')));
  });

  test('默认模式：AI 模仿 `<characterState>` 参考块也能合并上屏', () async {
    final built = await build();
    built.ai.content = taggedChatResponse();

    expect(
      await built.provider.sendRound(userInput: '第二章', book: book),
      isTrue,
    );
    final round = roundOf(built.provider, 2);
    // 增量照常按名字合并：出场角色更新，未出场角色保留。
    expect(round.characterState, '''
# 主角

## 林远

- 气血：70

# 女主角

## 苏浅浅

- 心情：平静''');
    expect(round.characterState, isNot(contains('<characterState')));
    // 标签块不能污染相邻区块（曾经会被并进 `## 当前时间`）。
    expect(round.currentTime, '第二天 辰时');
    expect(round.worldState, isEmpty);
    expect(round.memorySummary, '- 2 | 第二天 辰时 | 继续');
  });

  test('默认模式：多个标签块按出现顺序拼接，后写的同名角色生效', () async {
    final built = await build();
    built.ai.content =
        '## 剧情演绎\n第二章正文\n\n'
        '## 推荐行动\n继续\n\n'
        '## 当前时间\n第二天 辰时\n\n'
        '<characterState round="1">\n# 主角\n## 林远\n- 气血：70\n'
        '</characterState>\n\n'
        '<characterState round="2">\n# 主角\n## 林远\n- 气血：65\n'
        '</characterState>\n\n'
        '## 记忆总结\n- 2 | 第二天 辰时 | 继续';

    expect(
      await built.provider.sendRound(userInput: '第二章', book: book),
      isTrue,
    );
    final round = roundOf(built.provider, 2);
    expect(round.characterState, contains('- 气血：65'));
    expect(round.characterState, isNot(contains('- 气血：70')));
    expect(round.characterState, contains('林远'));
  });

  test('默认模式：删除标记移除角色，并收起空类别', () async {
    final built = await build();
    built.ai.content = chatResponse(
      characterState: '# 女主角\n## 苏浅浅\n<<< Delete. >>>',
    );

    expect(
      await built.provider.sendRound(userInput: '第二章', book: book),
      isTrue,
    );
    expect(
      roundOf(built.provider, 2).characterState,
      '# 主角\n\n## 林远\n\n- 气血：80',
    );
  });

  test('全量模式：原样落库（不做合并），提示词与提醒切到全量', () async {
    final built = await build(full: true);
    built.ai.content = chatResponse(characterState: '# 主角\n## 林远\n- 气血：70');

    expect(
      await built.provider.sendRound(userInput: '第二章', book: book),
      isTrue,
    );
    final round = roundOf(built.provider, 2);
    expect(round.characterState, '# 主角\n## 林远\n- 气血：70');
    expect(round.characterState, isNot(contains('苏浅浅')));

    final messages = messagesOf(built.ai.bodies.single);
    final system = '${messages.first['content']}';
    expect(system, contains('未登场（本轮未出现）'));
    expect(system, contains('全量重写'));
    expect(system, isNot(contains(CharacterStateMerge.deleteMarker)));
    // 全量模式：历史回归 `## 角色状态` 成品格式（不再用参考块）。
    final historyAssistant = messages.firstWhere(
      (m) => m['role'] == 'assistant',
    );
    final historyContent = '${historyAssistant['content']}';
    expect(historyContent, contains('## 角色状态\n```markdown\n# 主角'));
    expect(historyContent, isNot(contains('<characterState')));
    final user = '${messages.last['content']}';
    expect(user, contains('按全量重写处理'));
  });

  test('全量模式：空角色状态块保留上一轮，不整栏清空', () async {
    final built = await build(full: true);
    built.ai.content = chatResponse(characterState: '');

    expect(
      await built.provider.sendRound(userInput: '第二章', book: book),
      isTrue,
    );
    expect(roundOf(built.provider, 2).characterState, baseState);
  });
}
