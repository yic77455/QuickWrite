import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/cloud_sync_provider.dart';
import 'package:quick_write/core/router/router.dart';
import 'package:quick_write/core/services/cloud_sync/sync_conflict_resolver.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/pages/home/cloud_sync/widgets/sync_conflict_dialog.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 云同步 - 数据管理分组
///
/// 提供冲突文件处理与云端数据清理操作
class CloudManageSection extends StatefulWidget {
  const CloudManageSection({super.key});

  @override
  State<CloudManageSection> createState() => _CloudManageSectionState();
}

class _CloudManageSectionState extends State<CloudManageSection> {
  /// 当前存在的冲突副本数量
  int _conflictCount = 0;

  @override
  void initState() {
    super.initState();
    _loadConflictCount();
  }

  /// 统计本机当前存在的冲突副本
  Future<void> _loadConflictCount() async {
    final copies = await SyncConflictResolver.findAll();
    if (!mounted) return;
    setState(() => _conflictCount = copies.length);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CloudSyncProvider>();
    final colorScheme = Theme.of(context).colorScheme;

    return SettingSectionCard(
      title: '数据管理',
      children: [
        _buildConflictTile(context, colorScheme),
        _buildClearCloudTile(context, provider),
      ],
    );
  }

  /// 查看冲突文件：列出本机全部冲突副本并处理
  Widget _buildConflictTile(BuildContext context, ColorScheme colorScheme) {
    return SettingTile(
      icon: Icons.compare_arrows_outlined,
      title: '查看冲突文件',
      subtitle: _conflictCount == 0
          ? '查看并管理同步产生的冲突副本'
          : '发现 $_conflictCount 个冲突副本，可对比、替换或删除',
      accentColor: _conflictCount > 0 ? colorScheme.tertiary : null,
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: _openConflicts,
    );
  }

  /// 打开冲突文件弹窗，关闭后刷新数量
  Future<void> _openConflicts() async {
    final copies = await SyncConflictResolver.findAll();
    if (!mounted) return;

    await showSyncConflictDialog(
      appNavigatorKey,
      copies,
      title: '冲突文件',
      historical: true,
    );
    if (!mounted) return;
    await _loadConflictCount();
  }

  /// 清空云端数据：删除云端存储的全部同步数据
  Widget _buildClearCloudTile(
    BuildContext context,
    CloudSyncProvider provider,
  ) {
    return SettingTile(
      icon: Icons.delete_forever_outlined,
      title: '清空云端数据',
      subtitle: '删除云端存储的全部同步数据，不影响本地文件',
      accentColor: Theme.of(context).colorScheme.error,
      enabled: provider.isConnected && !provider.isBusy,
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: () => _confirmClearCloudData(context, provider),
    );
  }

  /// 显示清空云端数据的确认对话框
  void _confirmClearCloudData(
    BuildContext context,
    CloudSyncProvider provider,
  ) {
    showConfirmDialog(
      context: context,
      title: '清空云端数据',
      description: '将删除云端存储的全部同步数据，此操作不可恢复，是否继续？',
      type: ConfirmType.delete,
      confirmText: '清除',
      cancelText: '取消',
      onConfirm: () => _clearCloudData(context, provider),
    );
  }

  /// 执行清空云端数据并提示结果
  Future<void> _clearCloudData(
    BuildContext context,
    CloudSyncProvider provider,
  ) async {
    final result = await provider.clearRemoteData();
    if (!context.mounted) return;
    SnackBarService.show(context, result.message);
  }
}
