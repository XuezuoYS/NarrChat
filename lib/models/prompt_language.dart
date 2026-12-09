/// 内置提示词语言：中文（默认）或全英文。
///
/// 语义范围（详见 `docs/prompt_language.md`）：
/// - 只影响**程序内置**的提示词、工具描述与预置 Mod 的注入内容；
/// - 用户自己写的书籍设定 / 世界书 / 自定义 Mod / 用户输入不翻译；
/// - 输出协议记号（`## 剧情演绎`、`{轮次}` 等）保持不变。
///
/// 设置开关在「设置 → 通用设置 → 会话工作模式」第一行，默认中文。
/// 组装请求时快照本值，生成中途切换不会影响进行中的请求。
enum PromptLanguage {
  /// 内置文案使用中文（默认，历史行为）。
  zh,

  /// 内置文案使用英文；用户内容与协议记号保持原样。
  en;

  /// 是否英文模式。
  bool get isEnglish => this == PromptLanguage.en;

  /// 按开关布尔值取语言（`true` = 英文）。
  static PromptLanguage fromEnglishSwitch(bool english) =>
      english ? PromptLanguage.en : PromptLanguage.zh;
}
