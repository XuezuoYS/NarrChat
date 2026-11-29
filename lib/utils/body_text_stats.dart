import 'text_stats.dart';

/// 正文字数统计（**打开统计卡时现算，不入库**）。
///
/// 口径：
/// - **总字数**：按 Unicode 字素簇计数，与输入框字数同口径
///   （[TextStats.charCount]）——字、标点、空格、换行、表情各算 1；
/// - **中文字数**：汉字（基本区 / 扩展 A / 兼容区 / 扩展 B 及以后），
///   不含中文标点；
/// - **英文单词**：连续的英文字母算一个词；`don't`、`it’s` 这类撇号连写
///   仍算一个词；全角字母同样算英文字母；
/// - **标点数**：ASCII、全角与 CJK 的常用标点，以及通用标点区（引号、破折号、
///   省略号等）各算 1 个。
///
/// 汉字 / 英文字母 / 标点以外的字符（表情、数字、其它符号）不进任何分类，
/// 但仍计入 [totalChars]——所以四个数之间**没有「加起来等于总数」的关系**。
///
/// 按**原始正文**统计，不剥离 Markdown 标记（与输入框字数同口径）。
class BodyTextStats {
  const BodyTextStats({
    required this.totalChars,
    required this.chineseChars,
    required this.englishWords,
    required this.punctuationChars,
  });

  /// 总字数（字素簇，含标点 / 空白 / 表情）。
  final int totalChars;

  /// 汉字数（不含标点）。
  final int chineseChars;

  /// 英文单词数（连续英文字母 = 1 个词）。
  final int englishWords;

  /// 标点符号数。
  final int punctuationChars;

  /// 统计 [text]（正文原文）。空串四个数都是 0。
  factory BodyTextStats.of(String text) {
    var chinese = 0;
    var words = 0;
    var punctuation = 0;
    // 当前是否正处在一个英文单词里（连续字母只记 1 个词）。
    var inWord = false;
    final runes = text.runes.toList(growable: false);
    for (var i = 0; i < runes.length; i++) {
      final rune = runes[i];
      if (_isWhitespace(rune)) {
        inWord = false;
        continue;
      }
      if (_isHan(rune)) {
        chinese++;
        inWord = false;
        continue;
      }
      if (_isLatinLetter(rune)) {
        if (!inWord) {
          words++;
          inWord = true;
        }
        continue;
      }
      // 词中的撇号（`don't` / `it’s`）不算标点，也不拆词。
      if (inWord &&
          _isApostrophe(rune) &&
          i + 1 < runes.length &&
          _isLatinLetter(runes[i + 1])) {
        continue;
      }
      inWord = false;
      if (_isPunctuation(rune)) punctuation++;
    }
    return BodyTextStats(
      totalChars: TextStats.charCount(text),
      chineseChars: chinese,
      englishWords: words,
      punctuationChars: punctuation,
    );
  }

  /// 空白（空格 / 制表 / 换行 / 全角空格等）。空白只计入 [totalChars]。
  static bool _isWhitespace(int rune) =>
      rune == 0x20 || // 空格
      (rune >= 0x09 && rune <= 0x0D) || // \t \n \v \f \r
      rune == 0x85 || // NEL
      rune == 0xA0 || // 不换行空格
      rune == 0x1680 || // 欧甘文空格
      (rune >= 0x2000 && rune <= 0x200A) || // 各种宽度的空格
      rune == 0x2028 || // 行分隔符
      rune == 0x2029 || // 段分隔符
      rune == 0x202F || // 窄不换行空格
      rune == 0x205F || // 中数学空格
      rune == 0x3000; // 全角空格

  /// 汉字（含扩展区，不含中文标点）。
  static bool _isHan(int rune) =>
      (rune >= 0x3400 && rune <= 0x4DBF) || // 扩展 A
      (rune >= 0x4E00 && rune <= 0x9FFF) || // 基本区
      (rune >= 0xF900 && rune <= 0xFAFF) || // 兼容汉字
      (rune >= 0x20000 && rune <= 0x3134F) || // 扩展 B 及以后
      rune == 0x3007; // 〇

  /// 英文字母（ASCII / 带变音符号的拉丁字母 / 全角字母）。
  static bool _isLatinLetter(int rune) =>
      (rune >= 0x41 && rune <= 0x5A) || // A-Z
      (rune >= 0x61 && rune <= 0x7A) || // a-z
      (rune >= 0xC0 && rune <= 0xD6) || // À-Ö
      (rune >= 0xD8 && rune <= 0xF6) || // Ø-ö
      (rune >= 0xF8 && rune <= 0x2AF) || // ø-ʯ（含拉丁扩展 A/B）
      (rune >= 0x1E00 && rune <= 0x1EFF) || // 拉丁扩展附加
      (rune >= 0xFF21 && rune <= 0xFF3A) || // Ａ-Ｚ
      (rune >= 0xFF41 && rune <= 0xFF5A); // ａ-ｚ

  /// 撇号（词内连写用，见 [of]）。
  static bool _isApostrophe(int rune) =>
      rune == 0x27 || rune == 0x2019 || rune == 0xFF07;

  /// 常用标点：ASCII / 全角 / CJK 标点 + 通用标点区。
  ///
  /// 只收「正文里真会出现的那些」：汉字与字母的判定在前面，所以这里不必覆盖
  /// Unicode 的全部 P* 类；表情、数字等落在这些区间外的符号不算标点。
  static bool _isPunctuation(int rune) {
    // ASCII 标点：!-/  :-@  [-`  {-~
    if (rune >= 0x21 && rune <= 0x2F) return true;
    if (rune >= 0x3A && rune <= 0x40) return true;
    if (rune >= 0x5B && rune <= 0x60) return true;
    if (rune >= 0x7B && rune <= 0x7E) return true;
    // 西文常见符号：¡ § « ¶ · » ¿
    if (rune == 0xA1 ||
        rune == 0xA7 ||
        rune == 0xAB ||
        rune == 0xB6 ||
        rune == 0xB7 ||
        rune == 0xBB ||
        rune == 0xBF) {
      return true;
    }
    // 通用标点（引号、破折号、省略号、间隔号等；空白已在前面排除）
    if (rune >= 0x2010 && rune <= 0x206F) return true;
    // CJK 符号与标点（、。〈〉《》「」『』【】〔〕〖〗 等；0x3000 空格与
    // 0x3007「〇」在前面的空白 / 汉字判定里已经处理掉了）
    if (rune >= 0x3001 && rune <= 0x303F) return true;
    if (rune == 0x30FB) return true; // ・
    // 全角标点：！-／  ：-＠  ［-｀  ｛-･
    if (rune >= 0xFF01 && rune <= 0xFF0F) return true;
    if (rune >= 0xFF1A && rune <= 0xFF20) return true;
    if (rune >= 0xFF3B && rune <= 0xFF40) return true;
    if (rune >= 0xFF5B && rune <= 0xFF65) return true;
    return false;
  }
}
