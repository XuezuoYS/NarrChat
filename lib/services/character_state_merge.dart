/// 角色状态栏的**增量合并**（默认模式）。
///
/// 模型每轮只输出本轮出场角色（以及需要删除的角色），形状：
///
/// ```
/// # {类别名}
///
/// ## {角色名}
///
/// - {属性名}：{属性值}
/// ```
///
/// 本服务把这份增量合并进上一轮的完整状态栏：
/// - **同名角色全局唯一**：找到就整块替换正文，保留原类别与位置；
///   类别和名字支持标点、全半角、大小写等内容，匹配时只去掉首尾空白；
/// - 新角色按模型给出的类别追加；新类别按本书角色类别顺序插入；
/// - `<<< Delete. >>>` **独占**角色正文时删除该角色（大小写 / 符号全半角严格，
///   空格与换行不限）；任何附带文字的写法都不算删除；
/// - 未在增量里出现的角色原样保留；增量完全为空时原样返回上一轮。
///
/// 仅默认模式使用。「每轮全量重写角色状态栏」开启时由调用方直接落库模型
/// 原文，不经过本服务。
///
/// 默认模式的历史消息会把上一轮的完整状态放进 `<characterState>` 参考块
/// （[CharacterStateMerge.referenceTag]），避免模型把 `## 角色状态` 成品格式
/// 当成输出范例整块照抄；全量模式仍用成品格式。
library;

/// 角色状态增量合并的结果：合并后全文 + 各角色变化名单。
///
/// 名单只统计**真的落地**的变化（同名正文相同、空正文、删除不存在的角色都不算）；
/// 顺序按增量里首次出现的顺序去重。
class CharacterStateMergeResult {
  /// 合并后的完整状态栏（无变化时就是传入的 base 原文）。
  final String text;

  /// 正文有更新（但角色仍在）的名字。
  final List<String> changedNames;

  /// 新增的角色名。
  final List<String> addedNames;

  /// 被删除的角色名。
  final List<String> deletedNames;

  const CharacterStateMergeResult({
    required this.text,
    this.changedNames = const [],
    this.addedNames = const [],
    this.deletedNames = const [],
  });
}

/// 角色状态增量合并（纯函数，无 Flutter 依赖）。
class CharacterStateMerge {
  CharacterStateMerge._();

  /// 删除标记的**标准写法**（提示词要求模型直接写这一行，容错细节不写进提示词）。
  static const String deleteMarker = '<<< Delete. >>>';

  /// 历史消息里角色状态**参考块**的标签名（「每轮全量重写角色状态栏」关闭时使用）。
  ///
  /// 默认模式的历史不再用 `## 角色状态` + 围栏的成品格式（那会被模型当成
  /// 上一轮的输出范例整块照抄），而改用这个标签包裹应用合并后的完整状态；
  /// 全量模式仍用成品格式。参考块只是**输入**，不参与正文解析与落库。
  static const String referenceTag = 'characterState';

  /// 删除标记比较用：去掉全部空白后的标准形态。
  static const String _deleteMarkerKey = '<<<Delete.>>>';

  static final RegExp _whitespace = RegExp(r'\s+');

  /// 正文是否**恰好**是删除标记。
  ///
  /// 只忽略空白（空格 / 全角空格 / 换行 / 制表符）；大小写与符号全半角必须
  /// 完全一致——`<<< delete. >>>`、全角符号、附带说明文字一律不算删除。
  static bool isDeleteBlock(String text) =>
      text.replaceAll(_whitespace, '') == _deleteMarkerKey;

  /// 把 [delta] 合并进 [base]，返回新的完整状态栏。
  ///
  /// [categoryOrder] 是本书的角色类别顺序（`book.roleCategories` 的类别名），
  /// 只用于给**新类别**找插入位置；已有类别保持原顺序。未知类别追加到末尾。
  ///
  /// 这是 [merge] 的文本快捷入口；需要“哪些角色变了”时用 [merge]。
  static String apply({
    required String base,
    required String delta,
    List<String> categoryOrder = const [],
  }) => merge(base: base, delta: delta, categoryOrder: categoryOrder).text;

