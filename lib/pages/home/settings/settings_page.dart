import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/mobile_layout.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/home/settings/appearance_section.dart';
import 'package:quick_write/pages/home/settings/data_management_section.dart';
import 'package:quick_write/pages/home/settings/more_section.dart';
import 'package:quick_write/pages/home/settings/startup_section.dart';
import 'package:quick_write/pages/home/settings/update_section.dart';
import 'package:quick_write/pages/home/settings/window_section.dart';

/// 全局设置页面
///
/// 包含以下分组：
/// - 外观：主题切换、暗色模式下封面变暗
/// - 窗口：是否在新窗口中打开工作台（仅桌面端显示）
/// - 启动与恢复：启动时打开上次编辑的作品、打开作品时恢复标签页
/// - 更新：启动时是否自动检查更新
/// - 数据管理：数据目录、缓存目录、备份目录、重置统计、清除备份
/// - 更多：关于入口（仅移动端显示）
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // 左右边距：移动端屏幕较窄，收窄留白以提升内容占比
    final double horizontalPadding = PlatformCapabilities.isMobile ? 20 : 32;
    final double topPadding = PlatformCapabilities.isMobile ? 16 : 32;

    // 移动端横屏：设置分组左右两栏展示，减少纵向滚动
    if (PlatformCapabilities.isMobile && MobileLayout.isLandscape(context)) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildPageHeader(context, colorScheme),
            const SizedBox(height: 12),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      AppearanceSection(),
                      SizedBox(height: 16),
                      StartupSection(),
                    ],
                  ),
                ),
                SizedBox(width: 20),
                Expanded(
                  child: Column(
                    children: [
                      DataManagementSection(),
                      SizedBox(height: 16),
                      UpdateSection(),
                      SizedBox(height: 16),
                      MoreSection(),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(horizontalPadding, topPadding, horizontalPadding, 40),
      children: [
        // 页面标题
        _buildPageHeader(context, colorScheme),
        const SizedBox(height: 28),

        // 外观设置分组
        const AppearanceSection(),
        const SizedBox(height: 20),

        // 窗口设置分组
        // 窗口行为依赖桌面端窗口系统（多窗口、关闭行为、托盘），移动端不适用
        if (PlatformCapabilities.supportsNativeWindowControl) ...[
          const WindowSection(),
          const SizedBox(height: 20),
        ],

        // 启动与恢复设置分组
        const StartupSection(),
        const SizedBox(height: 20),

        // 更新设置分组
        const UpdateSection(),
        const SizedBox(height: 20),

        // 数据管理分组
        const DataManagementSection(),

        // 更多入口分组
        // 移动端没有固定侧边栏，关于页面在此提供入口
        if (PlatformCapabilities.isMobile) ...[
          const SizedBox(height: 20),
          const MoreSection(),
        ],
      ],
    );
  }

  /// 构建页面顶部标题区域
  Widget _buildPageHeader(BuildContext context, ColorScheme colorScheme) {
    final bool mobileLandscape = PlatformCapabilities.isMobile && MobileLayout.isLandscape(context);
    final Widget title = Text(
      '全局设置',
      style: (mobileLandscape ? context.headlineSmall : context.headlineMedium)?.copyWith(
        fontWeight: FontWeight.bold,
        letterSpacing: 0.2,
      ),
    );
    final Widget subtitle = Text(
      '调整外观、窗口行为和数据存储',
      style: context.bodyMedium?.copyWith(
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
      ),
    );

    // 横屏标题与说明同行，节省纵向空间
    if (mobileLandscape) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          title,
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: subtitle,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title,
        const SizedBox(height: 8),
        subtitle,
      ],
    );
  }
}
