/// 状态编辑器的**文本编辑规则**单一真源。
///
/// 收敛范围 = **世界状态**与**历史（记忆总结）**这两个现役编辑器：它们的
/// `description` 与 system 的 `# 状态工具契约：` 都从这里取规则，不再各自复述
/// 一遍 `op` 语义（三份文案各写一遍必然漂移）。
///
/// **角色状态的两个工具保持框架原样**：它们当前不注册，描述与实现都不经本文件，
/// 等该栏目真正启用时再并入。
///
/// 规则分三层，各自只写一次：
/// - [kStateEditOps]：`op` 取值与语义（工具描述概览、system 契约列表都从它渲染）；
/// - [stateEditRuleText]：工具 `description` 的共用段落（锚点 / 唯一命中 /
///   只改变更行 / 事务化 / `op` 概览）；
/// - [stateEditContractOpLines]：system 契约里的 `op` 子列表行。
///
/// 具体执行语义（三级锚点匹配、字节级保留、失败回传全文）只存在于
/// `agent_state_working_copy.dart` 的 `applyEdits`，本文件只描述口径。
library;

import '../../../models/prompt_language.dart';

/// 一条 `op` 的语义：`op` 取值 + 一句话说明。
typedef StateEditOpRule = ({String op, String meaning});

/// 编辑器的全部 `op` 取值（顺序即提示词里的枚举顺序；中文版）。
const List<StateEditOpRule> kStateEditOps = [
  (op: 'append', meaning: '在栏目末尾追加'),
  (op: 'set', meaning: '把 `before` 对应内容替换为 `newLine`'),
  (op: 'insertAfter', meaning: '在 `before` 之后插入 `newLine`'),
  (op: 'delete', meaning: '删除 `before` 对应的内容'),
  (op: 'noChange', meaning: '声明本栏本轮无变化，必须填写非空 `reason`（最后手段）'),
  (op: 'reset', meaning: '整栏重写，仅用于空栏目或明确重排'),
];

/// 英文版 `op` 语义（顺序与 [kStateEditOps] 完全一致）。
const List<StateEditOpRule> kStateEditOpsEn = [
  (op: 'append', meaning: 'append to the end of the section'),
  (
    op: 'set',
    meaning: 'replace the content matched by `before` with `newLine`',
  ),
  (op: 'insertAfter', meaning: 'insert `newLine` after `before`'),
  (op: 'delete', meaning: 'delete the content matched by `before`'),
  (
    op: 'noChange',
    meaning:
        'declare no change in this section this round; a non-empty '
        '`reason` is required (last resort)',
  ),
  (
    op: 'reset',
    meaning:
        'rewrite the whole section; only for empty sections or an '
        'explicit reorder',
  ),
];

/// 按语言取 `op` 规则。
List<StateEditOpRule> stateEditOpsFor(PromptLanguage language) =>
    language.isEnglish ? kStateEditOpsEn : kStateEditOps;

/// 工具 `description` 的**共用规则段**（世界 / 历史两个编辑器各拼一次）。
///
/// [readToolName] 是该栏目**配套读取器**的工具名：锚点只能来自它，失败回传的
/// 也是该栏目全文——两句话都必须点名，否则模型会跨栏抄锚点。
String stateEditRuleText({
  required String readToolName,
  PromptLanguage language = PromptLanguage.zh,
}) {
  if (language.isEnglish) {
    final ops = kStateEditOpsEn
        .map((rule) => '`${rule.op}` (${rule.meaning})')
        .join(' / ');
    return 'Submit only the changed lines; untouched lines are preserved '
        'byte-for-byte, and **never recopy the whole section**. Locate by '
        'exact source anchor, **never count line numbers**: `before` must be '
        'copied verbatim from the result of $readToolName (join consecutive '
        'lines with `\\n`; a unique match is required, and on miss the full '
        'current section is returned so you can re-anchor). `edits` may '
        'contain several `op`s (each is one change); they are applied in '
        'order and are **all-or-nothing per section**: $ops.';
  }
  final ops = kStateEditOps
      .map((rule) => '`${rule.op}`（${rule.meaning}）')
      .join(' / ');
  return '只提交变更行，没动的行原样保留，**禁止重抄整栏**；'
      '用原文锚点定位、**绝不数行号**：`before` 必须从 $readToolName 的结果里'
      '逐字复制（连续多行用 `\\n` 连接；要求唯一命中，未命中会回传该栏目当前'
      '全文供你重锚）。`edits` 可以放多条 `op`（每条对应一处改动），按顺序应用、'
      '**要么全部成功、要么整栏不提交**：$ops。';
}

/// system `# 状态工具契约：` 里的 `op` 子列表行（两空格缩进，与规则同源；
/// 最后一行用句号收尾）。
List<String> stateEditContractOpLines({
  PromptLanguage language = PromptLanguage.zh,
}) {
  final rules = stateEditOpsFor(language);
  final lines = <String>[];
  for (var i = 0; i < rules.length; i++) {
    final rule = rules[i];
    final end = i == rules.length - 1
        ? (language.isEnglish ? '.' : '。')
        : (language.isEnglish ? ';' : '；');
    lines.add(
      '  - `${rule.op}`${language.isEnglish ? ': ' : '：'}'
      '${rule.meaning}$end',
    );
  }
  return lines;
}