  /// 把 [delta] 合并进 [base]，同时报告变更 / 新增 / 删除的角色名。
  ///
  /// [categoryOrder] 是本书的角色类别顺序（`book.roleCategories` 的类别名），
  /// 只用于给**新类别**找插入位置；已有类别保持原顺序。未知类别追加到末尾。
  ///
  /// 名单只统计**真的落地**的变化：
  /// - 同名角色正文不同 → [CharacterStateMergeResult.changedNames]；
  /// - 基础状态里没有的新角色 → [CharacterStateMergeResult.addedNames]；
  /// - `<<< Delete. >>>` 真正删掉的角色 → [CharacterStateMergeResult.deletedNames]；
  /// - 正文相同、空正文、删除不存在的角色都不进名单。
  static CharacterStateMergeResult merge({
    required String base,
    required String delta,
    List<String> categoryOrder = const [],
  }) {
    if (delta.trim().isEmpty) return CharacterStateMergeResult(text: base);
    final baseDoc = _Document.parse(base);
    final deltaDoc = _Document.parse(delta);
    final baseNames = <String>{
      for (final category in baseDoc.categories)
        for (final entry in category.entries) _key(entry.name),
    };
    final changedNames = <String>{};
    final addedNames = <String>{};
    final deletedNames = <String>{};
    var changed = false;

    /// 记录一个“最终仍存在”的角色：基础里本来有 → 变更；基础里没有 → 新增。
    void markPresent(String name, {required bool existedBefore}) {
      // 删除后又被加回：以“最终仍在”为准，从删除名单里摘掉。
      deletedNames.remove(name);
      if (existedBefore) {
        addedNames.remove(name);
        changedNames.add(name);
      } else {
        addedNames.add(name);
      }
    }

    /// 记录一次真实删除；增量里自己加入、随后又删掉的角色净变化为零，不进名单。
    void markDeleted(String name) {
      if (!baseNames.contains(name)) {
        addedNames.remove(name);
        changedNames.remove(name);
        return;
      }
      changedNames.remove(name);
      deletedNames.add(name);
    }

    for (final deltaCategory in deltaDoc.categories) {
      for (final deltaEntry in deltaCategory.entries) {
        final body = _trimLines(deltaEntry.bodyLines).join('\n');
        final name = _key(deltaEntry.name);
        if (name.isEmpty || body.isEmpty) continue;
        final existedBefore = baseNames.contains(name);

        if (isDeleteBlock(body)) {
          if (_removeByName(baseDoc, name)) {
            changed = true;
            markDeleted(name);
          }
          continue;
        }

        final found = _findEntry(baseDoc, name);
        if (found != null) {
          // 同名角色：整块替换正文，类别与位置保持原样。
          final oldBody = _trimLines(found.bodyLines).join('\n');
          if (oldBody == body) continue;
          found.bodyLines
            ..clear()
            ..addAll(body.split('\n'));
          changed = true;
          markPresent(deltaEntry.name, existedBefore: existedBefore);
          continue;
        }

        final category = _findOrCreateCategory(
          baseDoc,
          deltaCategory,
          categoryOrder,
        );
        final entry = _Entry(
          name: deltaEntry.name,
          heading: deltaEntry.heading,
        );
        entry.bodyLines.addAll(body.split('\n'));
        category.entries.add(entry);
        changed = true;
        markPresent(deltaEntry.name, existedBefore: existedBefore);
      }
    }

    if (!changed) return CharacterStateMergeResult(text: base);
    _removeEmptyCategories(baseDoc);
    return CharacterStateMergeResult(
      text: baseDoc.render(),
      changedNames: List.unmodifiable(changedNames),
      addedNames: List.unmodifiable(addedNames),
      deletedNames: List.unmodifiable(deletedNames),
    );
  }

  /// 同名角色全局唯一的匹配键：只去首尾空白，标点 / 大小写 / 全半角原样保留。
  static String _key(String text) => text.trim();

  static _Entry? _findEntry(_Document doc, String name) {
    for (final category in doc.categories) {
      for (final entry in category.entries) {
        if (_key(entry.name) == name) return entry;
      }
    }
    return null;
  }

  /// 按名字移除（同名全部移除，兜底历史脏数据）；返回是否真的删掉了内容。
  static bool _removeByName(_Document doc, String name) {
    var removed = false;
    for (final category in doc.categories) {
      category.entries.removeWhere((entry) {
        final matched = _key(entry.name) == name;
        if (matched) removed = true;
        return matched;
      });
    }
    return removed;
  }

  /// 找到增量给出的类别；没有就按本书类别顺序新建。
  static _Category _findOrCreateCategory(
    _Document doc,
    _Category deltaCategory,
    List<String> categoryOrder,
  ) {
    if (deltaCategory.name.isEmpty) {
      return doc.uncategorized ?? _insertUncategorized(doc);
    }
    final key = _key(deltaCategory.name);
    for (final category in doc.categories) {
      if (category.name.isNotEmpty && _key(category.name) == key) {
        return category;
      }
    }
    final created = _Category(
      name: deltaCategory.name,
      heading: deltaCategory.heading,
    );
    doc.categories.insert(
      _categoryInsertIndex(doc, categoryOrder, created.name),
      created,
    );
    return created;
  }

  /// 没有类别标题的角色放在最前的「无类别」区（兜底模型漏写类别）。
  static _Category _insertUncategorized(_Document doc) {
    final created = _Category.uncategorized();
    doc.categories.insert(0, created);
    return created;
  }

