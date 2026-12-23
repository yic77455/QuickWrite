import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:ui' as ui;
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/android_native.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:win32/win32.dart';

/// 剪贴板内容快照
class RichClipboardContent {
  const RichClipboardContent({this.text, this.html});

  /// 纯文本内容
  final String? text;

  /// HTML 片段（null 表示剪贴板不含富文本）
  final String? html;

  /// 是否没有任何内容
  bool get isEmpty =>
      (text == null || text!.isEmpty) && (html == null || html!.isEmpty);
}

/// 自定义格式剪贴板内容
class CustomClipboardContent {
  const CustomClipboardContent({
    this.text,
    this.customData,
    this.html,
    this.sourceUrl,
    this.hasImage = false,
    this.imageFilePaths = const <String>[],
  });

  /// 纯文本内容
  final String? text;

  /// 自定义格式内容（不存在时为 null）
  final String? customData;

  /// HTML 富文本片段（不存在时为 null）
  final String? html;

  /// HTML 来源网页地址（CF_HTML 的 SourceURL 字段）
  final String? sourceUrl;

  /// 剪贴板是否包含可直接读取的位图图片
  final bool hasImage;

  /// 剪贴板文件列表中的图片文件路径
  final List<String> imageFilePaths;
}

/// 富文本剪贴板服务
///
/// Windows 下通过系统 "HTML Format" 格式读写，
/// 安卓下通过原生剪贴板的 `text/html` 读写，
/// macOS 下通过原生通道读写剪贴板的 `public.html` 类型，
/// 其他平台退回 [Clipboard] 的纯文本能力。
class RichClipboard {
  RichClipboard._();

  /// macOS 富文本剪贴板通道，与原生层保持一致
  static const MethodChannel _macOSChannel = MethodChannel(
    'quick_write/rich_clipboard',
  );

  /// 纯文本剪贴板格式标识
  static const int _cfUnicodeText = 13;

  /// 可移动全局内存标志
  static const int _gmemMovable = 0x0002;

  /// Windows HTML 剪贴板格式名
  static const String _htmlFormatName = 'HTML Format';

  /// 缓存的 HTML 剪贴板格式 ID（0 表示尚未注册）
  static int _htmlFormatId = 0;

  /// 缓存的自定义剪贴板格式 ID
  static final Map<String, int> _customFormatIds = <String, int>{};

  /// 写入剪贴板
  ///
  /// [htmlFragment] 非空时优先写入纯文本与 HTML，
  /// 写入失败或平台不支持时仅写入纯文本。
  static Future<void> write({
    required String plainText,
    String? htmlFragment,
  }) async {
    if (htmlFragment != null && htmlFragment.isNotEmpty) {
      if (PlatformCapabilities.isWindows &&
          await _writeWithHtml(plainText, htmlFragment)) {
        return;
      }
      if (PlatformCapabilities.isAndroid &&
          await AndroidNative.writeClipboardHtml(
            text: plainText,
            html: htmlFragment,
          )) {
        return;
      }
      if (PlatformCapabilities.isMacOS &&
          await _writeWithHtmlMacOS(plainText, htmlFragment)) {
        return;
      }
    }
    await Clipboard.setData(ClipboardData(text: plainText));
  }

