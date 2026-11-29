import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:narrchat/models/agent_mode_level.dart';
import 'package:narrchat/models/book.dart';
import 'package:narrchat/models/role_category.dart';
import 'package:narrchat/models/round_send_intent.dart';
import 'package:narrchat/providers/prompt_settings_provider.dart';
import 'package:narrchat/providers/round_provider.dart';
import 'package:narrchat/services/ai_service.dart';

import 'helpers/fakes.dart';

/// Agent 档位（实验性功能）**开启** + Chat 兼容协议：
/// Lv.1 两步执行器在 Chat 通道运行（调研 → 正文 → 维护）——回合转为合法的
/// Chat messages（assistant 携带 tool_calls、工具结果以 role:tool 回传），
/// 无 instructions / previous_response_id / tool_choice；工具集 = 世界 + 历史
/// 两读两写 + 联网两件；思考强度全帧沿用用户设置。
void main() {
  const book = Book(
    uuid: 'b1',
    title: '测试书',
    category: '玄幻',
    baseSetting: '北域修仙世界。',
    historyRounds: 2,
    roleCategories: [RoleCategory(name: '主角', format: '- 气血：')],
  );

  http.Response sse(List<String> lines) => http.Response.bytes(
        utf8.encode(lines.join('\n')),
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );

  String line(Map<String, dynamic> json) => 'data: ${jsonEncode(json)}';

  /// Chat 流式消息：正文增量（可选）+ 若干工具调用（可选）。
  List<String> chatFrame({
    String content = '',
    List<({String id, String name, Map<String, dynamic> args})> tools =
        const [],
  }) {
    final lines = <String>[];
    if (content.isNotEmpty) {
      lines.add(line({
        'choices': [
          {'delta': {'role': 'assistant', 'content': content}},
        ],
      }));
    }
    for (var i = 0; i < tools.length; i++) {
      final tool = tools[i];
      lines.add(line({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': i,
                  'id': tool.id,
                  'type': 'function',
                  'function': {'name': tool.name, 'arguments': ''},
                },
              ],
            },
          },
        ],
      }));
      lines.add(line({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': i,
                  'function': {'arguments': jsonEncode(tool.args)},
                },
              ],
            },
          },
        ],
      }));
    }
    lines.add(line({
      'choices': [
        {'delta': {}, 'finish_reason': tools.isEmpty ? 'stop' : 'tool_calls'},
      ],
    }));
    lines.add(
      line({
        'usage': {'prompt_tokens': 1, 'completion_tokens': 1},
      }),
    );
    lines.add('data: [DONE]');
    lines.add('');
    return lines;
  }

  /// Lv.1 历史编辑器调用（一句话追加本轮条目）。
  ({String id, String name, Map<String, dynamic> args}) editHistory(
    String id,
    String newLine,
  ) =>
      (
        id: id,
        name: 'narrchat_editHistory',
        args: {
          'edits': [
            {'op': 'append', 'newLine': newLine},
          ],
        },
      );

  /// Lv.1 世界状态编辑器调用（追加一行实际变化）。
  ({String id, String name, Map<String, dynamic> args}) editWorld(
    String id,
    String newLine,
  ) =>
      (
        id: id,
        name: 'narrchat_editWorldState',
        args: {
          'edits': [
            {'op': 'append', 'newLine': newLine},
          ],
        },
      );

  /// Lv.1 历史读取器调用（调研阶段只读一次）。
  ({String id, String name, Map<String, dynamic> args}) readHistory(String id) =>
      (id: id, name: 'narrchat_readHistory', args: {'round': 1});

  /// Lv.1 世界状态读取器调用（与历史同一回合各读一次）。
  ({String id, String name, Map<String, dynamic> args}) readWorld(String id) =>
      (id: id, name: 'narrchat_readWorldState', args: {'round': 1});

  List<Map<String, dynamic>> toolSchemas(Map<String, dynamic> body) =>
      ((body['tools'] as List).cast<Map<String, dynamic>>())
          .map((t) => (t['function'] as Map).cast<String, dynamic>())
          .toList();

  test('Agent Lv.1 开 + Chat 协议：调研/正文/维护三回合（世界 + 历史工具，角色取自正文）', () async {
    final stack = await TestStack.create();
    addTearDown(stack.dispose);
    await stack.seedBook(uuid: 'b1', title: '测试书');
    final bodies = <Map<String, dynamic>>[];
    final ai = AiService(
      client: MockClient((request) async {
        expect(request.url.path, '/chat/completions');
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        final idx = bodies.length;
        if (idx == 1) {
          // 调研回合：同一回合读世界 + 读历史（全只读 → 调研结束）。
          return sse(
            chatFrame(tools: [readWorld('call_w'), readHistory('call_r')]),
          );
        }
        if (idx == 2) {
          // 正文回合：4 区块（世界 / 记忆随工具维护；正文只带角色状态）。
          // 角色状态按新契约带 ```markdown 围栏（提取时剥离，落库为纯文本）。
          return sse(
            chatFrame(
              content: '## 剧情演绎\n殿前风冷。\n\n## 推荐行动\n递上名帖\n\n'
                  '## 当前时间\n第二天 辰时\n\n'
                  '## 角色状态\n```markdown\n## 林远\n- 气血：60\n```',
            ),
          );
        }
        // 维护回合：正文完成后单独请求，同一次响应里更新世界状态 + 补记忆条目。
        return sse(
          chatFrame(
            tools: [
              editWorld('call_w9', '- 地点：青云宗主殿'),
              editHistory('call_9', '- 第1轮｜日期：第二天 辰时｜殿前递帖'),
            ],
          ),
        );
      }),
    );
    final provider = RoundProvider(
      rounds: stack.repos.rounds,
      books: stack.repos.books,
      aiService: ai,
      aiSettingsProvider: ChatCompatibleSettings(),
      // Lv.1：世界 + 历史工具 + 联网。
      experimentalSettings: AgentModeSettings(level: AgentModeLevel.lv1),
      retryDelay: Duration.zero,
    );
    await provider.loadRounds('b1');

    expect(await provider.sendRound(userInput: '走向主殿', book: book), isTrue);
    // 合规一轮 = 恰好 3 回合：调研 → 正文 → 维护（维护每轮必发）。
    expect(bodies, hasLength(3), reason: 'Lv.1 合规一轮 3 回合');
    expect(
      bodies.every((b) => !b.containsKey('tool_choice')),
      isTrue,
      reason: 'Agent 回合一律不发 tool_choice',
    );

    // Chat 线路形态：messages + 嵌套 function schema，无 instructions / input。
    expect(bodies.first.containsKey('messages'), isTrue);
    expect(bodies.first.containsKey('instructions'), isFalse);
    final tools = toolSchemas(bodies.first);
    expect(
      tools.map((t) => t['name']).toList(),
      [
        'narrchat_readWorldState',
        'narrchat_readHistory',
        'narrchat_editWorldState',
        'narrchat_editHistory',
        'narrchat_webSearch',
        'narrchat_webFetchPage',
      ],
      reason: 'Lv.1 工具集 = 世界 + 历史两读两写 + 联网两件（顺序稳定）',
    );
    expect((bodies.first['tools'] as List).first.containsKey('name'), isFalse,
        reason: 'Chat 线路为嵌套 function 形态');
    // 三回合共用同一 system / tools 前缀（服务商上下文缓存依赖此）。
    for (final b in bodies.skip(1)) {
      expect(jsonEncode(b['tools']), jsonEncode(bodies.first['tools']));
    }
    final system =
        (bodies.first['messages'] as List).first as Map<String, dynamic>;
    expect(system['role'], 'system');
    expect('${system['content']}', contains('仅输出 4 个二级标题'));
    expect('${system['content']}', contains('narrchat_readHistory'));
    expect('${system['content']}', contains('narrchat_readWorldState'));

    // 调研回合的工具调用在 Chat 通道转为合法会话：assistant 携带 tool_calls、
    // 工具结果以 `role: tool` 回传（出现在正文回合的 messages 里）。
    final storyMessages =
        (bodies[1]['messages'] as List).cast<Map<String, dynamic>>();
    final assistantCalls = [
      for (final m in storyMessages)
        if (m['role'] == 'assistant' && m['tool_calls'] != null)
          ...(m['tool_calls'] as List).cast<Map<String, dynamic>>(),
    ];
    expect(assistantCalls, hasLength(2), reason: '同一次响应里两个读取器');
    expect(
      assistantCalls.map((c) => c['id']),
      containsAll(['call_w', 'call_r']),
    );
    final toolMsgs = storyMessages
        .where((m) => m['role'] == 'tool')
        .cast<Map<String, dynamic>>()
        .toList();
    expect(toolMsgs, hasLength(2));
    expect(
      (toolMsgs.first['content'] as String?) ?? '',
      contains('NARRCHAT_STATE'),
    );
    // 维护回合是独立请求，且带维护指令。
    final maintenanceMessages =
        (bodies[2]['messages'] as List).cast<Map<String, dynamic>>();
    expect(
      '${maintenanceMessages.last['content']}',
      startsWith('[State-maintenance turn]'),
    );

    // 落库：世界 / 记忆来自工具落地；角色 / 时间来自正文文本。
    final round = (await stack.repos.rounds.loadChain('b1'))
        .rounds
        .firstWhere((r) => r.roundIndex == 1);
    expect(round.aiNarrative, contains('殿前风冷'));
    expect(round.aiNarrative, isNot(contains('本轮大纲')));
    expect(round.worldState, '- 地点：青云宗主殿');
    // 围栏在提取时已剥离：落库内容是纯文本（面板/编辑器不再看到围栏）。
    expect(round.characterState, '## 林远\n\n- 气血：60');
    expect(round.currentTime, '第二天 辰时');
    expect(round.memorySummary, '- 第1轮｜日期：第二天 辰时｜殿前递帖');
    expect(provider.agentWarnings, isEmpty);
    expect(provider.rawExchangesFor(round.uuid), hasLength(3));
  });

  test('Agent Lv.1 开 + Chat 协议：预览首帧 = 调研帧（工具含世界 + 历史四件 + 联网）', () async {
    final stack = await TestStack.create();
    addTearDown(stack.dispose);
    await stack.seedBook(uuid: 'b1', title: '测试书');
    final provider = RoundProvider(
      rounds: stack.repos.rounds,
      books: stack.repos.books,
      aiService: AiService(client: MockClient((_) async => sse(['']))),
      aiSettingsProvider: ChatCompatibleSettings(),
      experimentalSettings: AgentModeSettings(),
      retryDelay: Duration.zero,
    );
    await provider.loadRounds('b1');

    final preview = await provider.previewRequestBody(
      intent: RoundSendIntent.newRound(userInput: '第一章'),
      book: book,
    );
    final body = preview.firstFrame;
    expect(body['model'], 'deepseek-flash');
    expect(body['messages'], isA<List>());
    expect(body.containsKey('instructions'), isFalse);
    expect(body.containsKey('tool_choice'), isFalse);
    // Lv.1 首回合 = 调研回合：末条是「【调研回合】」指令，不是正文回合。
    final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
    expect(messages.last['role'], 'user');
    expect('${messages.last['content']}', startsWith('【调研回合】'));
    expect(
      toolSchemas(body).map((t) => t['name']).toList(),
      [
        'narrchat_readWorldState',
        'narrchat_readHistory',
        'narrchat_editWorldState',
        'narrchat_editHistory',
        'narrchat_webSearch',
        'narrchat_webFetchPage',
      ],
    );
    expect(
      preview.subsequentFrames.map((f) => f.label).toList(),
      ['正文回合', '维护回合'],
    );
  });

  test('Agent Lv.1 历史角色状态：默认模式参考块，全量模式回归成品格式', () async {
    final stack = await TestStack.create();
    addTearDown(stack.dispose);
    await stack.seedBook(uuid: 'b1', title: '测试书');
    final seeded = await stack.seedRound(
      'b1',
      roundIndex: 1,
      userInput: '第一章',
      aiNarrative: '第一章正文',
    );
    await stack.repos.rounds.updateContent(
      bookUuid: 'b1',
      generationUuid: seeded.uuid,
      fields: {'character_state': '# 主角\n## 林远\n- 气血：80'},
    );

    Future<Map<String, dynamic>> previewFor({required bool full}) async {
      final provider = RoundProvider(
        rounds: stack.repos.rounds,
        books: stack.repos.books,
        aiService: AiService(client: MockClient((_) async => sse(['']))),
        aiSettingsProvider: ChatCompatibleSettings(),
        promptSettings: PromptSettingsProvider(
          initialFullCharacterStateRewrite: full,
        ),
        experimentalSettings: AgentModeSettings(level: AgentModeLevel.lv1),
        retryDelay: Duration.zero,
      );
      await provider.loadRounds('b1');
      final preview = await provider.previewRequestBody(
        intent: RoundSendIntent.newRound(userInput: '第二章'),
        book: book,
      );
      final messages =
          (preview.firstFrame['messages'] as List).cast<Map<String, dynamic>>();
      return messages.firstWhere((m) => m['role'] == 'assistant');
    }

    final deltaHistory = '${(await previewFor(full: false))['content']}';
    expect(deltaHistory, contains('<characterState round="1">'));
    expect(deltaHistory, contains('# 主角\n## 林远\n- 气血：80'));
    expect(deltaHistory, isNot(contains('## 角色状态')));

    final fullHistory = '${(await previewFor(full: true))['content']}';
    expect(fullHistory, contains('## 角色状态\n```markdown\n# 主角'));
    expect(fullHistory, isNot(contains('<characterState')));
  });

  test('Agent Lv.1 开 + Chat 协议：思考强度全程沿用用户设置（调研/正文/维护一致）', () async {
    final stack = await TestStack.create();
    addTearDown(stack.dispose);
    await stack.seedBook(uuid: 'b1', title: '测试书');
    final bodies = <Map<String, dynamic>>[];
    var served = 0;
    final ai = AiService(
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        served++;
        if (served == 1) {
          // 调研回合：同一回合读世界 + 读历史（全只读 → 调研结束）。
          return sse(
            chatFrame(tools: [readWorld('call_w'), readHistory('call_r')]),
          );
        }
        if (served == 2) {
          // 正文回合：4 区块。
          return sse(
            chatFrame(
              content: '## 剧情演绎\n正文。\n\n## 推荐行动\nx\n\n'
                  '## 当前时间\n第一天 午时\n\n'
                  '## 角色状态\n## 林远\n- 气血：100',
            ),
          );
        }
        // 维护回合：同一次响应里更新世界状态 + 落历史条目。
        return sse(
          chatFrame(
            tools: [
              editWorld('call_w9', '- 地点：青云宗'),
              editHistory('call_m', '- 1 | 第一天 午时 | 入门'),
            ],
          ),
        );
      }),
    );
    final provider = RoundProvider(
      rounds: stack.repos.rounds,
      books: stack.repos.books,
      aiService: ai,
      aiSettingsProvider: ChatCompatibleSettings(),
      experimentalSettings: AgentModeSettings(),
      retryDelay: Duration.zero,
    );
    await provider.loadRounds('b1');

    final ok = await provider.sendRound(userInput: '第一章', book: book);
    expect(
      ok,
      isTrue,
      reason: provider.rounds
          .where((r) => r.isError)
          .map((r) => r.message)
          .join('；'),
    );
    // 3 回合（调研 / 正文 / 维护）：所有回合的思考强度**都**来自用户设置
    //（默认 high），执行器不为任何步覆盖。
    expect(bodies, hasLength(3));
    expect(
      bodies.map((b) => b['reasoning_effort']).toSet(),
      {'high'},
      reason: '任何回合都不覆盖用户设置的思考强度',
    );
    // Chat 线路每回合全量重发：会话只增不减。
    expect(
      (bodies[1]['messages'] as List).length,
      greaterThan((bodies[0]['messages'] as List).length),
    );
    expect(
      (bodies[2]['messages'] as List).length,
      greaterThan((bodies[1]['messages'] as List).length),
    );
    // Chat 线路同样一律不发 tool_choice。
    expect(bodies.every((b) => !b.containsKey('tool_choice')), isTrue);

    final round = (await stack.repos.rounds.loadChain('b1'))
        .rounds
        .firstWhere((r) => r.roundIndex == 1);
    expect(round.aiNarrative, contains('正文。'));
    expect(round.memorySummary, '- 1 | 第一天 午时 | 入门');
  });

  test('Agent Lv.1 开 + Chat 协议：正文只回一个角色时，其余角色按名字保留', () async {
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
      fields: {
        'character_state':
            '# 主角\n## 林远\n- 气血：80\n# 女主角\n## 苏浅浅\n- 心情：平静',
      },
    );
    var served = 0;
    final ai = AiService(
      client: MockClient((request) async {
        served++;
        if (served == 1) {
          // 调研回合：同回合读世界 + 读历史。
          return sse(
            chatFrame(tools: [readWorld('call_w'), readHistory('call_r')]),
          );
        }
        if (served == 2) {
          // 正文回合：只回本轮出场的林远（增量）。
          return sse(
            chatFrame(
              content: '## 剧情演绎\n第二章正文。\n\n## 推荐行动\n继续\n\n'
                  '## 当前时间\n第三天 辰时\n\n'
                  '## 角色状态\n# 主角\n## 林远\n- 气血：70',
            ),
          );
        }
        // 维护回合：世界 + 历史各一次编辑。
        return sse(
          chatFrame(
            tools: [
              editWorld('call_w9', '- 地点：大殿'),
              editHistory('call_9', '- 2 | 第三天 辰时 | 继续'),
            ],
          ),
        );
      }),
    );
    final provider = RoundProvider(
      rounds: stack.repos.rounds,
      books: stack.repos.books,
      aiService: ai,
      aiSettingsProvider: ChatCompatibleSettings(),
      experimentalSettings: AgentModeSettings(level: AgentModeLevel.lv1),
      retryDelay: Duration.zero,
    );
    await provider.loadRounds('b1');

    expect(await provider.sendRound(userInput: '第二章', book: book), isTrue);
    final round = provider.rounds.firstWhere((r) => r.roundIndex == 2);
    expect(round.characterState, contains('## 林远'));
    expect(round.characterState, contains('- 气血：70'));
    expect(round.characterState, isNot(contains('- 气血：80')));
    expect(round.characterState, contains('# 女主角'));
    expect(round.characterState, contains('## 苏浅浅'));
    expect(round.characterState, contains('- 心情：平静'));
  });
}
