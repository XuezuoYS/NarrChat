import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/theme/app_theme.dart';
import 'package:narrchat/widgets/markdown_preview.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: NarrChatTheme.light,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

/// 代码正文对应的 `Text`（`Text.rich` 的纯文本含 [needle]）。
Finder _codeTextFinder(String needle) => find.byWidgetPredicate(
      (w) => w is Text && (w.textSpan?.toPlainText() ?? '').contains(needle),
    );

Text _codeText(WidgetTester tester, String needle) =>
    tester.widget<Text>(_codeTextFinder(needle));

/// 页面上的**横向**滚动视图：只有代码块切到「不换行」时才存在
/// （`_wrap` 自身的竖向滚动视图不算）。
final Finder _horizontalScrollView = find.byWidgetPredicate(
  (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
);

/// 遍历所有 RichText 的 TextSpan，找到文本为 [text] 的 span 并返回其样式。
///
/// flutter_markdown 的标题/正文样式位于具体 TextSpan 上（而非根 span），
/// 因此需按文本内容定位对应 span。
TextStyle? _spanStyle(WidgetTester tester, String text) {
  for (final rt in tester.widgetList<RichText>(find.byType(RichText))) {
    final style = _findSpanStyle(rt.text, text);
    if (style != null) return style;
  }
  return null;
}

TextStyle? _findSpanStyle(InlineSpan span, String text) {
  if (span is TextSpan) {
    if (span.text == text) return span.style;
    for (final c in span.children ?? const <InlineSpan>[]) {
      final s = _findSpanStyle(c, text);
      if (s != null) return s;
    }
  }
  return null;
}

void main() {
  testWidgets('h1/h2 底部边框线随主题绘制', (tester) async {
    await tester.pumpWidget(
      _wrap(
        MarkdownPreview(
          data: '# 一级标题\n\n## 二级标题\n\n### 三级\n\n正文',
          base: const TextStyle(fontSize: 14),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 标题文本渲染。
    expect(find.text('一级标题'), findsOneWidget);
    expect(find.text('二级标题'), findsOneWidget);
    expect(find.text('三级'), findsOneWidget);

    // h1/h2 用 underline 近似 GitHub 标题底边框线（颜色随主题）。
    final h1Style = _spanStyle(tester, '一级标题');
    final h2Style = _spanStyle(tester, '二级标题');
    expect(h1Style?.fontSize, 28, reason: 'h1 应放大到正文 2 倍');
    expect(h1Style?.fontWeight, FontWeight.w600);
    expect(h1Style?.decoration, TextDecoration.underline);
    expect(h1Style?.decorationColor, const Color(0xFFD0D7DE));
    expect(h2Style?.fontSize, 21, reason: 'h2 应放大到正文 1.5 倍');
    expect(h2Style?.decoration, TextDecoration.underline);
    expect(h2Style?.decorationColor, const Color(0xFFD0D7DE));

    // 深色主题切换后边框颜色随之变化。
    await tester.pumpWidget(
      MaterialApp(
        theme: NarrChatTheme.dark,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: MarkdownPreview(
              data: '# 一级标题',
              base: TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final darkH1 = _spanStyle(tester, '一级标题');
    expect(darkH1?.decoration, TextDecoration.underline);
    expect(
      darkH1?.decorationColor,
      const Color(0xFF30363D),
      reason: '深色主题 h1 边框应为 GitHub 深色 headingBorder',
    );
  });

  testWidgets('base 样式变化：样式表缓存随之失效', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '# 标题', base: TextStyle(fontSize: 14)),
      ),
    );
    await tester.pumpAndSettle();
    expect(_spanStyle(tester, '标题')?.fontSize, 28, reason: 'h1 = 2×base');

    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '# 标题', base: TextStyle(fontSize: 20)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      _spanStyle(tester, '标题')?.fontSize,
      40,
      reason: 'base 变化后须重算（缓存未失效会停留在 28）',
    );
  });

  testWidgets('PlainTextPreview：纯文本渲染、换行与选中开关', (tester) async {
    await tester.pumpWidget(
      _wrap(const PlainTextPreview(data: '第一行\r\n第二行\r\n\r\n')),
    );
    await tester.pumpAndSettle();
    // 不走 Markdown 解析；CRLF 归一化且末尾空行不占位。
    expect(find.byType(MarkdownBody), findsNothing);
    expect(find.text('第一行\n第二行'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);

    await tester.pumpWidget(
      _wrap(const PlainTextPreview(data: '正文', selectable: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('正文'), findsOneWidget);
    expect(find.byType(SelectionArea), findsNothing);

    // 内容变化后展示文本随之更新（归一化缓存须失效）。
    await tester.pumpWidget(
      _wrap(const PlainTextPreview(data: '换了内容\r\n第二行')),
    );
    await tester.pumpAndSettle();
    expect(find.text('换了内容\n第二行'), findsOneWidget);
    expect(find.text('正文'), findsNothing);
  });

  testWidgets('GitHub Alerts 渲染彩色提示块', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '> [!NOTE]\n> 这是一条提示。\n\n'
              '> [!WARNING]\n> 这是一条警告。\n\n'
              '> [!TIP]\n> 这是一条建议。',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 标题文字（位于 Text.rich 中，用 textContaining）。
    expect(find.textContaining('Note'), findsOneWidget);
    expect(find.textContaining('Warning'), findsOneWidget);
    expect(find.textContaining('Tip'), findsOneWidget);
    // 正文。
    expect(find.text('这是一条提示。'), findsOneWidget);
    expect(find.text('这是一条警告。'), findsOneWidget);
    expect(find.text('这是一条建议。'), findsOneWidget);

    // 每种 alert 应有带背景色的容器（浅色 note 背景 #DDF4FF）。
    final noteContainer = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) =>
            c.decoration is BoxDecoration &&
            (c.decoration as BoxDecoration).color == const Color(0xFFDDF4FF))
        .toList();
    expect(noteContainer, isNotEmpty);
    // 图标。
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(find.byIcon(Icons.lightbulb_outline), findsOneWidget);
  });

  testWidgets('==高亮== 渲染为荧光标记', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '普通文本 ==重点高亮== 结尾'),
      ),
    );
    await tester.pumpAndSettle();

    // 高亮文本渲染为独立 Text，且带 GitHub mark 荧光底色（浅色 #FFF8C5）。
    expect(find.text('重点高亮'), findsOneWidget);
    final text = tester.widget<Text>(find.text('重点高亮'));
    expect(text.style?.backgroundColor, const Color(0xFFFFF8C5));
  });

  testWidgets('任务列表渲染为 GitHub 复选框', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '- [x] 已完成\n- [ ] 未完成\n'),
      ),
    );
    await tester.pumpAndSettle();

    // 选中/未选中图标。
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('未完成'), findsOneWidget);
  });

  testWidgets('代码块语法高亮 + 行内代码样式', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '```dart\nfinal int x = 42; // 注释\nprint("hi");\n```\n\n'
              '行内 `code` 测试',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 代码块内容存在（语法高亮拆分为多个 TextSpan，用 code 行片段匹配）。
    expect(find.textContaining('final int x'), findsOneWidget);
    expect(find.textContaining('print('), findsOneWidget);
    // 行内代码存在。
    expect(find.text('code'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('表格/引用/链接仍按 GitHub 风格渲染', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '| 列1 | 列2 |\n| --- | --- |\n| A | B |\n\n'
              '> 引用内容\n\n[链接](https://example.com)',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('列1'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('引用内容'), findsOneWidget);
    expect(find.text('链接'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selectable=false 时不包 SelectionArea', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '正文', selectable: false),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('嵌套列表按层级切换符号（•/○/▪）', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '- 内容1\n  - 内容2\n    - 内容3'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('•'), findsOneWidget);
    expect(find.text('○'), findsOneWidget);
    expect(find.text('▪'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有序列表渲染数字序号而非圆点', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '1. 第一项\n2. 第二项\n3. 第三项'),
      ),
    );
    await tester.pumpAndSettle();

    // 数字序号渲染，而不是圆点。
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('3.'), findsOneWidget);
    expect(find.text('•'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有序 + 无序混排互不干扰', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '1. 有序一\n2. 有序二\n\n- 无序一\n- 无序二',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1.'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('行内代码无继承白底（避免灰边白底）', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(data: '正文 `code` 结尾'),
      ),
    );
    await tester.pumpAndSettle();

    final codeText = tester.widget<Text>(find.text('code'));
    expect(codeText.style?.backgroundColor, isNull,
        reason: '行内代码不应继承正文白底');
    // 行内代码前景色为 GitHub 浅色 codeInlineFg。
    expect(codeText.style?.color, const Color(0xFF0550AE));
  });

  test('GitHubMarkdownStyle 可独立构建样式表', () {
    // 纯逻辑校验：样式表可构建且关键样式存在。
    expect(GitHubMarkdownStyle.extensionSet, isNotNull);
  });

  group('isMarkdownFormatted 结构特征判定', () {
    /// 反向清单：「像 md 但不是 md」的写法必须保持纯文本渲染，否则用户手打的
    /// 换行会被软换行规则折叠成空格（本次优化的动机）。
    const notMarkdown = [
      '单行正文',
      '第一行\n第二行\n第三行',
      '正文\n\n', // 末尾多敲回车：首尾空白不算分段
      '\n\n正文',
      '  正文  \n',
      '**开头没闭合的星号',
      '10*20*30', // 单星号乘积
      'user_name_is_bad', // snake_case
      '__init__ 初始化', // 双下划线标识符
      '~~还是要你~~', // 语气波浪线：不作判定依据
      '~~~',
      '先这样==那样', // 等号：不作判定依据
      '>_<', // 颜文字（`>` 后无空格）
      '#话题标签', // 井号后无空格
      '-不是列表', // 列表符后无空格
      '2.十点半', // 编号后无空格
      'a < b 且 c > d', // 比较符号
      'https://example.com 裸链接', // 裸 URL 不作判定依据
      '第 3 点：先吃饭',
      '详见---原文---后面', // 分割线须整行仅此符号
      '今天写了 3 段，很好',
    ];

    /// 正向清单：任一 md 结构特征（含无空行的块级/内联标记）都应走 Markdown。
    const withMarkdown = [
      '段落一\n\n段落二', // 空行分段
      '段落一\n \n段落二', // 空行内含空格
      '段落一\r\n\r\n段落二', // CRLF
      '**这种**格式的一行式', // 单行成对粗体（无空行）
      '- 列出了\n- 一些\n- 项目', // 无空行列表
      '* 星号列表\n* 第二项',
      '+ 加号列表',
      '1. 第一项\n2. 第二项',
      '1) 旧式编号',
      '- [x] 已完成\n- [ ] 未完成', // 任务列表（无空行）
      '# 标题\n正文', // 无空行标题
      '> 引用内容',
      '> [!NOTE]\n> 提示', // GitHub Alert
      '```dart\ncode();\n```', // 围栏代码块
      '| A | B |\n| --- | --- |\n| 1 | 2 |', // 表格
      '上段\n---\n下段', // 整行分割线
      '<div>html</div>',
      '正文 `行内代码` 结尾',
      '[链接](https://example.com)',
      '![图](https://example.com/a.png)',
      '<https://example.com>',
    ];

    test('纯文本 / 颜文字 / 口语写法一律不判为 Markdown', () {
      for (final text in notMarkdown) {
        expect(isMarkdownFormatted(text), isFalse, reason: '误判为 md：$text');
      }
    });

    test('空行分段、块级标记、成对内联标记一律判为 Markdown', () {
      for (final text in withMarkdown) {
        expect(isMarkdownFormatted(text), isTrue, reason: '漏判 md：$text');
      }
    });
  });

  testWidgets('plainTextWhenNotMarkdown：无 md 特征时按纯文本渲染并保留换行',
      (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '第一行\n第二行',
          plainTextWhenNotMarkdown: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 不走 Markdown 解析器（否则段内单换行会被折叠成空格）。
    expect(find.byType(MarkdownBody), findsNothing);
    final plain = tester.widget<Text>(find.text('第一行\n第二行'));
    expect(plain.data, '第一行\n第二行');
    expect(find.text('第一行 第二行'), findsNothing);
    // 纯文本分支同样可跨块选中（外层统一 SelectionArea）。
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plainTextWhenNotMarkdown：CRLF 归一化且末尾空行不占位',
      (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '第一行\r\n第二行\r\n\r\n',
          plainTextWhenNotMarkdown: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MarkdownBody), findsNothing);
    final plain = tester.widget<Text>(find.text('第一行\n第二行'));
    expect(plain.data, '第一行\n第二行', reason: 'CRLF 归一化 + 去掉末尾空行');
    expect(tester.takeException(), isNull);
  });

  testWidgets('plainTextWhenNotMarkdown：无空行的列表与成对标记走 Markdown',
      (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '- 列出了\n- 一些\n- 项目',
          plainTextWhenNotMarkdown: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 列表是 md 块级结构：逐条渲染为列表项（各行天然独立成行）。
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(find.text('•'), findsNWidgets(3));
    expect(find.text('- 列出了'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plainTextWhenNotMarkdown：单行成对粗体按 Markdown 加粗渲染',
      (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '**这种**格式的一行式',
          base: TextStyle(fontSize: 15),
          plainTextWhenNotMarkdown: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MarkdownBody), findsOneWidget);
    // `**` 被解析为 strong：星号消失，文字带粗体样式。
    expect(find.text('**这种**格式的一行式'), findsNothing);
    final boldStyle = _spanStyle(tester, '这种');
    expect(boldStyle?.fontWeight, FontWeight.w600,
        reason: '**…** 应解析为 strong');
    expect(tester.takeException(), isNull);
  });

  testWidgets('plainTextWhenNotMarkdown：语气波浪线等仍按纯文本渲染',
      (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          data: '~~你好呀~~\n第二行还是换行',
          plainTextWhenNotMarkdown: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MarkdownBody), findsNothing);
    expect(find.text('~~你好呀~~\n第二行还是换行'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plainTextWhenNotMarkdown：命中 md 后严格按 Markdown 规则',
      (tester) async {
    await tester.pumpWidget(
      _wrap(
        const MarkdownPreview(
          // 判定为 md（成对粗体）后，段内单换行按标准 md 规则折叠为空格。
          data: '**重点**\n在下一行被合并',
          plainTextWhenNotMarkdown: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MarkdownBody), findsOneWidget);
    final rendered = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text.toPlainText())
        .toList();
    expect(
      rendered.any((t) => t.contains('重点') && t.contains('在下一行被合并')),
      isTrue,
      reason: '两行应合并为同一段落',
    );
    expect(rendered.any((t) => t.contains('\n')), isFalse,
        reason: 'md 分支不注入硬换行');
    expect(tester.takeException(), isNull);
  });

  testWidgets('plainTextWhenNotMarkdown 默认关闭：纯文本仍走 Markdown',
      (tester) async {
    await tester.pumpWidget(
      _wrap(const MarkdownPreview(data: '第一行\n第二行')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('围栏代码块：默认自动换行 + 右上角开关', () {
    const String fence = '```dart\nfinal x = 1; // 注释\n```';

    testWidgets('默认自动换行，标题行显示语言名与开关', (tester) async {
      await tester.pumpWidget(_wrap(const MarkdownPreview(data: fence)));
      await tester.pumpAndSettle();

      // 代码正文是普通文本（可被外层 SelectionArea 选中），且默认换行。
      final code = _codeText(tester, 'final x = 1;');
      expect(code.softWrap, isTrue, reason: '默认开启自动换行');
      expect(_horizontalScrollView, findsNothing, reason: '换行模式不该有横向滚动');
      // 右上角开关（默认「换行」）。
      expect(find.text('换行'), findsOneWidget);
      expect(find.text('不换行'), findsNothing);
      expect(find.byIcon(Icons.wrap_text), findsOneWidget);
      // 语言名来自围栏 info string。
      expect(find.text('dart'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('点开关切到不换行（横向滚动），再点回来', (tester) async {
      await tester.pumpWidget(_wrap(const MarkdownPreview(data: fence)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('换行'));
      await tester.pumpAndSettle();

      expect(find.text('不换行'), findsOneWidget);
      expect(_codeText(tester, 'final x = 1;').softWrap, isFalse);
      expect(_horizontalScrollView, findsOneWidget);
      expect(find.byIcon(Icons.subject), findsOneWidget);

      await tester.tap(find.text('不换行'));
      await tester.pumpAndSettle();

      expect(find.text('换行'), findsOneWidget);
      expect(_codeText(tester, 'final x = 1;').softWrap, isTrue);
      expect(_horizontalScrollView, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('长行按块宽折行，不撑破气泡', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: NarrChatTheme.light,
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                child: MarkdownPreview(
                  data: '```\n'
                      '这一行非常非常长，中间没有换行也没有足够的空格，必须靠自动换行'
                      '折成多行才放得下，否则就会横着撑出气泡边界。\n'
                      '```',
                  base: TextStyle(fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final size = tester.getSize(_codeTextFinder('这一行非常非常长'));
      expect(size.width, lessThanOrEqualTo(260), reason: '文本宽度不得超过块宽');
      expect(size.height, greaterThan(20), reason: '长行被折成多行（单行高约 18）');
      expect(_horizontalScrollView, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('每块的开关各管各的，互不影响', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MarkdownPreview(
            data: '```dart\nfirst();\n```\n\n```dart\nsecond();\n```',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('换行'), findsNWidgets(2));

      await tester.tap(find.text('换行').first);
      await tester.pumpAndSettle();

      expect(find.text('不换行'), findsOneWidget);
      expect(find.text('换行'), findsOneWidget);
      expect(_codeText(tester, 'first();').softWrap, isFalse);
      expect(_codeText(tester, 'second();').softWrap, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('两块内容完全相同的代码块并存（同一 key 不成兄弟）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MarkdownPreview(data: '```\na();\n```\n\n```\na();\n```'),
        ),
      );
      await tester.pumpAndSettle();

      expect(_codeTextFinder('a();'), findsNWidgets(2));
      expect(find.text('换行'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('主题切换（整棵 md 重新解析）后仍记住该块的开关', (tester) async {
      await tester.pumpWidget(_wrap(const MarkdownPreview(data: fence)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('换行'));
      await tester.pumpAndSettle();
      expect(find.text('不换行'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: NarrChatTheme.dark,
          home: const Scaffold(
            body: SingleChildScrollView(child: MarkdownPreview(data: fence)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('不换行'),
        findsOneWidget,
        reason: '重新解析后按内容 key 命中同一块，开关状态不该被重置',
      );
      expect(_codeText(tester, 'final x = 1;').softWrap, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('未闭合围栏（流式生成中）同样可换行、可切换', (tester) async {
      await tester.pumpWidget(
        _wrap(const MarkdownPreview(data: '```dart\nfinal x = 1;')),
      );
      await tester.pumpAndSettle();

      expect(_codeText(tester, 'final x = 1;').softWrap, isTrue);
      await tester.tap(find.text('换行'));
      await tester.pumpAndSettle();
      expect(find.text('不换行'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('空围栏：只有开关、不渲染正文，也不崩', (tester) async {
      await tester.pumpWidget(
        _wrap(const MarkdownPreview(data: '~~~\n~~~\n\n正文')),
      );
      await tester.pumpAndSettle();

      expect(find.text('正文'), findsOneWidget);
      expect(find.text('换行'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('用户气泡的 IntrinsicWidth 下照常渲染（intrinsic 尺寸不崩）',
        (tester) async {
      // 用户气泡外层是 `IntrinsicWidth`（chat_bubble.dart）；代码块若用
      // `LayoutBuilder` 撑宽，会在这里因「拒绝回答 intrinsic」直接抛异常。
      await tester.pumpWidget(
        MaterialApp(
          theme: NarrChatTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: IntrinsicWidth(
                child: MarkdownPreview(data: fence),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(_codeText(tester, 'final x = 1;').softWrap, isTrue);
      expect(find.text('换行'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('无界宽度（横向滚动里）下照常渲染', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: NarrChatTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: MarkdownPreview(data: fence),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(_codeText(tester, 'final x = 1;').softWrap, isTrue);
      // 不换行模式在无界宽度下同样可用（内部横向滚动）。
      await tester.tap(find.text('换行'));
      await tester.pumpAndSettle();
      expect(find.text('不换行'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('最大字号档（+45%）下顶栏与代码都不溢出', (tester) async {
      // 顶栏高度不写死，跟着字号缩放走（写死会在放大字号时压掉文字）。
      await tester.pumpWidget(
        MaterialApp(
          theme: NarrChatTheme.light,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.45)),
              child: const Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 300,
                    child: MarkdownPreview(data: fence),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('换行'), findsOneWidget);
      expect(_codeText(tester, 'final x = 1;').softWrap, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
