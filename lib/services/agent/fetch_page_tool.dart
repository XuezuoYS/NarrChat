import '../../models/prompt_language.dart';
import '../html_search_service.dart';
import 'agent_activity.dart';
import 'narr_agent_tool.dart';
import 'web_tool_names.dart';

/// 打开网页工具：从搜索结果中选定页面，抓取正文回传模型深入阅读。
///
/// 通过 [HtmlSearchService.fetchPageText] 抓取可读正文（截取前 [maxChars]
/// 字符），供模型在 `narrchat_webSearch` 之后选定最有价值的页面深入。
///
/// 页面拒绝访问（HTTP 4xx/5xx）返回 `refused:true` 的结果（非工具故障，
/// 不计入连续失败次数、UI 显示黄色 ✕）；网络/超时等其它失败走 `onFail`。
class FetchPageTool implements NarrAgentTool {
  FetchPageTool({
    HtmlSearchService? search,
    PromptLanguage language = PromptLanguage.zh,
    void Function()? onDone,
    void Function()? onFail,
    void Function()? onRefused,
    void Function(FetchHop hop)? onHop,
    int maxChars = 30000,
  }) : _search = search ?? HtmlSearchService(),
       // ignore: prefer_initializing_formals
       _language = language,
       // ignore: prefer_initializing_formals
       _onDone = onDone,
       // ignore: prefer_initializing_formals
       _onFail = onFail,
       // ignore: prefer_initializing_formals
       _onRefused = onRefused,
       // ignore: prefer_initializing_formals
       _onHop = onHop,
       // ignore: prefer_initializing_formals
       _maxChars = maxChars;

  final HtmlSearchService _search;

  /// 工具描述与模型反馈的语言（默认中文）。
  final PromptLanguage _language;

  bool get _en => _language.isEnglish;

  /// 打开页面是「喂正文」的工具（非状态读取），不参与阶段闭环判定。
  @override
  bool get isReadOnly => false;

  /// 打开成功回调（供 UI 把 fetch 事件标记完成）。
  final void Function()? _onDone;

  /// 打开失败 / 无内容回调（供 UI 把 fetch 事件标记失败，显示 ✕）。
  final void Function()? _onFail;

  /// 页面拒绝访问（HTTP 4xx/5xx）回调（供 UI 标记黄色 ✕，不计入失败次数）。
  final void Function()? _onRefused;

  /// 重定向跳转回调（供 UI 流式展示抓取跳转链）。
  final void Function(FetchHop hop)? _onHop;

  /// 抓取正文截取长度。
  final int _maxChars;

  @override
  AgentActivityType get activityType => AgentActivityType.fetching;

  @override
  String get name => kWebFetchPageToolName;

  /// 工具说明（v3 口径）：默认简明中文；英文模式用英文全文。
  ///
  /// 与 `WebSearchTool.description` 组成同一流程的唯一说明来源：搜索 → 打开
  /// 页面读正文 → 再创作，不再向 system 注入联网指令。
  @override
  String get description => _en
      ? 'Open a web link and return the page body (first $_maxChars '
            'characters). It is the downstream companion of '
            'narrchat_webSearch: before creating content that involves '
            'real-world information, you must open pages and read the body; '
            'snippets alone do not count. `url` must be the full http(s) link '
            'from search results. If a page refuses access (HTTP 4xx/5xx) or '
            'fails to open, use another result page to get the material; do '
            'not search repeatedly.'
      : '打开网页链接并返回页面正文（截取前 $_maxChars 字符）。'
            '它是 narrchat_webSearch 的配套下游：创作涉及真实世界信息前必须'
            '打开页面读正文，只看摘要不算数；`url` 要取自搜索结果的完整 '
            'http(s) 链接。'
            '页面拒绝访问（HTTP 4xx/5xx）或打开失败时，改用其它结果页面继续'
            '拿资料，不要反复重搜。';

  @override
  Map<String, dynamic> get parameters => {
    'type': 'object',
    'properties': {
      'url': {
        'type': 'string',
        'description': _en
            ? 'Full link of the page to open (from search results)'
            : '要打开的网页完整链接（来自搜索结果）',
      },
    },
    'required': ['url'],
  };

  @override
  Future<AgentToolResult> run(Map<String, dynamic> arguments) async {
    final url = (arguments['url'] as String? ?? '').trim();
    if (url.isEmpty) {
      _onFail?.call();
      return AgentToolResult(
        success: false,
        content: _en ? 'The URL to open is empty' : '打开的链接为空',
      );
    }
    try {
      final text = await _search.fetchPageText(
        url,
        maxChars: _maxChars,
        onHop: _onHop,
      );
      if (text.trim().isEmpty) {
        _onFail?.call();
        return AgentToolResult(
          success: false,
          content: _en ? 'Page has no usable content: $url' : '页面无有效内容：$url',
        );
      }
      _onDone?.call();
      return AgentToolResult(
        success: true,
        content: _en ? 'Page body of "$url":\n$text' : '页面「$url」正文：\n$text',
      );
    } on HttpStatusException catch (e) {
      // 页面拒绝访问（HTTP 4xx/5xx）：非工具故障，UI 黄色 ✕、
      // 不计入工具连续失败次数；错误信息回传模型，并提示换用其它页面。
      _onRefused?.call();
      return AgentToolResult(
        success: false,
        content: _en
            ? 'Page refused access (HTTP ${e.statusCode}): $url. Use '
                  'narrchat_webFetchPage to open another relevant link from the '
                  'narrchat_webSearch results and continue gathering material.'
            : '页面拒绝访问（HTTP ${e.statusCode}）：$url。'
                  '请改用 narrchat_webFetchPage 打开 narrchat_webSearch 结果中'
                  '的其它相关链接继续获取资料。',
        refused: true,
      );
    } catch (e) {
      // 打开失败（网络/超时等工具故障）：错误信息回传模型继续执行。
      _onFail?.call();
      return AgentToolResult(
        success: false,
        content: _en ? 'Failed to open page: $e' : '打开页面失败：$e',
      );
    }
  }
}