  /// 新类别在现有类别列表里的插入位置。
  ///
  /// - 本书类别：插到第一个「排序更靠后」的已有类别之前；
  /// - 未知类别：追加到末尾；
  /// - 已有但不在本书列表里的类别按「排在已知类别之后」处理；
  /// - 无类别区恒在最前，不参与比较。
  static int _categoryInsertIndex(
    _Document doc,
    List<String> order,
    String name,
  ) {
    final normalizedOrder = [for (final item in order) _key(item)];
    final target = normalizedOrder.indexOf(_key(name));
    if (target < 0) return doc.categories.length;
    for (var i = 0; i < doc.categories.length; i++) {
      final category = doc.categories[i];
      if (category.name.isEmpty) continue;
      final at = normalizedOrder.indexOf(_key(category.name));
      if (at < 0 || at > target) return i;
    }
    return doc.categories.length;
  }

  static void _removeEmptyCategories(_Document doc) {
    doc.categories.removeWhere((category) => category.isEmpty);
  }
}

// -----------------------------------------------------------------------------
// 文档模型（只在合并时用；对外只暴露 [CharacterStateMerge]）
// -----------------------------------------------------------------------------

/// 解析后的角色状态文档：前导文字 + 类别列表。
///
/// 前导文字 = 第一个标题之前的杂散内容（正常状态栏没有）；`##` 出现在任何
/// `#` 之前时归入「无类别」合成区，固定放在最前。
class _Document {
  _Document({required this.preamble, required this.categories});

  final List<String> preamble;
  final List<_Category> categories;

  static _Document parse(String raw) {
    final lines = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n');
    final doc = _Document(preamble: <String>[], categories: <_Category>[]);
    _Category? category;
    _Entry? entry;

    for (final line in lines) {
      final heading = _parseHeading(line);
      if (heading != null) {
        final (level, text) = heading;
        if (level == 1) {
          category = _Category(name: text, heading: '# $text');
          doc.categories.add(category);
          entry = null;
          continue;
        }
        if (category == null) {
          category = _Category.uncategorized();
          doc.categories.insert(0, category);
        }
        entry = _Entry(name: text, heading: '## $text');
        category.entries.add(entry);
        continue;
      }
      if (entry != null) {
        entry.bodyLines.add(line);
      } else if (category != null) {
        category.noteLines.add(line);
      } else {
        doc.preamble.add(line);
      }
    }
    return doc;
  }

  /// 无类别合成区（`name` 为空串）；不存在时返回 null。
  _Category? get uncategorized {
    for (final category in categories) {
      if (category.name.isEmpty) return category;
    }
    return null;
  }

  /// 统一渲染成「空行格式」：
  /// ```
  /// # 类别
  ///
  /// ## 角色
  ///
  /// - 属性：值
  /// ```
  String render() {
    final blocks = <String>[];
    final preambleText = _trimLines(preamble).join('\n');
    if (preambleText.isNotEmpty) blocks.add(preambleText);

    for (final category in categories) {
      final parts = <String>[];
      if (category.heading.isNotEmpty) parts.add(category.heading);
      final note = _trimLines(category.noteLines).join('\n');
      if (note.isNotEmpty) parts.add(note);
      for (final entry in category.entries) {
        parts.add(entry.heading);
        final body = _trimLines(entry.bodyLines).join('\n');
        if (body.isNotEmpty) parts.add(body);
      }
      if (parts.isNotEmpty) blocks.add(parts.join('\n\n'));
    }
    return blocks.join('\n\n').trim();
  }
}

/// 一个类别：标题 + 首个角色之前的备注 + 角色列表。
class _Category {
  _Category({required this.name, required this.heading});

  _Category.uncategorized() : name = '', heading = '';

  /// 类别名（已去首尾空白；标点原样保留）。
  final String name;

  /// 规范标题（`# 类别名`）；无类别区为空串。
  final String heading;

  /// 类别标题与首个角色之间的文字（正常状态栏为空）。
  final List<String> noteLines = [];

  final List<_Entry> entries = [];

  bool get isEmpty => entries.isEmpty && _trimLines(noteLines).isEmpty;
}

/// 一个角色：标题 + 正文行。
class _Entry {
  _Entry({required this.name, required this.heading});

  /// 角色名（已去首尾空白；标点原样保留）。
  final String name;

  /// 规范标题（`## 角色名`）。
  final String heading;

  /// 正文行（属性 / 附加条目，保留内部换行）。
  final List<String> bodyLines = [];
}

/// 解析一行标题：`#` = 类别、`##` = 角色，`###` 及以下当作正文。
///
/// 允许 `#类别`（缺空格）与行首空白，和 `AiResponseParser` 的容错口径一致。
(int, String)? _parseHeading(String line) {
  final trimmed = line.trimLeft();
  var level = 0;
  while (level < trimmed.length && trimmed[level] == '#') {
    level++;
  }
  if (level == 0 || level > 2) return null;
  final text = trimmed.substring(level).trim();
  if (text.isEmpty) return null;
  return (level, text);
}

/// 去掉首尾空行（正文内部空行保留）。
List<String> _trimLines(List<String> lines) {
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start++;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end--;
  }
  return lines.sublist(start, end);
}
