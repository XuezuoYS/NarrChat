# 内置提示词全英文

> **文档定位**：这是「内置提示词全英文」开关的唯一规则源。实现分落在
> `prompt_v3_sections_en.dart` / `prompt_v3_context_en.dart` / 工具类 /
> `preset_mods.dart`；interface 设计见 `docs/prompt_v3_interface.md`。
>
> **一句话**：开关只把**程序内置**的提示词 / 工具说明 / 预置 Mod 换成英文；
> 用户自己写的内容和输出协议记号原样不动。

## 一、开关

| 项 | 值 |
|---|---|
| 位置 | 设置 → 通用设置 → **会话工作模式**卡片**第一行** |
| 名称 | **内置提示词全英文** |
| 性质 | **非实验性**（标题不带「（实验性）」；Chat / Agent 都生效） |
| 默认 | 关（中文，保持历史行为） |
| 本地配置键 | `builtInPromptEnglish`（`local_config/app_settings.json`） |
| 生效时机 | **下一次组装请求**；进行中的生成保持开始时的语言快照 |
| 预览 | 「预览请求体」与实发共用同一份语言快照，不会一个中文一个英文 |

开关与「每轮全量重写角色状态栏」相互独立；两者都不随 Agent 档位开关变化。

## 二、管什么、不管什么

| 内容 | 英文模式 | 说明 |
|---|---|---|
| system 8 模块 | ✅ 英文 | 模块顺序、空块删除、`must` / `mustReverse` 结构不变 |
| 本轮 user 消息 | ✅ 英文 | 头部 / 时间行 / 文风口径 / 输出契约 / 记忆合并指令 |
| Agent 回合指令 | ✅ 英文 | 调研 / 正文 / 维护 / 修复 / 补读 |
| 工具 `description` / 参数说明 | ✅ 英文 | 工具名、schema 形状、`op` 取值不变 |
| 工具回传模型的文本 | ✅ 英文 | 状态读取头、编辑报错、缺口提示、联网结果说明 |
| 内置预置 Mod 注入内容 | ✅ 英文 | 七个通道的**说明文字**英文；示例 / 要求输出 / 禁止输出的字面量可保持中文，见 §五 |
| 用户自定义 Mod | ❌ 原样 | 不翻译、不裁剪、不改关键词 |
| 书籍设定 / 世界书 / 文风范文 / 角色类别格式 | ❌ 原样 | 用户内容不翻译；世界书只省略程序加的 `【关键词：…】` 标签，条目正文原样 |
| 用户本轮输入 / 修改意见 | ❌ 原样 | 用户内容不翻译 |
| 输出协议标题与记忆占位符 | ❌ 中文 | 见 §四 |
| 直接字面量提示（示例 / 要求输出 / 禁止输出的具体字样） | ✅ 可中文 | 不是说明文字，不翻译；整条相同可用 `enSame()`，见 §四 |
| UI 文案（设置页 / 维护警告 / 多数工具卡片） | ❌ 中文 | 不随本开关整体切换；状态编辑的 `message` 例外，与 `detail` 同语言（避免 UI 与回传各说一套） |
| 一句话创建新书的独立提示词 | ❌ 中文 | 见 `docs/agent_book_creation.md`；它产出的是中文书籍数据 |

## 三、语言快照与分派

1. `PromptSettingsProvider.builtInPromptEnglish` 是唯一设置源；
2. `RoundProvider._assembleRoundRequest` 在组装开始时快照成 `PromptLanguage`；
3. 同一个快照同时用于：
   - `PromptRequest.language`（system / user）；
   - `AgentStageRequest.language`（回合指令）；
   - `AgentToolsRequest.language`（工具描述）；
   - `ModsBundleBuilder.build(language:)`（预置 Mod）；
   - `AgentStateWorkingCopy.language` / `StateGap.language`（模型反馈）；
   - `buildHistoryMessages(language:)`（空轮占位）；
4. 预览请求体走同一条组装路径，因此预览与实发逐字一致；
5. 生成中途切换开关不会改已组装的请求，也不会让同一轮的 system / 工具 / 回合
   指令出现两种语言。

`PromptV3`（`prompt_interface.dart`）按语言分派：

| 语言 | system | user / 回合指令 | 工具 |
|---|---|---|---|
| 中文 | `PromptV3Build` + `PromptV3Sections` | `PromptV3Context` | `listPromptTools(language: zh)` |
| 英文 | `PromptV3BuildEn` + `PromptV3SectionsEn` | `PromptV3ContextEn` | `listPromptTools(language: en)` |

中文实现保持原样，英文实现只替换文案；**结构不复制两套判断**：
模块顺序、空块规则、`mustReverse`、工具顺序、schema、`op` 枚举都只有一份。

## 四、协议记号与直接字面量（允许中文）

英文模式要求的是**说明文字用英文**，不是“整段文本禁止汉字”。以下两类中文是合法内容，不算中文泄漏：

1. **输出协议记号**：解析器 / UI 按字面量识别的固定标题与模板；
2. **直接字面量提示**：要求模型原样输出、禁止输出，或作为示例给出的文本字样。

