/// **v3 工具清单**：列出并返回本轮发给 AI 的工具（工具定义即文本）。
///
/// 两个职责，都在本模块，避免"名字"与"实例"两套路由漂移：
/// - [listPromptTools]：本轮**工具实例**清单（唯一实现，`PromptV3.tools` 调用）；
/// - [promptToolNames]：同一轮注册结果的**名字投影**（纯 Dart，见
///   `prompt_tool_names.dart`），只喂 `PromptRequest.toolNames`（生成
///   `accordEnding` 的简要工具指南）。两者一致性由
///   `test/prompt_interface_test.dart` 逐一比对锁住。
///
/// 状态工具按档位栏目现构（绑定本轮工作副本），联网工具按需叠加
/// （搜索 → 打开页）。
///
/// 顺序即请求体 `tools` 数组顺序：状态工具在前（读取器 → 编辑器），联网工具在后；
/// 任何顺序变化都会改动请求前缀、使服务商上下文缓存失效，不得随意调整。
library;

import '../models/agent_mode_level.dart';
import '../models/prompt_language.dart';
import 'agent/agent_default_tools.dart';
import 'agent/agent_mode_profile.dart';
import 'agent/fetch_page_tool.dart';
import 'agent/narr_agent_tool.dart';
import 'agent/state/agent_state_working_copy.dart';
import 'agent/state/state_tools.dart';
import 'agent/web_search_tool.dart';
import 'html_search_service.dart';
import 'prompt_tool_names.dart';

export 'prompt_tool_names.dart';

/// 列出本轮工具：`…状态工具, …联网工具`。
///
/// - [workingCopy] 为 null 时不构造状态工具（Chat 联网循环、预览请求体路径）；
/// - [useSearch] 为 true 时必须给出 [search]，或同时注入 [webSearch] 与
///   [fetchPage] 两个替身，否则抛 [ArgumentError]（不静默回落真实抓取服务）；
/// - [handlers] 为 null 表示「只要工具定义、不要过程回调」（预览路径）。
List<NarrAgentTool> listPromptTools({
  required AgentModeLevel level,
  PromptLanguage language = PromptLanguage.zh,
  AgentStateWorkingCopy? workingCopy,
  bool useSearch = false,
  HtmlSearchService? search,
  WebSearchTool? webSearch,
  FetchPageTool? fetchPage,
  AgentToolEventHandlers? handlers,
}) {
  final sections = AgentModeProfile.of(level).toolSections;
  return [
    if (workingCopy != null)
      ...buildStateTools(workingCopy, sections: sections, language: language),
    if (useSearch)
      ..._searchTools(
        search: search,
        language: language,
        webSearch: webSearch,
        fetchPage: fetchPage,
        handlers: handlers,
      ),
  ];
}

/// 联网工具（搜索 → 打开页）及其依赖校验。
List<NarrAgentTool> _searchTools({
  HtmlSearchService? search,
  PromptLanguage language = PromptLanguage.zh,
  WebSearchTool? webSearch,
  FetchPageTool? fetchPage,
  AgentToolEventHandlers? handlers,
}) {
  final needsService = webSearch == null || fetchPage == null;
  if (needsService && search == null) {
    throw ArgumentError.notNull('search（启用联网工具时需要抓取服务；已注入两个联网工具替身时可省略）');
  }
  return buildDefaultAgentTools(
    search: search,
    language: language,
    webSearch: webSearch,
    fetchPage: fetchPage,
    handlers: handlers,
  );
}
