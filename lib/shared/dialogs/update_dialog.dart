import 'package:flutter/material.dart';
import 'package:quick_write/core/services/update_service.dart';
import 'package:quick_write/core/utils/android_native.dart';
import 'package:quick_write/core/utils/file_explorer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/core/utils/url_opener.dart';
import 'package:quick_write/shared/markdown/markdown_style.dart';
import 'package:quick_write/shared/markdown/markdown_view.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 检查更新对话框
///
/// 打开后自动向更新源查询最新版本，并按结果切换展示：
/// 检查中、已是最新、发现新版本、下载中、下载完成、检查失败
class UpdateDialog {
  UpdateDialog._();

  /// 打开检查更新对话框
  ///
  /// [currentVersion] 为当前应用版本号
  static Future<void> show(
    BuildContext context, {
    required String currentVersion,
  }) {
    return showDialogBase(
      context: context,
      title: '检查更新',
      width: 440,
      height: 440,
      adaptiveHeight: true,
      // 各阶段均有操作按钮，关闭入口统一交由内容的 PopScope 控制
      showCloseButton: false,
      content: _UpdateDialogContent(currentVersion: currentVersion),
    );
  }
}

/// 对话框的当前阶段
enum _UpdateStage {
  checking,
  upToDate,
  available,
  downloading,
  downloaded,
  failed,
}

/// 检查更新对话框的内容区域
class _UpdateDialogContent extends StatefulWidget {
  const _UpdateDialogContent({required this.currentVersion});

  /// 当前应用版本号
  final String currentVersion;

  @override
  State<_UpdateDialogContent> createState() => _UpdateDialogContentState();
}

class _UpdateDialogContentState extends State<_UpdateDialogContent> {
  /// 当前所处的阶段
  _UpdateStage _stage = _UpdateStage.checking;

  /// 检查结果
  UpdateCheckResult? _result;

  /// 失败原因
  String? _errorMessage;

  /// 下载进度（0~1，总大小未知时为 null）
  double? _progress;

  /// 下载完成后的本地路径
  String? _savedPath;

  /// 当前下载任务的中止令牌
  UpdateCancelToken? _cancelToken;

  /// 安装程序是否正在启动，结果未确定前不展示失败提示
  bool _installerLaunching = false;

  /// 安装程序是否已成功启动
  bool _installerLaunched = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  // ================= 业务流程 =================

  /// 向更新源查询最新版本
  Future<void> _check() async {
    setState(() {
      _stage = _UpdateStage.checking;
      _errorMessage = null;
    });

    // 版本号读不到时不能拿空串去比较：任何发布版本都会被判定为「有新版本」
    if (widget.currentVersion.isEmpty || widget.currentVersion == '0.0.0') {
      setState(() {
        _stage = _UpdateStage.failed;
        _errorMessage = '无法读取当前版本号，请前往发布页手动查看最新版本。';
      });
      return;
    }

    try {
      final result = await UpdateService.checkForUpdate(widget.currentVersion);
      if (!mounted) return;
      setState(() {
        _result = result;
        _stage = result.hasUpdate
            ? _UpdateStage.available
            : _UpdateStage.upToDate;
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.failed;
        _errorMessage = e.message;
      });
    }
  }