  /// 读取剪贴板内容
  ///
  /// 同时返回纯文本与（Windows / 安卓 / macOS 下的）HTML 片段。
  static Future<RichClipboardContent> read() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);

    String? html;
    if (PlatformCapabilities.isWindows) {
      html = await _readHtml();
    } else if (PlatformCapabilities.isAndroid) {
      html = await AndroidNative.readClipboardHtml();
    } else if (PlatformCapabilities.isMacOS) {
      html = await _readHtmlMacOS();
    }

    return RichClipboardContent(text: data?.text, html: html);
  }

  /// 同时写入纯文本与自定义私有格式；不支持或写入失败时退回纯文本并返回 false
  static Future<bool> writeCustom({
    required String plainText,
    required String customType,
    required String customData,
  }) async {
    if (PlatformCapabilities.isWindows &&
        await _writeCustomWin32(plainText, customType, customData)) {
      return true;
    }
    if (PlatformCapabilities.isAndroid &&
        await AndroidNative.writeClipboardCustom(
          text: plainText,
          customType: customType,
          customData: customData,
        )) {
      return true;
    }
    if (PlatformCapabilities.isMacOS &&
        await _writeCustomMacOS(plainText, customType, customData)) {
      return true;
    }
    await Clipboard.setData(ClipboardData(text: plainText));
    return false;
  }

  /// 同时读取纯文本与指定自定义私有格式
  static Future<CustomClipboardContent> readCustom(String customType) async {
    if (PlatformCapabilities.isWindows) {
      return _readCustomWin32(customType);
    }
    if (PlatformCapabilities.isAndroid) {
      final map = await AndroidNative.readClipboardCustom(customType);
      return CustomClipboardContent(
        text: map['text'] as String?,
        customData: map['custom'] as String?,
        html: map['html'] as String?,
        hasImage: map['hasImage'] == true,
      );
    }
    if (PlatformCapabilities.isMacOS) {
      return _readCustomMacOS(customType);
    }
    final RichClipboardContent rich = await read();
    return CustomClipboardContent(text: rich.text, html: rich.html);
  }

  /// 读取剪贴板中的位图图片字节（优先原格式，必要时转为 PNG），无图片或读取失败返回 null
  static Future<Uint8List?> readImageBytes() async {
    if (PlatformCapabilities.isWindows) {
      return _readImageWin32();
    }
    if (PlatformCapabilities.isAndroid) {
      return AndroidNative.readClipboardImage();
    }
    if (PlatformCapabilities.isMacOS) {
      try {
        final raw = await _macOSChannel.invokeMethod<dynamic>('readImage');
        if (raw is Uint8List && raw.isNotEmpty) return raw;
      } catch (e) {
        debugPrint('读取 macOS 剪贴板图片失败: $e');
      }
    }
    return null;
  }

  // ================= Windows 实现 =================

  /// 获取 HTML 剪贴板格式 ID
  static int get _htmlFormat {
    if (_htmlFormatId == 0) {
      final Pointer<Utf16> name = _htmlFormatName.toNativeUtf16();
      try {
        _htmlFormatId = RegisterClipboardFormat(name);
      } finally {
        malloc.free(name);
      }
    }
    return _htmlFormatId;
  }

  /// 同时写入纯文本与 HTML，失败时重试以避开剪贴板被其他程序占用的情况
  static Future<bool> _writeWithHtml(
    String plainText,
    String htmlFragment,
  ) async {
    final List<int> htmlBytes = utf8.encode(_buildCfHtml(htmlFragment));
    for (var attempt = 0; attempt < 5; attempt++) {
      if (_writeFormats(plainText, htmlBytes)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return false;
  }

  /// 在已打开的剪贴板中写入两种格式
  static bool _writeFormats(String plainText, List<int> htmlBytes) {
    if (OpenClipboard(0) == 0) return false;
    try {
      if (EmptyClipboard() == 0) return false;

      // 纯文本：UTF-16LE，末尾补空字符
      final Pointer textMemory = GlobalAlloc(
        _gmemMovable,
        (plainText.length + 1) * 2,
      );
      if (textMemory.address == 0) return false;
      final Pointer<Uint16> textPointer = GlobalLock(textMemory).cast<Uint16>();
      if (textPointer.address == 0) {
        GlobalFree(textMemory);
        return false;
      }
      for (var i = 0; i < plainText.length; i++) {
        textPointer[i] = plainText.codeUnitAt(i);
      }
      textPointer[plainText.length] = 0;
      GlobalUnlock(textMemory);
      if (SetClipboardData(_cfUnicodeText, textMemory.address) == 0) {
        GlobalFree(textMemory);
        return false;
      }

      // HTML：UTF-8 编码的 CF_HTML 数据
      final Pointer htmlMemory = GlobalAlloc(_gmemMovable, htmlBytes.length);
      if (htmlMemory.address == 0) return false;
      final Pointer<Uint8> htmlPointer = GlobalLock(htmlMemory).cast<Uint8>();
      if (htmlPointer.address == 0) {
        GlobalFree(htmlMemory);
        return false;
      }
      for (var i = 0; i < htmlBytes.length; i++) {
        htmlPointer[i] = htmlBytes[i];
      }
      GlobalUnlock(htmlMemory);
      if (SetClipboardData(_htmlFormat, htmlMemory.address) == 0) {
        GlobalFree(htmlMemory);
        return false;
      }
      return true;
    } finally {
      CloseClipboard();
    }
  }

  /// 读取 HTML 剪贴板内容并提取片段部分
  static Future<String?> _readHtml() async {
    final int format = _htmlFormat;
    if (format == 0 || IsClipboardFormatAvailable(format) == 0) return null;

    for (var attempt = 0; attempt < 5; attempt++) {
      final String? html = _readHtmlOnce(format);
      if (html != null) return html;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return null;
  }

  /// 单次读取 HTML 剪贴板数据
  static String? _readHtmlOnce(int format) {
    if (OpenClipboard(0) == 0) return null;
    try {
      final int handle = GetClipboardData(format);
      if (handle == 0) return null;

      final Pointer<Uint8> pointer = Pointer<Uint8>.fromAddress(handle);
      final int size = GlobalSize(pointer);
      if (size <= 0) return null;

      final Pointer locked = GlobalLock(pointer);
      if (locked.address == 0) return null;
      try {
        // 在解锁前复制数据，避免指针失效
        final List<int> bytes = locked.cast<Uint8>().asTypedList(size).toList();
        return _extractFragment(bytes);
      } finally {
        GlobalUnlock(pointer);
      }
    } finally {
      CloseClipboard();
    }
  }

  /// 从 CF_HTML 数据中提取 HTML 片段
  ///
  /// 头部偏移量按字节计算，需在原始字节上截取后再解码。
  static String? _extractFragment(List<int> bytes) {
    if (bytes.isEmpty) return null;

    final int headerLength = bytes.length > 1024 ? 1024 : bytes.length;
    final String header = latin1.decode(bytes.sublist(0, headerLength));
    final RegExpMatch? startMatch = RegExp(
      r'StartFragment:\s*(\d+)',
    ).firstMatch(header);
    final RegExpMatch? endMatch = RegExp(
      r'EndFragment:\s*(\d+)',
    ).firstMatch(header);

    if (startMatch != null && endMatch != null) {
      final int start = int.parse(startMatch.group(1)!);
      final int end = int.parse(endMatch.group(1)!);
      if (start < end && end <= bytes.length) {
        return utf8.decode(bytes.sublist(start, end), allowMalformed: true);
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  // ================= Windows 自定义格式实现 =================

  static int _customFormatId(String customType) {
    return _customFormatIds.putIfAbsent(customType, () {
      final Pointer<Utf16> name = customType.toNativeUtf16();
      try {
        return RegisterClipboardFormat(name);
      } finally {
        malloc.free(name);
      }
    });
  }

  static Future<bool> _writeCustomWin32(
    String plainText,
    String customType,
    String customData,
  ) async {
    final int format = _customFormatId(customType);
    if (format == 0) return false;
    final List<int> customBytes = utf8.encode(customData);
    for (var attempt = 0; attempt < 5; attempt++) {
      if (_writeCustomFormats(plainText, format, customBytes)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return false;
  }

  static bool _writeCustomFormats(
    String plainText,
    int customFormat,
    List<int> customBytes,
  ) {
    if (OpenClipboard(0) == 0) return false;
    try {
      if (EmptyClipboard() == 0) return false;

      final Pointer textMemory = GlobalAlloc(
        _gmemMovable,
        (plainText.length + 1) * 2,
      );
      if (textMemory.address == 0) return false;
      final Pointer<Uint16> textPointer = GlobalLock(textMemory).cast<Uint16>();
      if (textPointer.address == 0) {
        GlobalFree(textMemory);
        return false;
      }
      for (var i = 0; i < plainText.length; i++) {
        textPointer[i] = plainText.codeUnitAt(i);
      }
      textPointer[plainText.length] = 0;
      GlobalUnlock(textMemory);
      if (SetClipboardData(_cfUnicodeText, textMemory.address) == 0) {
        GlobalFree(textMemory);
        return false;
      }

      final Pointer customMemory = GlobalAlloc(
        _gmemMovable,
        customBytes.length + 1,
      );
      if (customMemory.address == 0) return false;
      final Pointer<Uint8> customPointer = GlobalLock(customMemory).cast<Uint8>();
      if (customPointer.address == 0) {
        GlobalFree(customMemory);
        return false;
      }
      for (var i = 0; i < customBytes.length; i++) {
        customPointer[i] = customBytes[i];
      }
      customPointer[customBytes.length] = 0;
      GlobalUnlock(customMemory);
      if (SetClipboardData(customFormat, customMemory.address) == 0) {
        GlobalFree(customMemory);
        return false;
      }
      return true;
    } finally {
      CloseClipboard();
    }
  }

  static const int _cfBitmap = 2;
  static const int _cfDib = 8;
  static const int _cfHDrop = 15;
  static const int _cfDibV5 = 17;

  static bool _isImageFilePath(String path) {
    final String ext = path.split('.').last.toLowerCase();
    if (ext.isEmpty) return false;
    return const <String>{'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'}.contains(ext);
  }

  static CustomClipboardContent _readCustomWin32(String customType) {
    final int format = _customFormatId(customType);
    final int pngFormat = _customFormatId('PNG');
    final bool hasBitmap = IsClipboardFormatAvailable(_cfBitmap) != 0 ||
        IsClipboardFormatAvailable(_cfDib) != 0 ||
        IsClipboardFormatAvailable(_cfDibV5) != 0 ||
        (pngFormat != 0 && IsClipboardFormatAvailable(pngFormat) != 0);
    String? text;
    String? customData;
    String? html;
    String? sourceUrl;
    final List<String> imageFiles = <String>[];
    if (OpenClipboard(0) != 0) {
      try {
        final int textHandle = GetClipboardData(_cfUnicodeText);
        if (textHandle != 0) {
          final Pointer lock = GlobalLock(Pointer.fromAddress(textHandle));
          if (lock.address != 0) {
            text = lock.cast<Utf16>().toDartString();
            GlobalUnlock(Pointer.fromAddress(textHandle));
          }
        }
        if (IsClipboardFormatAvailable(_htmlFormat) != 0) {
          final Uint8List? htmlBytes = _readClipboardBytes(_htmlFormat);
          if (htmlBytes != null && htmlBytes.isNotEmpty) {
            html = _extractFragment(htmlBytes);
            sourceUrl = _extractSourceUrl(htmlBytes);
          }
        }
        if (format != 0 && IsClipboardFormatAvailable(format) != 0) {
          final Uint8List? bytes = _readClipboardBytes(format);
          if (bytes != null && bytes.isNotEmpty) {
            int end = bytes.length;
            while (end > 0 && bytes[end - 1] == 0) {
              end--;
            }
            customData = utf8.decode(bytes.sublist(0, end), allowMalformed: true);
          }
        }
        if (IsClipboardFormatAvailable(_cfHDrop) != 0) {
          final int hDrop = GetClipboardData(_cfHDrop);
          if (hDrop != 0) {
            final int count = DragQueryFile(
              hDrop,
              0xFFFFFFFF,
              nullptr.cast<Utf16>(),
              0,
            );
            for (int i = 0; i < count; i++) {
              final int len = DragQueryFile(
                hDrop,
                i,
                nullptr.cast<Utf16>(),
                0,
              );
              if (len <= 0) continue;
              final Pointer<Uint16> buf = calloc<Uint16>(len + 1);
              try {
                final int written = DragQueryFile(hDrop, i, buf.cast<Utf16>(), len + 1);
                if (written > 0) {
                  final String path = buf.cast<Utf16>().toDartString();
                  if (_isImageFilePath(path)) imageFiles.add(path);
                }
              } finally {
                calloc.free(buf);
              }
            }
          }
        }
      } finally {
        CloseClipboard();
      }
    }
    return CustomClipboardContent(
      text: text,
      customData: customData,
      html: html,
      sourceUrl: sourceUrl,
      hasImage: hasBitmap,
      imageFilePaths: imageFiles,
    );
  }

  static String? _extractSourceUrl(List<int> bytes) {
    final int headerLength = bytes.length > 1024 ? 1024 : bytes.length;
    final String header = latin1.decode(bytes.sublist(0, headerLength));
    final RegExpMatch? match = RegExp(
      r'^SourceURL:\s*(.+)$',
      multiLine: true,
    ).firstMatch(header);
    final String? url = match?.group(1)?.trim();
    return (url == null || url.isEmpty) ? null : url;
  }

  static Uint8List? _readClipboardBytes(int format) {
    if (IsClipboardFormatAvailable(format) == 0) return null;
    final int handle = GetClipboardData(format);
    if (handle == 0) return null;
    final Pointer ptr = Pointer.fromAddress(handle);
    final int size = GlobalSize(ptr);
    if (size <= 0) return null;
    final Pointer lock = GlobalLock(ptr);
    if (lock.address == 0) return null;
    try {
      return Uint8List.fromList(lock.cast<Uint8>().asTypedList(size));
    } finally {
      GlobalUnlock(ptr);
    }
  }

  static Future<Uint8List?> _readImageWin32() async {
    final int pngFormat = _customFormatId('PNG');
    if (pngFormat != 0 && IsClipboardFormatAvailable(pngFormat) != 0) {
      if (OpenClipboard(0) != 0) {
        try {
          final Uint8List? bytes = _readClipboardBytes(pngFormat);
          if (bytes != null &&
              bytes.length > 8 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4E &&
              bytes[3] == 0x47) {
            return bytes;
          }
        } finally {
          CloseClipboard();
        }
      }
    }

    for (final int format in <int>[_cfDib, _cfDibV5]) {
      if (IsClipboardFormatAvailable(format) == 0) continue;
      Uint8List? dib;
      if (OpenClipboard(0) != 0) {
        try {
          dib = _readClipboardBytes(format);
        } finally {
          CloseClipboard();
        }
      }
      if (dib != null && dib.length >= 40) {
        final Uint8List? png = await _dibBytesToPng(dib);
        if (png != null) return png;
      }
    }

    if (IsClipboardFormatAvailable(_cfBitmap) != 0) {
      int hBitmap = 0;
      if (OpenClipboard(0) != 0) {
        try {
          hBitmap = GetClipboardData(_cfBitmap);
        } finally {
          CloseClipboard();
        }
      }
      if (hBitmap != 0) {
        return _hBitmapToPng(hBitmap);
      }
    }
    return null;
  }

  static Future<Uint8List?> _dibBytesToPng(Uint8List dib) async {
    try {
      final ByteData data = ByteData.sublistView(dib);
      final int biSize = data.getUint32(0, Endian.little);
      final int width = data.getInt32(4, Endian.little);
      final int heightRaw = data.getInt32(8, Endian.little);
      final int height = heightRaw.abs();
      final int bpp = data.getUint16(14, Endian.little);
      final int compression = data.getUint32(16, Endian.little);
      final int clrUsed = data.getUint32(32, Endian.little);
      if (biSize < 40 ||
          width <= 0 ||
          height <= 0 ||
          width > 32768 ||
          height > 32768 ||
          compression > 3) {
        return null;
      }

      final int stride = ((width * bpp + 31) ~/ 32) * 4;
      int maskBytes = 0;
      if (compression == 3 && biSize == 40) {
        maskBytes = (dib.length - biSize - 16 >= stride * height) ? 16 : 12;
      }
      int colorTableBytes = 0;
      if (bpp <= 8) {
        final int entries = clrUsed > 0 ? clrUsed : (1 << bpp);
        colorTableBytes = entries * 4;
      } else if (clrUsed > 0) {
        colorTableBytes = clrUsed * 4;
      }
      final int pixelOffset = biSize + maskBytes + colorTableBytes;
      if (pixelOffset < 0 || pixelOffset + stride * height > dib.length) {
        return null;
      }

      final Uint8List out = Uint8List(width * height * 4);
      for (int y = 0; y < height; y++) {
        final int srcY = heightRaw > 0 ? height - 1 - y : y;
        final int rowStart = pixelOffset + srcY * stride;
        final int dstRow = y * width * 4;
        for (int x = 0; x < width; x++) {
          final int d = dstRow + x * 4;
          if (bpp == 24) {
            final int s = rowStart + x * 3;
            out[d] = dib[s];
            out[d + 1] = dib[s + 1];
            out[d + 2] = dib[s + 2];
          } else if (bpp == 32) {
            final int s = rowStart + x * 4;
            out[d] = dib[s];
            out[d + 1] = dib[s + 1];
            out[d + 2] = dib[s + 2];
          } else if (bpp == 16) {
            final int s = rowStart + x * 2;
            final int v = dib[s] | (dib[s + 1] << 8);
            out[d] = (((v >> 10) & 31) * 255) ~/ 31;
            out[d + 1] = (((v >> 5) & 31) * 255) ~/ 31;
            out[d + 2] = ((v & 31) * 255) ~/ 31;
          } else if (bpp == 8) {
            final int index = dib[rowStart + x];
            final int c = biSize + maskBytes + index * 4;
            if (c + 2 >= dib.length) return null;
            out[d] = dib[c];
            out[d + 1] = dib[c + 1];
            out[d + 2] = dib[c + 2];
          } else {
            return null;
          }
          out[d + 3] = 255;
        }
      }
      return _bgraToPng(out, width, height);
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _hBitmapToPng(int hBitmap) async {
    final Pointer<BITMAP> bmp = calloc<BITMAP>();
    final Pointer<BITMAPINFO> bmi = calloc<BITMAPINFO>();
    final int hdc = GetDC(0);
    Pointer<Uint8>? bits;
    try {
      if (hdc == 0 || GetObject(hBitmap, sizeOf<BITMAP>(), bmp) == 0) return null;
      final int width = bmp.ref.bmWidth;
      final int height = bmp.ref.bmHeight;
      if (width <= 0 || height <= 0) return null;

      bmi.ref.bmiHeader.biSize = 40;
      bmi.ref.bmiHeader.biWidth = width;
      bmi.ref.bmiHeader.biHeight = height;
      bmi.ref.bmiHeader.biPlanes = 1;
      bmi.ref.bmiHeader.biBitCount = 32;
      bmi.ref.bmiHeader.biCompression = 0;

      final Pointer<Uint8> rawBits = calloc<Uint8>(width * height * 4);
      bits = rawBits;
      final int copied = GetDIBits(hdc, hBitmap, 0, height, rawBits, bmi, 0);
      if (copied == 0) return null;

      final Uint8List out = Uint8List(width * height * 4);
      for (int y = 0; y < height; y++) {
        final int srcRow = (height - 1 - y) * width * 4;
        final int dstRow = y * width * 4;
        for (int x = 0; x < width; x++) {
          final int s = srcRow + x * 4;
          final int d = dstRow + x * 4;
          out[d] = rawBits[s];
          out[d + 1] = rawBits[s + 1];
          out[d + 2] = rawBits[s + 2];
          out[d + 3] = 255;
        }
      }
      return _bgraToPng(out, width, height);
    } catch (_) {
      return null;
    } finally {
      final Pointer<Uint8>? allocated = bits;
      if (allocated != null) calloc.free(allocated);
      calloc.free(bmi);
      calloc.free(bmp);
      if (hdc != 0) ReleaseDC(0, hdc);
    }
  }

  static Future<Uint8List?> _bgraToPng(
    Uint8List bgra,
    int width,
    int height,
  ) async {
    try {
      final Completer<ui.Image> completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        bgra,
        width,
        height,
        ui.PixelFormat.bgra8888,
        completer.complete,
      );
      final ui.Image image = await completer.future;
      try {
        final ByteData? data = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data == null) return null;
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  // ================= 其他平台自定义格式实现 =================

  static Future<bool> _writeCustomMacOS(
    String plainText,
    String customType,
    String customData,
  ) async {
    try {
      final bool? success = await _macOSChannel.invokeMethod<bool>(
        'writeCustom',
        {'text': plainText, 'type': customType, 'custom': customData},
      );
      return success ?? false;
    } catch (e) {
      debugPrint('写入 macOS 自定义剪贴板失败: $e');
      return false;
    }
  }

  static Future<CustomClipboardContent> _readCustomMacOS(
    String customType,
  ) async {
    try {
      final raw = await _macOSChannel.invokeMethod<dynamic>(
        'readCustom',
        {'type': customType},
      );
      if (raw is Map) {
        final List<String> files = <String>[];
        final rawFiles = raw['imageFiles'];
        if (rawFiles is List) {
          for (final item in rawFiles) {
            if (item is String) files.add(item);
          }
        }
        return CustomClipboardContent(
          text: raw['text'] as String?,
          customData: raw['custom'] as String?,
          html: raw['html'] as String?,
          hasImage: raw['hasImage'] == true,
          imageFilePaths: files,
        );
      }
    } catch (e) {
      debugPrint('读取 macOS 自定义剪贴板失败: $e');
    }
    return const CustomClipboardContent();
  }

  /// 构造 Windows CF_HTML 数据
  ///
  /// 头部各偏移量使用固定宽度，保证头部字节长度可预先确定。
  static String _buildCfHtml(String fragment) {
    const String prefix = '<html><body>\r\n<!--StartFragment-->';
    const String suffix = '<!--EndFragment-->\r\n</body></html>';

    // 所有偏移量固定为 10 位，占位头部的长度即最终头部长度
    const String placeholderHeader =
        'Version:0.9\r\n'
        'StartHTML:0000000000\r\n'
        'EndHTML:0000000000\r\n'
        'StartFragment:0000000000\r\n'
        'EndFragment:0000000000\r\n';

    final int headerLength = placeholderHeader.length;
    final int startFragment = headerLength + utf8.encode(prefix).length;
    final int endFragment = startFragment + utf8.encode(fragment).length;
    final int endHtml = endFragment + utf8.encode(suffix).length;

    final String header =
        'Version:0.9\r\n'
        'StartHTML:${_formatOffset(headerLength)}\r\n'
        'EndHTML:${_formatOffset(endHtml)}\r\n'
        'StartFragment:${_formatOffset(startFragment)}\r\n'
        'EndFragment:${_formatOffset(endFragment)}\r\n';

    return '$header$prefix$fragment$suffix';
  }

  /// 将偏移量格式化为 10 位数字
  static String _formatOffset(int offset) => offset.toString().padLeft(10, '0');

  // ================= macOS 实现 =================

  /// 同时写入纯文本与 HTML
  ///
  /// 把片段包装为完整 HTML 文档并声明 UTF-8 编码，
  /// 便于其他应用正确识别中文与文字样式
  static Future<bool> _writeWithHtmlMacOS(
    String plainText,
    String htmlFragment,
  ) async {
    final String html =
        '<html><head><meta charset="utf-8"></head>'
        '<body>$htmlFragment</body></html>';

    try {
      final bool? success = await _macOSChannel.invokeMethod<bool>(
        'writeHtml',
        {'text': plainText, 'html': html},
      );
      return success ?? false;
    } on PlatformException catch (e) {
      debugPrint('写入 macOS HTML 剪贴板失败: $e');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 读取剪贴板中的 HTML 内容
  ///
  /// 剪贴板不含 HTML 时返回 null，由调用方回退为纯文本
  static Future<String?> _readHtmlMacOS() async {
    try {
      return await _macOSChannel.invokeMethod<String>('readHtml');
    } on PlatformException catch (e) {
      debugPrint('读取 macOS HTML 剪贴板失败: $e');
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
