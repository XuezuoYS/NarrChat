import 'dart:convert';

import '../../models/prompt_language.dart';
import 'agent_activity.dart';
import '../ai_service.dart';
import '../request_frame_outline.dart';
import 'narr_agent_tool.dart';
import 'reasoning_replay.dart';
import 'wire_adapters.dart';

export 'agent_activity.dart';

/// Agent 工具循环（research-then-generate）。
///
/// 流程：首轮带工具调用模型 → 若返回 `tool_calls` 则逐个执行工具、
/// 追加 `assistant(tool_calls)` + `tool` 消息再调用 → 直至模型返回最终
/// 内容（无 `tool_calls`）或达到 [maxIterations]。
///
/// 搜索失败等工具错误会作为 `tool` 结果**回传模型继续执行**（不中断本轮）；
/// 内容 / 思考 / Token 用量跨轮聚合。
class AgentRunner {
  AgentRunner({
    required this.buildBody,
    required this.call,
    this.tools = const [],
    this.maxIterations = 30,

    /// 线路协议定制的工具 schema 列表（如 Responses 顶层形态）；为 null 时
    /// 按 OpenAI Chat 兼容的嵌套形态（`function.function`）由 [tools] 生成。
    this.toolSchemas,
    this.reduceReasoningReplay = false,
    this.language = PromptLanguage.zh,
  });

  /// 根据当前 messages / tools 构建请求体（由调用方按预设规则实现）。
  final Map<String, dynamic> Function(
    List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
  )
  buildBody;

  /// 执行一次 LLM 调用。
  final Future<AiCallResult> Function(
    Map<String, dynamic> requestBody,
    bool stream,
    void Function(AiStreamChunk chunk)? onChunk,
    void Function(String requestBody)? onRequestBody,
    bool Function()? isCancelled,
  )
  call;

  final List<NarrAgentTool> tools;
  final int maxIterations;

  /// 定制的工具 schema（协议形状由调用方决定；null = Chat 嵌套形态）。
  final List<Map<String, dynamic>>? toolSchemas;

  /// 回传思考时是否压缩（默认关 = 逐字节回传原文）。规则见 `reasoning_replay.dart`。
  /// 这是 Chat 工具循环的通用能力；Agent Lv.1 的按步压缩由
  /// `AgentRoundRunner` 的 `compressNonBodyReasoning` / `compressAllReasoning`
  /// 控制，当前设置不会传入这里。
  final bool reduceReasoningReplay;

  /// 工具结果 / 错误提示的语言（默认中文）；工具定义由调用方按同一语言构造。
  final PromptLanguage language;