直接字面量的典型例子：

- `## 推荐行动` 末条固定为「自定义行动」；
- `不要输出「抱歉」「对不起」`；
- `请原文写出“主人”二字`；
- 角色口头禅、固定格式词、指定错误提示原文等。

判断标准：这段文字是在**解释规则**，还是在**要求模型产出 / 回避的具体字符**？
前者是说明文字，必须英文；后者是字面量，允许任意语言，**不必为了“看起来全英文”而翻译掉**。

输出格式是应用的数据契约，两种语言共用同一套中文记号：

| 记号 | 用途 |
|---|---|
| `## 剧情演绎` / `## 推荐行动` / `## 当前时间` / `## 世界状态` / `## 角色状态` / `## 记忆总结` | 正文区块标题，解析器按字面量识别 |
| `自定义行动` | 「推荐行动」末条固定文案，UI 按字面量识别 |
| `- {轮次} \| {时间} \| {记忆内容}` | 记忆条目模板；实际写出的轮次是裸数字 |
| `{开头轮}` / `{结尾轮}` / `{开头轮时间}` / `{结尾轮时间}` | 合并条目模板 |
| `# 类别名` / `## 角色名` / `- 属性名：属性值` | 角色状态层级说明里的占位符 |

英文条目里引用字面量时按这个口径处理：

- **整条内容相同**（说明 + 字面量都与默认版一致）：用 `enSame()`；例如
  `def: PresetModText('Do not output "抱歉".')` 本身已是英文说明 + 中文字面量，
  可以直接配 `en: PresetModText.enSame()`；
- **只有字面量相同、说明不同**：写英文 `en`，字面量原样保留，不要翻译；
- **字面量本身就是英文**：正常写进 `en`，不必强行 `enSame()`；
- **不要**用“中文泄漏”当理由删掉模型必须原样输出 / 回避的字面量。

`【关键词：…】` 世界书标签不在这张表里，原因见 §五。

## 五、内置预置 Mod

预置 Mod 全部写在 **`lib/models/preset_mods.dart`**。每个通道都是一个
`PresetModEntry`：默认文本 `def` 与英文文本 `en` **分别用两个 `PresetModText` 包裹**：

```dart
PresetModSpec(
  presetKey: 'xxx',                 // 只写一次
  name: '...',
  description: '...',
  prePrompt: PresetModEntry(
    def: PresetModText('中文/混合内容'),
    en: PresetModText('English text'),
  ),
  systemMust: PresetModEntry(
    def: PresetModText('This text is already English.'),
    en: PresetModText.enSame(),
  ),
  worldBookEntries: [
    PresetModWorldBookEntry(
      keyword: '宗门, sect',
      content: PresetModEntry(
        def: PresetModText('中文内容'),
        en: PresetModText('English content'),
      ),
    ),
  ],
)
```

维护约定：

- **每个条目必须写 `def` 与 `en`**：两者都是必填字段，漏写 `en` 会在编译期报错；
- **`enSame()`**：英文与默认内容相同时写 `en: PresetModText.enSame()`，英文模式
  直接复用 `def`，不要再抄一份相同文本；`PresetModEntry.isJustEnglish` 随之返回 true；
- **英文不同**：`en: PresetModText('English text')`；
- **字面量可以保留中文**：如果条目里包含要求模型原样输出 / 禁止输出 / 示例的中文
  字样，英文说明可以照常写英文，这些字样原样留在 `en` 里；整条内容完全一致时才用
  `enSame()`。不要把字面量翻译成英文后改变约束对象；
- **条目默认空**：没有内容的通道不写，默认是 `PresetModEntry.empty()`；
- **key / 名称 / 简介只出现一次**：`PresetMods.all` 由 `specs` 统一派生，
  `byKey` / `localize` 都按同一份 `presetKey` 查找；不存在“英文 map 再写一遍 key”；
- **不引入外置提示词常量**：英文文本直接写在对应条目的 `en` 里；
- **只换会发给 AI 的内容**：前置 / 后置 / 最高优先约束 / 通用约束 / 设定 /
  文笔 / 世界书内容；名称与简介只在 UI 用于辨识，不进入提示词；
- **世界书条目**：`PresetModWorldBookEntry` 的 `keyword` 中英共用（只参与本地
  扫描），`content` 是 `PresetModEntry`；英文模式不注入 `【关键词：…】` 标签，
  只注入条目正文，中文模式保持原标签；
- 用户自定义 Mod **不经过**这套替换，原样注入。

对同时含中英两段的预置 Mod，处理口径是“取英文语义、不丢规则”：

- `high_ai_style_ban`：两条本来就是英文的条目用 `PresetModText.enSame()`；
  中文后置词与英文后置词分别写在 `def` / `en` 里；
- `sex_tool`：后置词本来就是英文，用 `enSame()`；systemMust 的中文拒绝词列表
  可以原样保留在英文 `en` 里（要求模型逐字回避这些字样），也可以像当前实现一样
  用英文概述“任何语言都不得输出拒绝 / 道歉或等价物”——两种都不算中文泄漏；
