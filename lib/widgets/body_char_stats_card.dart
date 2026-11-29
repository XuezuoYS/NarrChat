import 'package:flutter/material.dart';

import '../models/round.dart';
import '../utils/body_text_stats.dart';
import '../utils/text_stats.dart';
import 'usage_card_frame.dart';

/// 「正文字数统计」卡：点击 Token 栏后与 Token 卡一起弹出，叠在它**上方**。
///
/// 正文 = 本轮 AI 生成的剧情正文（[Round.aiNarrative]）。统计**不入库**：
/// 每次打开弹卡都按当时的正文现算（[BodyTextStats.of]），没有任何缓存字段，
/// 也不写数据库——所以四舍五入、旧数据、迁移之类的问题在这里都不存在。
///
/// 四个指标：总字数 / 中文字数 / 英文单词 / 标点数（口径见 [BodyTextStats]）。
/// 总字数用品牌色强调（一眼看到篇幅），其余为常规文字色。
class BodyCharStatsCard extends StatelessWidget {
  const BodyCharStatsCard({super.key, required this.round});

  /// 本轮对话（只读取 [Round.aiNarrative]，不修改任何数据）。
  final Round round;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stats = BodyTextStats.of(round.aiNarrative);
    return UsageCardFrame(
      wide: round.hasSubagent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.text_fields, size: 15, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                '正文字数统计',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const Spacer(),
              Text(
                '实时计算',
                style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _metric(
                  theme,
                  label: '总字数',
                  value: stats.totalChars,
                  valueKey: const ValueKey('body_char_stats_total'),
                  highlight: true,
                ),
              ),
              Expanded(
                child: _metric(
                  theme,
                  label: '中文字数',
                  value: stats.chineseChars,
                  valueKey: const ValueKey('body_char_stats_chinese'),
                ),
              ),
              Expanded(
                child: _metric(
                  theme,
                  label: '英文单词',
                  value: stats.englishWords,
                  valueKey: const ValueKey('body_char_stats_words'),
                ),
              ),
              Expanded(
                child: _metric(
                  theme,
                  label: '标点数',
                  value: stats.punctuationChars,
                  valueKey: const ValueKey('body_char_stats_punctuation'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 单个指标：标签在上、数值在下（与 Token 卡同一套字号层级）。
  ///
  /// 数值用等宽数字 + 千分位（与输入框字数同口径，长文本读数更直观），
  /// 宽度不够时省略号兜底，不撑破等分的四列。
  Widget _metric(
    ThemeData theme, {
    required String label,
    required int value,
    required Key valueKey,
    bool highlight = false,
  }) {
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            height: 1.2,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          TextStats.groupThousands(value),
          key: valueKey,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.15,
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w600,
            color: highlight ? scheme.primary : scheme.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