  /// 运行 Agent 循环，返回聚合后的最终结果。
  Future<AiCallResult> run({
    required List<Map<String, dynamic>> initialMessages,
    required bool stream,
    void Function(AiStreamChunk chunk)? onChunk,
    void Function(String requestBody)? onRequestBody,
    bool Function()? isCancelled,
    void Function(AgentActivity activity)? onActivity,
  }) async {
    final messages = List<Map<String, dynamic>>.from(initialMessages);
    // null = 尚未有任何一次调用带回该用量字段（全 null → 界面「（无）」）。
    int? totalPrompt;
    int? totalCompletion;
    int? totalCached;
    final contentSb = StringBuffer();
    final reasoningSb = StringBuffer();
    // 本轮内各工具连续失败次数：达到 3 次后不再执行该工具，并告知模型停用。
    final toolFailures = <String, int>{};

    for (var i = 0; i < maxIterations; i++) {
      // 新一轮 LLM 调用：通知调用方（新一轮思考进入新块）。
      onActivity?.call(
        AgentActivity(type: AgentActivityType.turn, query: '', iteration: i),
      );
      final requestBody = buildBody(messages, _toolSchemas);
      final result = await call(
        requestBody,
        stream,
        onChunk,
        onRequestBody,
        isCancelled,
      );
      totalPrompt = addTokenUsage(totalPrompt, result.promptTokens);
      totalCompletion = addTokenUsage(totalCompletion, result.completionTokens);
      totalCached = addTokenUsage(totalCached, result.cachedTokensIn);
      contentSb.write(result.content);
      reasoningSb.write(result.reasoningContent);

      if (result.toolCalls.isEmpty) {
        return AiCallResult(
          content: contentSb.toString(),
          reasoningContent: reasoningSb.toString(),
          promptTokens: totalPrompt,
          completionTokens: totalCompletion,
          cachedTokensIn: totalCached,
        );
      }

      // 追加 assistant(tool_calls) 消息（OpenAI 兼容：content 可为 null），
      // 思考文本一并挂在同一条消息上（`reasoning_content`，Chat 线路形态）。
      // 此外**按每个工具调用**各发一条 `reasoning` 条目（Responses 线路形态，
      // 由 `wire_adapters` 还原成 reasoning item、Chat 线路忽略）：DeepSeek
      // 思考模式逐块校验——带 `tools` 的请求里每个 `function_call` 都必须紧邻
      // 其前各有一块非空思考，一帧调两个工具却只回传一块即整次 400
      //（「The `reasoning_text` in the thinking mode must be passed back」）。
      // **绝不省略**：模型没产出思考时回落正文文本，再退化为占位文本。
      // 回传文本按设置压缩（[reduceReasoningReplay]；Chat 线路的
      // `reasoning_content` 与 Responses 线路的 reasoning 条目共用同一份）。
      final replayed = reasoningTextForReplay(
        result.reasoningContent.trim().isNotEmpty
            ? result.reasoningContent
            : (result.content.trim().isNotEmpty
                  ? result.content
                  : 'Continue by calling the requested tool.'),
        reduce: reduceReasoningReplay,
      );
      for (var i = 0; i < result.toolCalls.length; i++) {
        messages.add(reasoningItemFrom(AiReasoningItem(text: replayed)));
      }
      messages.add(
        assistantToolCallMessage(
          content: result.content.isEmpty ? null : result.content,
          replayedReasoning: replayed,
          toolCalls: [
            for (final tc in result.toolCalls)
              toolCallJson(
                id: tc.id,
                name: tc.name,
                // 参数按 JSON 编码后回传（OpenAI 兼容形态）。
                arguments: jsonEncode(tc.arguments),
              ),
          ],
        ),
      );

      // 逐个执行工具；结果（含失败/空结果）追加 tool 消息。
      for (final tc in result.toolCalls) {
        if (isCancelled?.call() ?? false) {
          throw const AiCancelledException();
        }
        final tool = _byName(tc.name);
        // 已连续失败 3 次：不再执行该工具，直接告知模型停用，继续基于已有信息创作。
        if ((toolFailures[tc.name] ?? 0) >= 3) {
          messages.add(
            toolResultMessage(
              callId: tc.id,
              content: language.isEnglish
                  ? 'Tool ${tc.name} has failed 3 times in a row. Do not use '
                        'it again; continue creating from the information you '
                        'already have.'
                  : '工具 ${tc.name} 已连续失败 3 次，请勿再使用该工具，'
                        '直接基于已有信息继续创作。',
            ),
          );
          continue;
        }
        // 活动主体：搜索为关键词、打开网页为链接、状态工具为工具名+参数摘要。
        final subject = tc.name == 'narrchat_webFetchPage'
            ? (tc.arguments['url'] as String? ?? '')
            : (tc.name.startsWith('narrchat_') &&
                      tc.name != 'narrchat_webSearch'
                  ? '${tc.name} ${_shortArgs(tc.arguments)}'
                  : (tc.arguments['query'] as String? ?? ''));
        onActivity?.call(
          AgentActivity(
            type: tool?.activityType ?? _activityTypeFor(tc.name),
            query: subject,
            iteration: i,
          ),
        );
        final toolResult = tool != null
            ? await tool.run(tc.arguments)
            : AgentToolResult(
                success: false,
                content: language.isEnglish
                    ? 'Unknown tool: ${tc.name}'
                    : '未知工具：${tc.name}',
              );
        // 仅「工具故障」（网络/超时/解析等）计入连续失败次数；
        // 页面拒绝访问（HTTP 4xx/5xx，refused）非工具故障，不计入。
        if (!toolResult.success && !toolResult.refused) {
          toolFailures[tc.name] = (toolFailures[tc.name] ?? 0) + 1;
        }
        messages.add(
          toolResultMessage(callId: tc.id, content: toolResult.content),
        );
      }
    }

    throw const AiException('Agent 工具调用超出最大迭代次数');
  }

  /// 工具名 → 活动类型兜底（未声明 [NarrAgentTool.activityType] 的旧工具）。
  static AgentActivityType _activityTypeFor(String toolName) {
    switch (toolName) {
      case 'narrchat_webFetchPage':
        return AgentActivityType.fetching;
      case 'narrchat_webSearch':
        return AgentActivityType.searching;
      default:
        return AgentActivityType.searching;
    }
  }

