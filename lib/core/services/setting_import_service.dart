import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';
import 'package:quick_write/core/services/workspace/setting_graph_store.dart';

/// 设定导入文件类型
enum SettingImportKind {
  /// 原格式大纲设定
  setting,
  /// 原格式设定图谱
  graph,
}

/// 按扩展名识别可导入的设定文件
SettingImportKind? settingImportKindOf(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith(GlobalConstants.settingGraphFileExtension)) return SettingImportKind.graph;
  if (lower.endsWith(GlobalConstants.settingFileExtension)) return SettingImportKind.setting;
  return null;
}

/// 设定导入前的检查结果
class SettingImportPreview {
  /// 由文件名推断的设定标题
  final String title;

  /// 是否为设定图谱
  final bool isGraph;

  /// 是否找到同名伴生文件
  final bool hasCompanion;

  /// 伴生文件中引用且实际存在的图片数量
  final int imageCount;

  /// 不影响导入但需提示用户的问题
  final List<String> warnings;

  const SettingImportPreview({
    required this.title,
    required this.isGraph,
    required this.hasCompanion,
    required this.imageCount,
    required this.warnings,
  });

  SettingImportKind get kind => isGraph ? SettingImportKind.graph : SettingImportKind.setting;
}

/// 文件夹导入中的单个设定文件
class SettingFolderImportItem {
  /// 源文件路径
  final String path;

  /// 所属分组名称路径（从顶层到所在分组），空列表表示未分组
  final List<String> groupPath;

  /// 设定标题
  final String title;

  /// 文件类型
  final SettingImportKind kind;

  const SettingFolderImportItem({
    required this.path,
    required this.groupPath,
    required this.title,
    required this.kind,
  });

  bool get isGraph => kind == SettingImportKind.graph;

  /// 分组完整路径显示名
  String get groupLabel => groupPath.join(' / ');

  /// 分组路径唯一键
  String get groupPathKey => groupPath.join('/');
}

/// 文件夹扫描结果
class SettingFolderImportPlan {
  /// 可导入的文件
  final List<SettingFolderImportItem> items;

  /// 跳过项与格式问题说明
  final List<String> warnings;

  const SettingFolderImportPlan({required this.items, required this.warnings});
}

/// 设定导入结果
class SettingImportResult {
  /// 是否成功
  final bool success;

  /// 错误信息
  final String? errorMessage;

  /// 导入后创建的设定项
  final SettingItemModel? item;

  /// 恢复的图片数量
  final int imageCount;

  /// 提示信息
  final List<String> warnings;

  const SettingImportResult({
    required this.success,
    this.errorMessage,
    this.item,
    this.imageCount = 0,
    this.warnings = const [],
  });

  /// 构造失败结果
  factory SettingImportResult.failure(String message) =>
      SettingImportResult(success: false, errorMessage: message);

  /// 附带新建设定项
  SettingImportResult withItem(SettingItemModel value) => SettingImportResult(
        success: success,
        errorMessage: errorMessage,
        item: value,
        imageCount: imageCount,
        warnings: warnings,
      );
}

/// 设定文件导入服务
///
/// 只处理「原格式」导出的 .md 设定文件与 .graph.json 图谱文件，
/// 正文原样写回设定项目录，伴生文件与图片一并恢复。
class SettingImportService {
  SettingImportService._();

  static final SettingImportService instance = SettingImportService._();

  /// 单个设定文件大小上限
  static const int maxFileBytes = 20 * 1024 * 1024;

  /// 检查导出的设定文件，返回预览信息；不可导入时抛出异常
  Future<SettingImportPreview> inspect(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) throw const FormatException('文件不存在');
    final kind = settingImportKindOf(filePath);
    if (kind == null) throw const FormatException('仅支持导入原格式导出的 .md 设定文件或 .graph.json 图谱文件');

    final stat = await file.stat();
    if (stat.size > maxFileBytes) throw const FormatException('文件过大（上限 20MB）');

    String content;
    try {
      content = utf8.decode(await file.readAsBytes());
    } on FormatException {
      throw const FormatException('文件不是有效的 UTF-8 文本');
    }

    final warnings = <String>[];
    final String basePath = _stripImportExtension(filePath);
    final String title = p.basename(basePath);
    int imageCount = 0;
    bool hasCompanion = false;

    if (kind == SettingImportKind.graph) {
      final Set<String> imageNames = _graphImageNames(content, warnings);
      imageCount = await _countExistingImages(filePath, imageNames);
    } else {
      final File companionFile = File('$basePath${BookFolderService.outlineMetaFileSuffix}');
      if (await companionFile.exists()) {
        final Map<String, dynamic> json = await _readJsonMap(companionFile);
        hasCompanion = true;
        if (json['version'] == null) warnings.add('伴生文件缺少版本号，仍按当前版本解析');
        for (final key in const ['keywords', 'links', 'notes']) {
          final value = json[key];
          if (value != null && value is! Map) {
            throw FormatException('伴生文件中 $key 字段格式错误');
          }
        }
        final imageNames = <String>{};
        _collectImageNames(json, imageNames);
        imageCount = await _countExistingImages(filePath, imageNames);
      }
    }

