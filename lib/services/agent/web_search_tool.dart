import '../../models/prompt_language.dart';
import '../html_search_service.dart';
import 'agent_activity.dart';
import 'narr_agent_tool.dart';
import 'web_tool_names.dart';

/// 联网搜索工具：通过 [HtmlSearchService] 自研抓取搜索引擎结果。
class WebSearchTool implements NarrAgentTool {
  WebSearchTool({
    HtmlSearchService? search,
    PromptLanguage language = PromptLanguage.zh,
    void Function(List<SearchResult> results)? onResults,
    void Function()? onFail,
  }) : _search = search ?? HtmlSearchService(),
       // ignore: prefer_initializing_formals
       _language = language,
       // ignore: prefer_initializing_formals
       _onResults = onResults,
       // ignore: prefer_initializing_formals
       _onFail = onFail;

  final HtmlSearchService _search;

  /// 工具描述与模型反馈的语言（默认中文）。
  final PromptLanguage _language;

  bool get _en => _language.isEnglish;

  /// 搜索成功（有结果）回调（供 UI 展示结果明细）。
  final void Function(List<SearchResult> results)? _onResults;

  /// 搜索失败 / 无结果回调（供 UI 把搜索框标记为失败，显示 ✕）。
  final void Function()? _onFail;

  @override
  AgentActivityType get activityType => AgentActivityType.searching;

  /// 搜索是「喂正文」的工具（非状态读取），不参与阶段闭环判定。
  @override
  bool get isReadOnly => false;

  @override
  String get name => kWebSearchToolName;

  /// 工具说明（v3 口径）：默认简明中文；英文模式用英文全文。
  ///
  /// 联网工具的全部调用指导（何时调用、搜索后必须打开页面）只在这里声明，
  /// 不再向 system 注入任何联网指令——见 `RoundProvider` 的组装路径。
  @override
  String get description => _en
      ? 'Search the web for real-world information (place names, history, '
            'terms, settings, etc.) and return up to 20 results with titles, '
            'links, and snippets. Use it proactively when real-world '
            'information is involved; do not wait for the master to ask. Do '
            'not call it when no real-world facts are involved. After calling, '
            'you must immediately use narrchat_webFetchPage to open the 1~3 '
            'most relevant result pages and read their bodies—snippets alone '
            'are not enough for creation; never stop after searching.'
      : '联网搜索真实世界信息（地名、历史、名词、设定等），返回最多 20 条结果的'
            '标题、链接与摘要。涉及真实世界信息时主动使用，不必等主人点名；'
            '不涉及真实世界事实时不要调用。调用后必须紧接着用 '
            'narrchat_webFetchPage 打开最相关的 1~3 个结果页面阅读正文——'
            '只看摘要不足以支撑创作，不许搜完就结束。';

  @override
  Map<String, dynamic> get parameters => {
    'type': 'object',
    'properties': {
      'query': {
        'type': 'string',
        'description': _en
            ? 'Search keywords; keep them concise and specific'
            : '要搜索的关键词，尽量简洁具体',
      },
    },
    'required': ['query'],
  };

  @override
  Future<AgentToolResult> run(Map<String, dynamic> arguments) async {
    final query = (arguments['query'] as String? ?? '').trim();
    if (query.isEmpty) {
      _onFail?.call();
      return AgentToolResult(
        success: false,
        content: _en ? 'Search query is empty' : '搜索关键词为空',
      );
    }
    try {
      final results = await _search.search(query, maxResults: 20);
      if (results.isEmpty) {
        _onFail?.call();
        return AgentToolResult(
          success: false,
          content: _en
              ? 'No search results found for "$query"'
              : '未找到与「$query」相关的搜索结果',
        );
      }
      _onResults?.call(results);
      final sb = StringBuffer(
        _en ? 'Search results for "$query":\n' : '搜索「$query」的结果：\n',
      );
      for (var i = 0; i < results.length; i++) {
        final r = results[i];
        sb.writeln('${i + 1}. ${r.title}');
        sb.writeln(_en ? '   Link: ${r.url}' : '   链接：${r.url}');
        if (r.snippet.isNotEmpty) {
          sb.writeln(_en ? '   Snippet: ${r.snippet}' : '   摘要：${r.snippet}');
        }
      }
      sb.writeln();
      sb.writeln(
        _en
            ? '[Required next step] Immediately use narrchat_webFetchPage to '
                  'open the 1~3 most relevant links above (prefer '
                  'encyclopedia / reference pages) and read their full bodies. '
                  'Only then continue creating with accurate details; do not '
                  'end the search phase without opening any page.'
            : '【接下来必须执行】请立即用 narrchat_webFetchPage 打开以上结果中'
                  '最相关的 1~3 个链接（优先百科/资料类页面）阅读完整正文，'
                  '获取准确细节后再继续创作；不得在未打开任何页面的情况下'
                  '直接结束搜索环节。',
      );
      return AgentToolResult(success: true, content: sb.toString());
    } catch (e) {
      // 搜索失败：返回错误信息，由 Agent 循环回传模型继续执行。
      _onFail?.call();
      return AgentToolResult(
        success: false,
        content: _en ? 'Web search failed: $e' : '联网搜索失败：$e',
      );
    }
  }
}