  // ---------------------------------------------------------------------------
  // 续接帧的消息形态（**唯一构造源**：实发与「预览请求体」的后续帧共用）
  // ---------------------------------------------------------------------------

  /// 助手「带工具调用」消息（Chat 形态；`reasoning` 条目另由 [reasoningItemFrom] 追加）。
  ///
  /// [content] 为 null（模型只调工具没写正文）时照 OpenAI 兼容形态发 `null`。
  static Map<String, dynamic> assistantToolCallMessage({
    required String? content,
    required String replayedReasoning,
    required List<Map<String, dynamic>> toolCalls,
  }) => {
    'role': 'assistant',
    'content': content,
    if (replayedReasoning.isNotEmpty) 'reasoning_content': replayedReasoning,
    'tool_calls': toolCalls,
  };

  /// 单个 Chat 形态的工具调用（[arguments] = 已编码的 JSON 文本）。
  static Map<String, dynamic> toolCallJson({
    required String id,
    required String name,
    required String arguments,
  }) => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': arguments},
  };

  /// 工具结果消息（回传模型）。
  static Map<String, dynamic> toolResultMessage({
    required String callId,
    required String content,
  }) => {'role': 'tool', 'tool_call_id': callId, 'content': content};

  /// 工具参数短摘要（含中文引号未转义的多值截断，供 UI 提示）。
  static String _shortArgs(Map<String, dynamic> args) {
    if (args.isEmpty) return '';
    return args.entries
        .take(3)
        .map((e) => '${e.key}=${_shortValue(e.value)}')
        .join('；');
  }

  static String _shortValue(Object? v) {
    final s = v is String ? v : v.toString();
    return s.length <= 24 ? s : '${s.substring(0, 24)}…';
  }

  /// 预览：本轮会发出 / 可能发出的帧骨架（**不发起任何调用**）。
  ///
  /// 首帧与 [run] 的首帧走完全相同的 `buildBody(messages, _toolSchemas)`；
  /// 续接帧由同一批消息构造器（[assistantToolCallMessage] / [toolResultMessage]）
  /// 以占位取值给出——只有形态是确定的，具体内容取决于模型响应与工具返回。
  List<RequestFrameOutline> outlineFrames(
    List<Map<String, dynamic>> initialMessages,
  ) {
    const replay = '<模型思考（按设置回传原文）>';
    final continuation = [
      ...initialMessages,
      reasoningItemFrom(const AiReasoningItem(text: replay)),
      assistantToolCallMessage(
        content: null,
        replayedReasoning: replay,
        toolCalls: [
          toolCallJson(id: '<call_id>', name: '<工具名>', arguments: '<参数 JSON>'),
        ],
      ),
      toolResultMessage(callId: '<call_id>', content: '<工具返回内容>'),
    ];
    final toolNames = [for (final t in tools) t.name];
    // initialMessages = system + 历史 + 当前输入。
    final historyCount = initialMessages.length >= 2
        ? initialMessages.length - 2
        : 0;
    return [
      RequestFrameOutline(
        label: '工具循环首帧',
        note:
            '本轮第一步：system + $historyCount 条历史 + 当前输入'
            '，注入工具 schema（工具调用指导全部写在 description 里）。',
        body: buildBody(initialMessages, _toolSchemas),
      ),
      RequestFrameOutline(
        label: '工具循环续接帧',
        note:
            '模型请求工具调用时才有：追加思考条目 + assistant(tool_calls) + '
            'tool 结果后重发（最多 $maxIterations 帧）。'
            '可用工具：${toolNames.join('、')}。',
        body: buildBody(continuation, _toolSchemas),
      ),
    ];
  }

  /// 工具 schema 数组（调用方定制优先；缺省 Chat 嵌套形态）。
  List<Map<String, dynamic>> get _toolSchemas {
    if (toolSchemas != null) return toolSchemas!;
    return [
      for (final t in tools)
        {
          'type': 'function',
          'function': {
            'name': t.name,
            'description': t.description,
            'parameters': t.parameters,
          },
        },
    ];
  }

  NarrAgentTool? _byName(String name) {
    for (final t in tools) {
      if (t.name == name) return t;
    }
    return null;
  }
}