    return SettingImportPreview(
      title: title,
      isGraph: kind == SettingImportKind.graph,
      hasCompanion: hasCompanion,
      imageCount: imageCount,
      warnings: warnings,
    );
  }

  /// 扫描文件夹，按多级子文件夹归组，收集可导入的设定与图谱文件
  Future<SettingFolderImportPlan> scanFolder(String folderPath) async {
    final Directory folder = Directory(folderPath);
    if (!await folder.exists()) throw const FormatException('文件夹不存在');

    final items = <SettingFolderImportItem>[];
    final warnings = <String>[];

    Future<void> collect(Directory dir, List<String> groupPath) async {
      await for (final entity in dir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        if (entity is Directory) {
          await collect(entity, [...groupPath, name]);
          continue;
        }
        if (entity is! File) continue;
        final kind = settingImportKindOf(entity.path);
        if (kind == null) continue;
        final label = p.joinAll([...groupPath, name]);
        try {
          final preview = await inspect(entity.path);
          items.add(SettingFolderImportItem(
            path: entity.path,
            groupPath: groupPath,
            title: preview.title,
            kind: kind,
          ));
          for (final warning in preview.warnings) {
            warnings.add('$label：$warning');
          }
        } on FormatException catch (e) {
          warnings.add('跳过 $label：${e.message}');
        }
      }
    }

    await collect(folder, const []);
    items.sort((a, b) {
      final groupCompare = a.groupPathKey.compareTo(b.groupPathKey);
      if (groupCompare != 0) return groupCompare;
      return a.title.compareTo(b.title);
    });
    return SettingFolderImportPlan(items: items, warnings: warnings);
  }

  /// 把检查通过的文件写入目标设定项
  ///
  /// [targetFilePath] 由 Provider 新建设定项时生成；任一步骤失败时恢复
  /// 本次覆盖的原有文件，并清理本次新建的文件。
  Future<SettingImportResult> apply({
    required String sourceFilePath,
    required String targetFilePath,
  }) async {
    final createdPaths = <String>[];
    final originals = <String, List<int>>{};
    try {
      final kind = await _inspectBeforeApply(sourceFilePath);

      final targetFile = File(targetFilePath);
      if (!await targetFile.parent.exists()) {
        await targetFile.parent.create(recursive: true);
      }

      final String content = await _readUtf8(File(sourceFilePath));
      await _backupIfExists(targetFilePath, originals);
      await targetFile.writeAsString(content);

      int imageCount = 0;
      if (kind == SettingImportKind.graph) {
        imageCount = await _copyImages(
          sourceFilePath: sourceFilePath,
          targetFilePath: targetFilePath,
          names: _graphImageNames(content),
          createdPaths: createdPaths,
          originals: originals,
        );
      } else {
        final String sourceBase = _stripImportExtension(sourceFilePath);
        final File sourceCompanion = File('$sourceBase${BookFolderService.outlineMetaFileSuffix}');
        if (await sourceCompanion.exists()) {
          final Map<String, dynamic> json = await _readJsonMap(sourceCompanion);
          final String targetCompanionPath =
              '${_stripImportExtension(targetFilePath)}${BookFolderService.outlineMetaFileSuffix}';
          await _backupIfExists(targetCompanionPath, originals);
          await File(targetCompanionPath).writeAsString(
            const JsonEncoder.withIndent('  ').convert(json),
          );
          final imageNames = <String>{};
          _collectImageNames(json, imageNames);
          imageCount = await _copyImages(
            sourceFilePath: sourceFilePath,
            targetFilePath: targetFilePath,
            names: imageNames,
            createdPaths: createdPaths,
            originals: originals,
          );
        }
      }

      return SettingImportResult(success: true, imageCount: imageCount);
    } on FormatException catch (e) {
      await _cleanup(createdPaths, originals);
      return SettingImportResult.failure(e.message);
    } catch (e) {
      await _cleanup(createdPaths, originals);
      return SettingImportResult.failure('导入文件失败: $e');
    }
  }

  /// 写入前再做一次基础检查，避免检查与写入之间文件被替换
  Future<SettingImportKind> _inspectBeforeApply(String sourceFilePath) async {
    final file = File(sourceFilePath);
    if (!await file.exists()) throw const FormatException('源文件不存在');
    final kind = settingImportKindOf(sourceFilePath);
    if (kind == null) throw const FormatException('仅支持导入设定或图谱原格式文件');
    final stat = await file.stat();
    if (stat.size > maxFileBytes) throw const FormatException('文件过大（上限 20MB）');
    final content = await _readUtf8(file);
    if (kind == SettingImportKind.graph) _graphImageNames(content);
    return kind;
  }

  /// 从图谱 JSON 中收集图片名，格式错误时抛出异常
  Set<String> _graphImageNames(String content, [List<String>? warnings]) {
    if (content.trim().isEmpty) {
      warnings?.add('图谱文件为空，将导入空图谱');
      return const <String>{};
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException {
      throw const FormatException('图谱文件不是有效的 JSON');
    }
    if (decoded is! Map) throw const FormatException('图谱文件根节点必须是 JSON 对象');
    if (decoded['nodes'] is! List) {
      warnings?.add('图谱文件缺少节点列表，将按空图谱导入');
      return const <String>{};
    }
    return SettingGraphStore.imageFileNamesOf(content);
  }

  /// 统计源目录中实际存在的图片数量
  Future<int> _countExistingImages(String filePath, Set<String> names) async {
    final String? sourceImageDir = BookFolderService.settingImageDirectory(filePath);
    if (sourceImageDir == null) return 0;
    int count = 0;
    for (final name in names) {
      final safeName = _safeFileName(name);
      if (safeName.isEmpty) continue;
      if (await File(p.join(sourceImageDir, safeName)).exists()) {
        count++;
      }
    }
    return count;
  }

  /// 记录被覆盖文件的原始内容，供失败时回滚
  Future<void> _backupIfExists(String path, Map<String, List<int>> originals) async {
    final file = File(path);
    if (await file.exists()) originals[path] = await file.readAsBytes();
  }

  /// 复制伴生（图谱内嵌）文件中引用且实际存在的图片
  Future<int> _copyImages({
    required String sourceFilePath,
    required String targetFilePath,
    required Set<String> names,
    required List<String> createdPaths,
    required Map<String, List<int>> originals,
  }) async {
    if (names.isEmpty) return 0;

    final String? sourceDir = BookFolderService.settingImageDirectory(sourceFilePath);
    final String? targetDir = BookFolderService.settingImageDirectory(targetFilePath);
    if (sourceDir == null || targetDir == null) return 0;

    int copied = 0;
    for (final name in names) {
      final safeName = _safeFileName(name);
      if (safeName.isEmpty) continue;
      final File source = File(p.join(sourceDir, safeName));
      if (!await source.exists()) continue;
      await Directory(targetDir).create(recursive: true);
      final String targetPath = p.join(targetDir, safeName);
      if (!await File(targetPath).exists()) createdPaths.add(targetPath);
      await _backupIfExists(targetPath, originals);
      await source.copy(targetPath);
      copied++;
    }
    return copied;
  }

  /// 递归收集伴生 JSON 中的图片文件名
  void _collectImageNames(dynamic node, Set<String> result) {
    if (node is Map) {
      final dynamic image = node['image'];
      if (image is String && image.isNotEmpty) result.add(image);
      for (final value in node.values) {
        _collectImageNames(value, result);
      }
    } else if (node is List) {
      for (final value in node) {
        _collectImageNames(value, result);
      }
    }
  }

  /// 读取并解析 JSON 对象，格式非法时抛出异常
  Future<Map<String, dynamic>> _readJsonMap(File file) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(await _readUtf8(file));
    } on FormatException {
      throw const FormatException('伴生文件不是有效的 JSON');
    }
    if (decoded is! Map) throw const FormatException('伴生文件根节点必须是 JSON 对象');
    return Map<String, dynamic>.from(decoded);
  }

  /// 严格按 UTF-8 读取文本
  Future<String> _readUtf8(File file) async => utf8.decode(await file.readAsBytes());

  /// 去除设定或图谱文件扩展名
  String _stripImportExtension(String path) {
    final kind = settingImportKindOf(path);
    final extension = kind == SettingImportKind.graph
        ? GlobalConstants.settingGraphFileExtension
        : GlobalConstants.settingFileExtension;
    return path.toLowerCase().endsWith(extension) ? path.substring(0, path.length - extension.length) : path;
  }

  /// 仅保留文件名，避免伴生字段造成路径越界
  String _safeFileName(String name) => name.split(RegExp(r'[\\/]')).last.trim();

  /// 失败时恢复被覆盖文件，并移除本次新建的文件
  Future<void> _cleanup(List<String> paths, Map<String, List<int>> originals) async {
    for (final path in paths.reversed) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 清理失败不影响错误提示
      }
    }
    for (final entry in originals.entries) {
      try {
        await File(entry.key).writeAsBytes(entry.value);
      } catch (_) {
        // 回滚失败不影响错误提示
      }
    }
  }
}
