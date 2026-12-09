/// **报文侧的消息组装**：历史轮次 messages（`user` / `assistant` 交替）+ 图片 content。
///
/// 解耦边界（重要）：**历史跟随报文**——历史消息与请求体组装同属「请求组装侧」，
/// 一起与提示词接口产出的 `system` / 本轮 user 输入 / 工具清单解耦：
/// - 本文件只依赖 `Round` 模型与反解析器，**不引用任何提示词模块**
///   （`prompt_text` / `prompt_v3_build` / `prompt_v3_sections` 都不引用）；
/// - 请求体由 `RoundProvider` + `wire_adapters` 拼装，历史消息在这一侧进入消息序列；
/// - 因此提示词换版（v2 ↔ v3）不需要改动本文件与报文层。
///
/// assistant 侧形态是模型的**模仿对象**：历史里一旦出现某个区块，模型就会照抄。
/// 因此各形态尽量与输出契约一致；唯一例外是默认模式（「每轮全量重写角色状态栏」
/// 关闭）下的角色状态——它改用 `<characterState>` 参考块，避免模型把上一轮
/// 全量成品当成输出范例（见 [buildHistoryMessages] 的 `characterStateAsReference`）。
library;

import '../models/prompt_language.dart';
import '../models/round.dart';
import 'ai_response_parser.dart';

/// 历史轮次中 assistant 消息的**拼合形态**（模式唯一差异点，单一真源）。
///
/// 两种形态都受 [buildHistoryMessages] 的 `characterStateAsReference` 影响：
/// - 默认模式（开关关）：角色状态改为 `<characterState>` 参考块（不是 `##` 区块）；
/// - 全量模式（开关开）：角色状态按成品格式（`## 角色状态` + 围栏）出现。
enum AssistantHistoryShape {
  /// Chat：最新一轮为完整 6 区块「原生返回」（全量模式），更早轮次只带剧情正文
  /// （便于控制上下文篇幅）。默认模式为 5 区块 + `<characterState>` 参考块。
  chat,

  /// Agent Lv.1：最新一轮为 **4 区块**（剧情 / 推荐行动 / 当前时间 / 角色状态；
  /// 全量模式），更早轮次只带剧情正文；世界状态与历史（记忆总结）改由
  /// `narrchat_read*` 工具提供（历史里出现这两块会被模型照抄）。
  /// 默认模式为 3 区块 + `<characterState>` 参考块。
  agentBodyWithCharacter,
}

/// 将历史轮次组装为 OpenAI 兼容的 `messages` 数组片段：
/// 每轮一条 `user`（用户输入）+ 一条 `assistant`，按时间顺序排列。
/// 调用方应将其插入 `system` 消息之后、当前轮 `user` 消息之前。
///
/// - **Chat**：最新一轮（最新一轮）的 assistant 为完整反解析的「原生返回」
///   格式（6 个 `##` 区块，见 [AiResponseParser.serialize]）：上一轮的角色状态 /
///   世界状态 / 记忆总结 / 当前时间经此原生传入；
///   更早的历史轮次仅置入剧情正文（aiNarrative），控制上下文篇幅；
/// - 整轮六字段全空时保留「（无正文）」占位（避免发送空 assistant 消息）。
///
/// [imagePartsFor] 非空时，若某轮用户消息存在图片（该回调返回图片 parts），
/// 其 `content` 变为「文本 + 图片数组」（OpenAI 兼容 vision 格式）；否则为纯文本。
///
/// [shape] 决定 assistant 消息的拼合形态（见 [AssistantHistoryShape]）。
///
/// [language] 只影响**空轮占位**：中文模式 `（无正文）`、英文模式 `(no content)`；
/// 历史里的区块标题与记忆模板是输出协议记号，两种语言共用中文。
///
/// [characterStateAsReference] = true（默认模式）：最新一轮不再输出
/// `## 角色状态` 成品格式，改为在消息末尾追加 `<characterState round="N">`
/// 参考块（空状态带 `empty="true"`）。这是**输入**，不是输出格式；模型若把它
/// 照抄进本轮回复，[AiResponseParser.parse] 会宽容收下（剥掉标签后当角色状态
/// 增量）。全量模式（开关开）传 false，保持成品格式。
List<Map<String, dynamic>> buildHistoryMessages(
  List<Round> rounds, {
  List<Map<String, dynamic>> Function(Round round)? imagePartsFor,
  AssistantHistoryShape shape = AssistantHistoryShape.chat,
  bool characterStateAsReference = false,
  PromptLanguage language = PromptLanguage.zh,
}) {
  final result = <Map<String, dynamic>>[];
  for (var i = 0; i < rounds.length; i++) {
    final r = rounds[i];
    if (r.userInput.trim().isNotEmpty) {
      final imageParts = imagePartsFor?.call(r) ?? const [];
      result.add({
        'role': 'user',
        'content': userContentWithImageParts(r.userInput, imageParts),
      });
    }
    result.add({
      'role': 'assistant',
      'content': _assistantContent(
        r,
        isLatest: i == rounds.length - 1,
        shape: shape,
        characterStateAsReference: characterStateAsReference,
        language: language,
      ),
    });
  }
  return result;
}