- `second_person_play`：中文 system 段与英文 system 段写在同一条目的 `def` / `en` 里；
  systemMust 的中英文本同样分列 `def` / `en`；
- `health_child` / `web_novel_style` / 示例 Mod：每个非空条目各自写 `def` 与 `en`。

测试只校验结构（key 唯一、每个条目有 `def` / `en`、`enSame` 标记可识别），
**不检查具体文本内容**；改文案不需要同步改一堆断言。

## 六、工具与模型反馈

- **工具定义**：`NarrAgentTool.description` 与参数 `description` 按语言取；
  工具名（`narrchat_*`）、JSON Schema 结构、`op` 枚举、状态块标签
  （`<worldState>` / `<memorySummary>`）、锚点参数名都不翻译；
- **工具结果**：状态读取头、编辑成功 / 失败回传的全文说明、缺口提示、
  联网搜索结果说明、维护步拒绝说明、截断提示全部按语言取；
- **状态正文本身是用户数据**：即使英文模式，读取结果里的世界状态 / 记忆正文
  仍可能是中文；这是允许的，不属于“内置文案”；
- **UI 摘要**：工具卡片的 `summary`、维护警告、设置页文案仍以中文为主，不随
  本开关整体切换。模型只看到 `content` / `modelOutput`，不看 UI 摘要；
- **`AgentStateWorkingCopy`**：快照块头、锚定失败 / 不唯一报错、`before`
  为空等提示都按 `language` 取；`message` 与 `detail` 同语言，避免 UI 与
  回传模型各说一套（因此英文模式下状态编辑卡片的摘要也是英文）。

## 七、边界与测试

验收规则：

1. 英文 system / user / 回合指令的**说明文字**应为英文；协议记号与直接字面量
   （示例 / 要求输出 / 禁止输出）允许任意语言，不按“出现汉字”一刀切判失败；
2. 英文工具 `description` 与参数说明的**说明文字**应为英文；工具名、块标签、
   `op` 取值与直接字面量保持原样；
3. 每个 `PresetModEntry` 的 `def` / `en` 都必须是独立的 `PresetModText`；
   `enSame()` 的条目在英文模式复用 `def`；结构测试不比对文本内容，字面量不参与
   “中文泄漏”检查；
4. 中文模式（默认）行为、文案与既有测试完全不变；
5. 预览与实发首帧逐字一致；
6. 用户输入 / 书籍设定 / 自定义 Mod / 世界书正文在英文模式下原样出现。

测试落点：

| 文件 | 锁什么 |
|---|---|
| `test/prompt_english_test.dart` | system / user / 回合指令 / 工具的英文路径与代表性英文断言；预置 Mod **结构**（key 唯一、每个条目有 `def` / `en`、`enSame` 标记）；用户 Mod 原样 |
| `test/prompt_settings_provider_test.dart` | 开关默认 / 读取 / 持久化 / 构造注入 |
| `test/general_settings_form_test.dart` | 开关位置（第一行）、非实验性、默认关、切换 |
| `test/round_request_preview_test.dart` | 设置 → 组装快照 → 预览 ≡ 实发；Chat 与 Agent 两条路径 |
| `test/world_book_scanner_test.dart` | 英文模式不注入中文关键词标签 |
| `test/mods_bundle_builder_test.dart` / `test/prompt_interface_test.dart` | 默认中文路径不受影响 |

> 测试不逐字比对整段提示词，也不把合法字面量当成中文泄漏；改文案或调整示例字样
> 不应引发多处测试连锁修改。

## 八、扩展约定

新增任何**模型面向**的内置文本时，必须同时补英文版，否则视为未完成：

1. **system / user / 回合指令**：先改文档（本文件 + `prompt_v3_system.md` /
   `prompt_v3_context.md`），再改中文实现，最后改 `*_en.dart`；
2. **工具**：构造函数/工厂接受 `PromptLanguage`，`description` 与参数说明按语言
   分支；`run` 里回传模型的 `content` / `modelOutput` 同样按语言；
3. **预置 Mod**：在 `preset_mods.dart` 的 `specs` 里给对应条目补 `en`
   （英文相同用 `PresetModText.enSame()`，英文不同用 `PresetModText('English')`；
   `en` 必填），世界书条目写在 `PresetModWorldBookEntry.content`；测试只校验
   结构，不检查文本内容；
4. **协议记号与字面量**：只有解析器 / UI 按字面量识别的记号才允许加入 §四表；
   示例、要求输出 / 禁止输出的具体字样可以直接保留，不必翻译；但**普通说明文字
   不许借“字面量”名义保留中文**。判断标准仍是“解释规则”还是“要模型产出 / 回避的
   具体字符”；
5. **不要**把用户内容、书籍数据、自定义 Mod 纳入英文检查或翻译流程。

## 九、非目标

- 不做 UI 多语言；
- 不翻译用户数据（书籍 / 世界书 / 自定义 Mod / 用户输入）；
- 不改请求体结构、模型参数、历史消息形态、数据库或云同步格式；
- 不覆盖「一句话创建新书」的独立提示词（它的产出是中文书籍数据）。
