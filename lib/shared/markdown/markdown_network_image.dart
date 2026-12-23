import 'dart:async';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Markdown 网络图片加载器，避免无超时的请求卡死在全局 ImageCache 中
class MarkdownNetworkImageProvider
    extends ImageProvider<MarkdownNetworkImageProvider> {
  const MarkdownNetworkImageProvider(
    this.url, {
    this.cacheWidth = 640,
    this.cacheHeight,
    this.headers,
  });

  final String url;
  final int? cacheWidth;
  final int? cacheHeight;
  final Map<String, String>? headers;

  static const Duration _connectTimeout = Duration(seconds: 10);
  static const Duration _receiveTimeout = Duration(seconds: 15);
  static const Duration _totalTimeout = Duration(seconds: 20);

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: _connectTimeout,
      receiveTimeout: _receiveTimeout,
      responseType: ResponseType.bytes,
      followRedirects: true,
      maxRedirects: 5,
      validateStatus: (int? status) =>
          status != null && status >= 200 && status < 300,
      headers: const <String, String>{
        // 浏览器 UA 可减少图床对 Dart 默认 UA 的防盗链拦截
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
      },
    ),
  );

  @override
  Future<MarkdownNetworkImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<MarkdownNetworkImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    MarkdownNetworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final CancelToken cancelToken = CancelToken();
    final ImageStreamCompleter completer = _CancellableImageStreamCompleter(
      codec: _loadCodec(key, cancelToken, decode),
      scale: 1.0,
      debugLabel: key.url,
      onCancel: () => cancelToken.cancel('disposed'),
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('Image url', key.url),
      ],
    );
    // 出错时按真实缓存键清除 ImageCache 中的 pending 项，避免后续复用失败流
    completer.addEphemeralErrorListener((
      Object exception,
      StackTrace? stackTrace,
    ) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
    });
    return completer;
  }

  Future<ui.Codec> _loadCodec(
    MarkdownNetworkImageProvider key,
    CancelToken cancelToken,
    ImageDecoderCallback decode,
  ) async {
    try {
      final Response<List<int>> response = await _dio
          .get<List<int>>(
            key.url,
            options: Options(
              responseType: ResponseType.bytes,
              headers: key.headers,
            ),
            cancelToken: cancelToken,
          )
          .timeout(
            _totalTimeout,
            onTimeout: () {
              cancelToken.cancel('timeout');
              throw TimeoutException('图片加载超时', _totalTimeout);
            },
          );
      final List<int>? data = response.data;
      if (data == null || data.isEmpty) {
        throw Exception('网络图片为空: ${key.url}');
      }
      final Uint8List bytes = data is Uint8List
          ? data
          : Uint8List.fromList(data);
      final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
        bytes,
      );
      return await decode(
        buffer,
        getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
          int? width = key.cacheWidth;
          int? height = key.cacheHeight;
          if (width != null && width > intrinsicWidth) width = intrinsicWidth;
          if (height != null && height > intrinsicHeight) {
            height = intrinsicHeight;
          }
          return ui.TargetImageSize(width: width, height: height);
        },
      );
    } catch (_) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other.runtimeType != runtimeType) return false;
    return other is MarkdownNetworkImageProvider &&
        other.url == url &&
        other.cacheWidth == cacheWidth &&
        other.cacheHeight == cacheHeight &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode =>
      Object.hash(url, cacheWidth, cacheHeight, headers?.hashCode);
}

class _CancellableImageStreamCompleter extends MultiFrameImageStreamCompleter {
  _CancellableImageStreamCompleter({
    required super.codec,
    required super.scale,
    required this.onCancel,
    super.debugLabel,
    super.informationCollector,
  });

  final VoidCallback onCancel;
  bool _cancelled = false;

  @override
  void onDisposed() {
    if (!_cancelled) {
      _cancelled = true;
      onCancel();
    }
    super.onDisposed();
  }
}