  /// 下载当前平台对应的安装包，完成后自动启动安装程序
  Future<void> _download() async {
    final asset = _result?.asset;
    if (asset == null) return;

    final cancelToken = UpdateCancelToken();
    setState(() {
      _stage = _UpdateStage.downloading;
      _progress = 0;
      _cancelToken = cancelToken;
    });

    try {
      final path = await UpdateService.downloadAsset(
        asset,
        cancelToken: cancelToken,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      final autoLaunch =
          !PlatformCapabilities.isAndroid && _isInstaller(asset.name);
      setState(() {
        _stage = _UpdateStage.downloaded;
        _savedPath = path;
        _installerLaunched = false;
        _installerLaunching = autoLaunch;
      });

      // 桌面端下载的是可运行安装包时直接拉起安装程序，省去用户手动查找；
      // 安卓端拉起安装程序需先取得「安装未知应用」授权，改由「立即安装」按钮触发
      if (autoLaunch) {
        await _launchInstaller();
      }
    } on UpdateCancelledException {
      if (!mounted) return;
      setState(() => _stage = _UpdateStage.available);
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.failed;
        _errorMessage = e.message;
      });
    }
  }

  /// 中止正在进行的下载
  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  /// 拉起安装程序安装已下载的安装包
  ///
  /// 桌面端用系统默认程序打开安装包；安卓端需先确认「安装未知应用」授权，
  /// 未授权时引导用户前往系统设置开启后再回到本对话框发起安装
  Future<void> _launchInstaller() async {
    final path = _savedPath;
    if (path == null) return;

    if (mounted) {
      setState(() {
        _installerLaunching = true;
        _installerLaunched = false;
      });
    }

    try {
      if (PlatformCapabilities.isAndroid) {
        if (!await AndroidNative.canInstallPackages()) {
          await AndroidNative.openInstallPermissionSettings();
          if (mounted) {
            SnackBarService.show(context, '请先允许「快码字」安装未知应用，返回后可再次点击「立即安装」');
          }
          return;
        }

        final success = await AndroidNative.installApk(path);
        if (!mounted) return;
        setState(() => _installerLaunched = success);
        return;
      }

      final launched = await UrlOpener.open(path);

      // Linux 上 xdg-open 依赖 .deb 的 MIME 关联，部分系统没有注册处理程序会直接失败；
      // 此时退回到文件管理器，让用户双击安装包手动完成安装
      if (!launched && PlatformCapabilities.isLinux) {
        final revealed = await FileExplorer.revealAll([path]);
        if (revealed && mounted) {
          SnackBarService.show(context, '未能自动启动安装程序，已打开所在文件夹，请双击安装包完成安装');
        }
      }

      if (!mounted) return;
      setState(() => _installerLaunched = launched);
    } finally {
      if (mounted) setState(() => _installerLaunching = false);
    }
  }

  /// 判断下载的文件是否为可直接运行的安装程序
  bool _isInstaller(String fileName) {
    const extensions = [
      '.exe',
      '.msi',
      '.dmg',
      '.pkg',
      '.appimage',
      '.deb',
      '.rpm',
      '.apk',
    ];
    final lowerName = fileName.toLowerCase();
    return extensions.any(lowerName.endsWith);
  }

  /// 在浏览器中打开版本发布页
  Future<void> _openReleasePage() async {
    await UrlOpener.open(_result?.releaseUrl ?? UpdateService.releasesPageUrl);
  }

  /// 在文件管理器中定位已下载的安装包
  Future<void> _revealDownloadedFile() async {
    final path = _savedPath;
    if (path == null) return;
    final success = await FileExplorer.revealAll([path]);
    if (!mounted) return;
    if (!success) {
      SnackBarService.show(context, '打开所在文件夹失败：$path');
    }
  }

  // ================= 界面构建 =================

  @override
  Widget build(BuildContext context) {
    // 下载过程中拦截关闭操作，避免误触关闭后丢失进度与完成提示
    return PopScope(
      canPop: _stage != _UpdateStage.downloading,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        SnackBarService.show(context, '安装包正在下载中，请稍候或点击「取消下载」');
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: switch (_stage) {
          _UpdateStage.checking => _buildChecking(context),
          _UpdateStage.upToDate => _buildUpToDate(context),
          _UpdateStage.available => _buildAvailable(context),
          _UpdateStage.downloading => _buildDownloading(context),
          _UpdateStage.downloaded => _buildDownloaded(context),
          _UpdateStage.failed => _buildFailed(context),
        },
      ),
    );
  }

  /// 检查中
  Widget _buildChecking(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: 16),
          Text('正在检查更新…', style: context.bodyMedium),
        ],
      ),
    );
  }

  /// 已是最新版本
  Widget _buildUpToDate(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.check_circle_outline_rounded,
          size: 40,
          color: colorScheme.primary,
        ),
        const SizedBox(height: 14),
        Text(
          '当前已是最新版本',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          'v${widget.currentVersion}',
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: _openReleasePage, child: const Text('前往发布页')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _check, child: const Text('重新检查')),
          ],
        ),
      ],
    );
  }

  /// 发现新版本
  Widget _buildAvailable(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final result = _result!;
    final asset = result.asset;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.new_releases_outlined,
              size: 22,
              color: colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '发现新版本 v${result.latestVersion}',
                style: context.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '当前版本 v${widget.currentVersion}',
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),

        // 更新说明
        if (result.releaseNotes.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildReleaseNotes(context, result.releaseNotes),
        ],
        const SizedBox(height: 18),

        // 下载入口：优先下载适配当前平台的安装包
        if (asset != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  asset.size > 0
                      ? '安装包大小 ${_formatSize(asset.size)}'
                      : asset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _download,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('下载安装包'),
              ),
            ],
          )
        else ...[
          Text(
            '未找到适配当前平台的安装包，请前往发布页手动下载。',
            style: context.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _openReleasePage,
              child: const Text('前往发布页'),
            ),
          ),
        ],
      ],
    );
  }

  /// 更新说明：按 GitHub Release 正文的 Markdown 渲染
  Widget _buildReleaseNotes(BuildContext context, String markdown) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final body = context.bodySmall ?? const TextStyle(fontSize: 12);
    final heading = body.copyWith(fontWeight: FontWeight.w600);

    final QwMarkdownStyle style = QwMarkdownStyle.fromTheme(theme).copyWith(
      paragraph: body,
      h1: heading.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
      h2: heading.copyWith(fontSize: 13),
      h3: heading,
      h4: heading,
      h5: heading,
      h6: heading,
      emphasis: body.copyWith(fontStyle: FontStyle.italic),
      strong: body.copyWith(fontWeight: FontWeight.w600),
      codeSpan: body.copyWith(
        fontFamily: 'monospace',
        fontSize: 11,
        backgroundColor: colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.7,
        ),
      ),
      codeBlock: body.copyWith(
        fontFamily: 'monospace',
        fontSize: 11,
        height: 1.45,
      ),
      blockquote: body.copyWith(color: colorScheme.onSurfaceVariant),
      tableHead: body.copyWith(fontSize: 11, fontWeight: FontWeight.w600),
      tableBody: body.copyWith(fontSize: 11),
      link: body.copyWith(color: colorScheme.primary),
      bullet: body,
      blockSpacing: 6,
      blockquotePadding: const EdgeInsets.only(left: 8),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: colorScheme.primary, width: 2)),
      ),
      tableBorder: TableBorder.all(
        color: colorScheme.outlineVariant,
        width: 0.5,
      ),
      tableCellPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 160),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        child: QwMarkdownView(
          source: markdown,
          style: style,
          onTapLink: (String href) => UrlOpener.open(href),
        ),
      ),
    );
  }

  /// 下载中
  Widget _buildDownloading(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final progress = _progress;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '正在下载安装包…',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          _result?.asset?.name ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                progress == null
                    ? '下载中…'
                    : '${(progress * 100).toStringAsFixed(0)}%',
                style: context.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(onPressed: _cancelDownload, child: const Text('取消下载')),
          ],
        ),
      ],
    );
  }

  /// 下载完成
  Widget _buildDownloaded(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final path = _savedPath ?? '';
    final assetName = _result?.asset?.name ?? '';
    final isInstaller = _isInstaller(assetName);
    final isAndroid = PlatformCapabilities.isAndroid;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.check_circle_outline_rounded,
              size: 22,
              color: colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Text(
              '下载完成',
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _installerLaunching
              ? '正在启动安装程序…'
              : _installerLaunched
              ? (PlatformCapabilities.isLinux
                    ? '已启动安装程序，请在应用中心完成安装；安装后请重新启动「快码字」。'
                    : '已启动安装程序，请按提示完成安装。')
              : isInstaller
              ? (isAndroid ? '安装包已下载完成，点击「立即安装」完成更新。' : '安装程序启动失败，可手动打开或前往文件夹。')
              : '免安装包下载完成，解压后即可使用。',
          style: context.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        // 移动端的安装包存放在应用私有目录，展示路径对用户没有意义，不展示
        if (!PlatformCapabilities.isMobile) ...[
          const SizedBox(height: 4),
          SelectableText(
            path,
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // 打开所在文件夹依赖桌面文件管理器，移动端不提供该入口
            if (!PlatformCapabilities.isMobile)
              OutlinedButton.icon(
                onPressed: _revealDownloadedFile,
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('打开所在文件夹'),
              ),
            if (isInstaller) ...[
              if (!PlatformCapabilities.isMobile) const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _installerLaunching ? null : _launchInstaller,
                icon: Icon(
                  isAndroid
                      ? Icons.install_mobile_outlined
                      : Icons.install_desktop_outlined,
                  size: 18,
                ),
                label: Text(isAndroid ? '立即安装' : '打开安装程序'),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// 检查或下载失败
  Widget _buildFailed(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 22,
              color: colorScheme.error,
            ),
            const SizedBox(width: 8),
            Text(
              '检查更新失败',
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _errorMessage ?? '请稍后重试',
          style: context.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: _openReleasePage, child: const Text('前往发布页')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _check, child: const Text('重试')),
          ],
        ),
      ],
    );
  }

  /// 将字节数格式化为可读大小
  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