/// 单轮 assistant 消息正文（按 [AssistantHistoryShape] 拼合）：
/// - [AssistantHistoryShape.agentBodyWithCharacter]：**最新一轮**给出 4 区块
///   （剧情 / 行动 / 时间 / 角色状态），更早轮次仅正文；
/// - [AssistantHistoryShape.chat]：最新一轮完整 6 区块，更早轮次仅正文；
/// - [characterStateAsReference] = true 时两种形态都去掉 `## 角色状态`，
///   在末尾追加 `<characterState>` 参考块（默认模式；全量模式不传）。
///
/// 整轮全空时保留「（无正文）」占位（避免发送空 assistant 消息）。
String _assistantContent(
  Round r, {
  required bool isLatest,
  AssistantHistoryShape shape = AssistantHistoryShape.chat,
  bool characterStateAsReference = false,
  PromptLanguage language = PromptLanguage.zh,
}) {
  const emptyPlaceholderZh = '（无正文）';
  final emptyPlaceholder = language.isEnglish
      ? '(no content)'
      : emptyPlaceholderZh;
  if (!isLatest) {
    return r.aiNarrative.isEmpty ? emptyPlaceholder : r.aiNarrative;
  }
  final parsed = ParsedAiResponse(
    aiNarrative: r.aiNarrative,
    worldState: r.worldState,
    characterState: r.characterState,
    memorySummary: r.memorySummary,
    currentTime: r.currentTime,
    recommendedAction: r.recommendedAction,
  );
  if (parsed.isEmpty) return emptyPlaceholder;
  return shape == AssistantHistoryShape.agentBodyWithCharacter
      ? AiResponseParser.serializeAgentBodyWithCharacter(
          parsed,
          characterStateAsReference: characterStateAsReference,
          roundIndex: r.roundIndex,
        )
      : AiResponseParser.serialize(
          parsed,
          characterStateAsReference: characterStateAsReference,
          roundIndex: r.roundIndex,
        );
}

/// 组装单条用户消息的 `content`：无图片为纯文本字符串，有图片为
/// `[{"type":"text",…},{"type":"image_url",…}]` 数组。
///
/// 历史轮次与「一句话创建新书」等请求组装侧共用同一种视觉内容形态；
/// 调用方给出 OpenAI 兼容的 `image_url` parts（`detail` 由调用方决定）。
Object userContentWithImageParts(
  String text,
  List<Map<String, dynamic>> imageParts,
) {
  if (imageParts.isEmpty) return text;
  return [
    {'type': 'text', 'text': text},
    ...imageParts,
  ];
}