/// Markdown 行内网络图片：带加载占位、有限次自动重试与手动点击重试
class MarkdownNetworkImage extends StatefulWidget {
  const MarkdownNetworkImage({
    super.key,
    required this.src,
    required this.alt,
    required this.fallbackStyle,
    this.reloadVersion = 0,
    this.maxWidth = 320,
    this.maxHeight = 240,
    this.cacheWidth = 640,
  });

  final String src;
  final String alt;
  final TextStyle fallbackStyle;

  /// 源码变更版本号：变化时若处于失败态则重新尝试加载
  final int reloadVersion;
  final double maxWidth;
  final double maxHeight;
  final int cacheWidth;

  @override
  State<MarkdownNetworkImage> createState() => _MarkdownNetworkImageState();
}

class _MarkdownNetworkImageState extends State<MarkdownNetworkImage> {
  static const int _maxAutoRetries = 2;

  late MarkdownNetworkImageProvider _provider;
  int _attempt = 0;
  int _autoRetryCount = 0;
  bool _failed = false;
  bool _errorQueued = false;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    _provider = _createProvider();
  }

  @override
  void didUpdateWidget(covariant MarkdownNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.src != widget.src) {
      _retryTimer?.cancel();
      _provider = _createProvider();
      _autoRetryCount = 0;
      _failed = false;
      _errorQueued = false;
      _attempt++;
    } else if (widget.reloadVersion != oldWidget.reloadVersion && _failed) {
      _startAttempt(resetBudget: true);
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  MarkdownNetworkImageProvider _createProvider() {
    return MarkdownNetworkImageProvider(
      widget.src,
      cacheWidth: widget.cacheWidth,
    );
  }

  void _handleImageError(Object error) {
    if (_errorQueued || _failed) return;
    _errorQueued = true;
    final int attempt = _attempt;
    // errorBuilder 在 build 期间触发，推迟到微任务中更新状态
    scheduleMicrotask(() {
      if (!mounted || attempt != _attempt) return;
      setState(() => _failed = true);
      _scheduleAutoRetry(error);
    });
  }

  void _scheduleAutoRetry(Object error) {
    if (!_isRetryable(error) || _autoRetryCount >= _maxAutoRetries) return;
    final Duration delay = Duration(milliseconds: 600 << _autoRetryCount);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (!mounted || !_failed) return;
      _startAttempt(resetBudget: false);
    });
  }

  void _startAttempt({required bool resetBudget}) {
    _retryTimer?.cancel();
    // 先清掉旧缓存条目，确保重试真正发起新请求
    PaintingBinding.instance.imageCache.evict(_provider);
    if (!mounted) return;
    setState(() {
      _autoRetryCount = resetBudget ? 0 : _autoRetryCount + 1;
      _failed = false;
      _errorQueued = false;
      _attempt++;
    });
  }

  static bool _isRetryable(Object error) {
    if (error is TimeoutException) return true;
    if (error is DioException) {
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.connectionError) {
        return true;
      }
      final int? status = error.response?.statusCode;
      return status == null || status == 429 || status >= 500;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return _buildError();
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: widget.maxWidth,
        maxHeight: widget.maxHeight,
      ),
      child: Image(
        key: ValueKey<int>(_attempt),
        image: _provider,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame != null || wasSynchronouslyLoaded) return child;
          return _buildLoading();
        },
        errorBuilder: (context, error, stackTrace) {
          _handleImageError(error);
          return _buildLoading();
        },
      ),
    );
  }

  Widget _buildLoading() {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      width: widget.maxWidth.clamp(96, 200),
      height: widget.maxHeight.clamp(56, 112),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: scheme.primary.withValues(alpha: 0.8),
        ),
      ),
    );
  }

  Widget _buildError() {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '图片加载失败，点击重试',
      child: GestureDetector(
        onTap: () => _startAttempt(resetBudget: true),
        child: Container(
          constraints: BoxConstraints(maxWidth: widget.maxWidth, minWidth: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.broken_image_outlined,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  widget.alt.isEmpty ? '[图片]' : widget.alt,
                  style: widget.fallbackStyle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.refresh_rounded, size: 15, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}
