import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/utils/body_text_stats.dart';

/// 正文统计口径：总字数（字素簇）/ 中文字数（汉字）/ 英文单词 / 标点数。
///
/// 四个数**不是**同一套拆分：「总字数」按所见字符数，「中文字数」「英文单词」
/// 「标点数」按字符类型分桶，表情 / 数字之类落在各桶之外，只计入总字数。
void main() {
  group('BodyTextStats.of：空正文', () {
    test('空串四个数都是 0', () {
      final stats = BodyTextStats.of('');
      expect(stats.totalChars, 0);
      expect(stats.chineseChars, 0);
      expect(stats.englishWords, 0);
      expect(stats.punctuationChars, 0);
    });
  });

  group('BodyTextStats.of：总字数与输入框同口径', () {
    test('字 / 标点各算 1', () {
      expect(BodyTextStats.of('你好，world!').totalChars, 9);
    });

    test('空格与换行同样计入', () {
      expect(BodyTextStats.of('a b\nc').totalChars, 5);
    });

    test('CRLF 只算 1 个（字素簇口径）', () {
      expect(BodyTextStats.of('a\r\nb').totalChars, 3);
    });

    test('表情按字素簇算 1', () {
      expect(BodyTextStats.of('好👍').totalChars, 2);
      expect(BodyTextStats.of('👍123').totalChars, 4);
    });

    test('长文本照样逐字计数（交给卡片的千分位格式化）', () {
      expect(BodyTextStats.of('一' * 1234).totalChars, 1234);
    });
  });

  group('BodyTextStats.of：中文字数', () {
    test('只数汉字，中文标点归标点数', () {
      final stats = BodyTextStats.of('他说：“好。”');
      expect(stats.chineseChars, 3);
      expect(stats.punctuationChars, 4);
      expect(stats.totalChars, 7);
    });

    test('扩展 A / 基本区 / 扩展 B 的汉字都算', () {
      // 㐀 = U+3400（扩展 A）、豈 = U+8C48（基本区）、𠀀 = U+20000（扩展 B）。
      expect(BodyTextStats.of('㐀豈𠀀').chineseChars, 3);
    });

    test('〇（U+3007）算汉字，不算标点', () {
      final stats = BodyTextStats.of('〇一二');
      expect(stats.chineseChars, 3);
      expect(stats.punctuationChars, 0);
    });

    test('表情与数字不算汉字', () {
      expect(BodyTextStats.of('👍123').chineseChars, 0);
    });
  });

  group('BodyTextStats.of：英文单词', () {
    test('连续字母算一个词，空格 / 标点分段', () {
      expect(BodyTextStats.of('Hello world').englishWords, 2);
      expect(BodyTextStats.of('Hello, world!').englishWords, 2);
    });

    test('撇号连写仍算一个词，且不计标点', () {
      final straight = BodyTextStats.of("Don't stop");
      expect(straight.englishWords, 2);
      expect(straight.punctuationChars, 0);

      final curly = BodyTextStats.of('it’s ok');
      expect(curly.englishWords, 2);
      expect(curly.punctuationChars, 0);
    });

    test('词尾撇号不算词，但仍算标点', () {
      final stats = BodyTextStats.of("dogs'");
      expect(stats.englishWords, 1);
      expect(stats.punctuationChars, 1);
    });

    test('全角字母同样算英文字母', () {
      expect(BodyTextStats.of('ａｂｃ').englishWords, 1);
    });

    test('中英混排时只数英文词', () {
      final stats = BodyTextStats.of('他说：Hello 世界');
      expect(stats.englishWords, 1);
      expect(stats.chineseChars, 4);
      expect(stats.punctuationChars, 1);
    });

    test('单词被空白分开：全角空格照样断开', () {
      expect(BodyTextStats.of('a\u3000b').englishWords, 2);
    });
  });

  group('BodyTextStats.of：标点数', () {
    test('ASCII 标点', () {
      expect(BodyTextStats.of('Hi!').punctuationChars, 1);
    });

    test('全角标点', () {
      expect(BodyTextStats.of('（你好）').punctuationChars, 2);
    });

    test('CJK 标点 + 通用标点（破折号 / 省略号）', () {
      expect(BodyTextStats.of('「他说」——…').punctuationChars, 5);
    });

    test('句号与逗号都算', () {
      expect(BodyTextStats.of('他来了，又走了。').punctuationChars, 2);
    });

    test('按原始正文统计，不剥离 Markdown 标记', () {
      final stats = BodyTextStats.of('**粗体**');
      expect(stats.chineseChars, 2);
      expect(stats.punctuationChars, 4);
      expect(stats.totalChars, 6);
    });
  });

  group('BodyTextStats.of：分桶之外只进总字数', () {
    test('数字不进任何分类', () {
      final stats = BodyTextStats.of('123');
      expect(stats.totalChars, 3);
      expect(stats.chineseChars, 0);
      expect(stats.englishWords, 0);
      expect(stats.punctuationChars, 0);
    });

    test('表情不进任何分类', () {
      final stats = BodyTextStats.of('👍');
      expect(stats.totalChars, 1);
      expect(stats.chineseChars + stats.englishWords, 0);
      expect(stats.punctuationChars, 0);
    });
  });
}
