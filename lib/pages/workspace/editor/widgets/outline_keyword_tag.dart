import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_keyword.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'outline_color_palette.dart';

/// 关键词标签：关键词色淡底 + 同色描边 + 前置小圆点
class OutlineKeywordTag extends StatelessWidget {
  final OutlineKeyword keyword;
  final ColorScheme colorScheme;
  final double fontSize;

  const OutlineKeywordTag({
    super.key,
    required this.keyword,
    required this.colorScheme,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final Color accent =
        OutlineColorPalette.readableTextColor(keyword.color, colorScheme.brightness);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.24)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              keyword.keyword,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: SettingsService.instance.outlineFontFamily,
                fontSize: fontSize,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
