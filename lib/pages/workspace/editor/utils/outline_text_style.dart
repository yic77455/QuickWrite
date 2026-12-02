import 'package:quick_write/core/services/settings_service.dart';

/// 大纲支持的标题级别上限
const int kOutlineMaxHeadingLevel = 3;

/// 文档标题与主题标题相对大纲基础字号的增量
const double kOutlineTitleFontOffset = 10;

/// 标题级别对应的字号增量：H1 +6、H2 +4、H3 +2，正文与越界级别无增量
double outlineHeadingFontOffset(int headingLevel) =>
    headingLevel <= 0 || headingLevel > kOutlineMaxHeadingLevel
    ? 0
    : (kOutlineMaxHeadingLevel - headingLevel + 1) * 2;

/// 标题级别对应的字号
double outlineHeadingFontSize(double baseFontSize, int headingLevel) =>
    baseFontSize + outlineHeadingFontOffset(headingLevel);

/// 备注等说明文字的字号：比大纲基础字号小 4 号，限制在 8~72
double outlineNoteFontSize([double? baseFontSize]) =>
    ((baseFontSize ?? SettingsService.instance.outlineFontSize) - 4)
        .clamp(8.0, 72.0)
        .toDouble();
