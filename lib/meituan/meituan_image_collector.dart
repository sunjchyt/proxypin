import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:proxypin/network/http/content_type.dart' as pp_ct;
import 'package:proxypin/network/http/http.dart' as pp_http;

enum MeituanDownloadStatus { idle, downloading, saved, failed }

class MeituanImageItem {
  final String id;
  final String rawUrl;
  final String originalUrl;
  final String source; // 'image' | 'api'
  final String host;
  final DateTime capturedAt;

  MeituanDownloadStatus status;
  String? savedPath;
  int? byteSize;
  String? errorMessage;

  MeituanImageItem({
    required this.id,
    required this.rawUrl,
    required this.originalUrl,
    required this.source,
    required this.host,
    required this.capturedAt,
    this.status = MeituanDownloadStatus.idle,
    this.savedPath,
    this.byteSize,
    this.errorMessage,
  });
}

/// 美团 / 大众点评装修原图嗅探与还原下载引擎
class MeituanImageCollector {
  MeituanImageCollector._();

  static final MeituanImageCollector instance = MeituanImageCollector._();

  static const MethodChannel _mediaChannel = MethodChannel('com.network.proxy/media_save');

  final ValueNotifier<List<MeituanImageItem>> items = ValueNotifier<List<MeituanImageItem>>([]);
  final ValueNotifier<bool> autoSave = ValueNotifier<bool>(false);
  final ValueNotifier<bool> filterSmallIcons = ValueNotifier<bool>(true);

  final Map<String, MeituanImageItem> _byOriginalUrl = {};
  final Set<String> _pendingAutoDownloads = {};
  static const int _maxItems = 800;

  static const List<String> _meituanDomains = [
    'meituan.net',
    'dpfile.com',
    'meituan.com',
    'dianping.com',
    'sankuai.com',
  ];

  static const List<String> _imageHostHints = [
    'p0.meituan.net',
    'p1.meituan.net',
    'img.meituan.net',
    'img.meituan.com',
    's3plus.meituan.net',
    'qcloud.dpfile.com',
    'p0.meituan.com',
    'p1.meituan.com',
    'ms0.meituan.net',
    'vfile.meituan.net',
    'meituan.net',
    'dpfile.com',
  ];

  static final RegExp _urlInTextReg = RegExp(
    r'''https?:\\?/\\?/[a-zA-Z0-9._\-]+(?:meituan\.net|dpfile\.com|sankuai\.com|meituan\.com|dianping\.com)[^\s"'<>\\`\[\]{}()]+''',
    caseSensitive: false,
  );

  static final RegExp _sizeSegmentReg = RegExp(r'/\d{2,4}\.\d{2,4}(?:\.\d{1,3})?/');
  static final RegExp _imageExtReg = RegExp(r'\.(jpg|jpeg|png|webp|gif|bmp|avif)(?:[@?].*)?$', caseSensitive: false);
  static final RegExp _noiseKeywordReg = RegExp(
    r'(?:avatar|favicon|emoji|sticker|badge|icon[_/\-]|logo[_/\-]|loading|placeholder|watermark_icon)',
    caseSensitive: false,
  );

  bool _isMeituanHost(String host) {
    final lower = host.toLowerCase();
    for (final d in _meituanDomains) {
      if (lower == d || lower.endsWith('.$d')) return true;
    }
    return false;
  }

  bool _isImageHost(String host) {
    final lower = host.toLowerCase();
    for (final h in _imageHostHints) {
      if (lower == h || lower.endsWith('.$h')) return true;
    }
    return false;
  }

  /// 将美团/点评缩略图 URL 还原为无裁剪、无缩放的原始大图 URL
  static String normalizeOriginalUrl(String rawUrl) {
    String url = rawUrl.trim();
    url = url.replaceAll(r'\/', '/').replaceAll(r'\u002F', '/').replaceAll(r'\u0026', '&');
    if (url.startsWith('//')) {
      url = 'https:$url';
    }
    if (url.startsWith('http://')) {
      url = 'https://${url.substring(7)}';
    }

    // 1. 去掉美团/阿里云 CDN 的 @ 裁剪缩放参数，如 @750w_1l.webp / @100q / @!thumb
    final atIdx = url.indexOf('@');
    if (atIdx > 8) {
      url = url.substring(0, atIdx);
    }

    // 2. 去掉 query 中的图片压缩/缩放参数
    final qIdx = url.indexOf('?');
    if (qIdx > 8) {
      final query = url.substring(qIdx + 1).toLowerCase();
      if (query.contains('imageview') ||
          query.contains('x-oss-process') ||
          query.contains('watermark') ||
          query.contains('format=') ||
          query.contains('width=') ||
          query.contains('w=') ||
          query.contains('quality=')) {
        url = url.substring(0, qIdx);
      }
    }

    // 3. 去掉路径中的 /{w}.{h}/ 或 /{w}.{h}.{q}/ 动态缩略段
    // 例如 https://p0.meituan.net/waimaipoi/200.200/abc.jpg -> https://p0.meituan.net/waimaipoi/abc.jpg
    url = url.replaceAll(_sizeSegmentReg, '/');

    // 4. 还原强转后缀，如 .jpg.webp -> .jpg, .png.webp -> .png
    url = url.replaceAllMapped(
      RegExp(r'\.(jpg|jpeg|png|gif)\.webp$', caseSensitive: false),
      (m) => '.${m.group(1)}',
    );

    return url;
  }

  bool _looksLikeImageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return false;
    if (!_isImageHost(uri.host)) return false;

    final pathLower = uri.path.toLowerCase();
    if (pathLower.isEmpty || pathLower == '/') return false;
    if (pathLower.endsWith('.js') ||
        pathLower.endsWith('.css') ||
        pathLower.endsWith('.json') ||
        pathLower.endsWith('.html') ||
        pathLower.endsWith('.mp4') ||
        pathLower.endsWith('.m3u8') ||
        pathLower.endsWith('.ttf') ||
        pathLower.endsWith('.woff') ||
        pathLower.endsWith('.woff2') ||
        pathLower.endsWith('.svg')) {
      return false;
    }

    if (filterSmallIcons.value && _noiseKeywordReg.hasMatch(pathLower)) {
      return false;
    }

    // 常见美团图片路径：带扩展名，或位于 p0/p1/img/qcloud.dpfile.com 下的 hash 资源路径
    if (_imageExtReg.hasMatch(url)) return true;
    final hostLower = uri.host.toLowerCase();
    if ((hostLower.startsWith('p0.') ||
            hostLower.startsWith('p1.') ||
            hostLower.startsWith('img.') ||
            hostLower.contains('dpfile.com')) &&
        uri.pathSegments.length >= 2 &&
        uri.pathSegments.last.length >= 16) {
      return true;
    }
    return false;
  }

  /// 在 onRequest 时检查是否为美团图片直连请求
  void inspectRequest(pp_http.HttpRequest request) {
    try {
      final url = request.requestUrl;
      if (url.isEmpty) return;
      if (_looksLikeImageUrl(url)) {
        _addCandidate(url, source: 'image');
      }
    } catch (_) {}
  }

  /// 在 onResponse 时同时检查图片响应与 JSON/HTML 接口里的装修图链接
  void inspectResponse(pp_http.HttpRequest? request, pp_http.HttpResponse response) {
    try {
      final reqUrl = request?.requestUrl ?? response.requestUrl ?? '';
      if (reqUrl.isEmpty) return;
      final uri = Uri.tryParse(reqUrl);
      if (uri == null || !_isMeituanHost(uri.host)) return;

      final ct = response.contentType;
      if (ct == pp_ct.ContentType.image) {
        if (_looksLikeImageUrl(reqUrl)) {
          _addCandidate(reqUrl, source: 'image');
        }
        return;
      }

      if (ct == pp_ct.ContentType.json ||
          ct == pp_ct.ContentType.html ||
          ct == pp_ct.ContentType.text ||
          ct == pp_ct.ContentType.js) {
        // 异步解码响应体（兼容 gzip / br / zstd），避免阻塞抓包主链路
        unawaited(_extractFromBody(response));
      }
    } catch (_) {}
  }

  Future<void> _extractFromBody(pp_http.HttpResponse response) async {
    try {
      final bodyStr = await response.decodeBodyString();
      if (bodyStr.isEmpty || bodyStr.length > 4 * 1024 * 1024) return;
      if (!bodyStr.contains('meituan.net') && !bodyStr.contains('dpfile.com')) return;

      final matches = _urlInTextReg.allMatches(bodyStr);
      for (final m in matches) {
        final raw = m.group(0);
        if (raw == null || raw.isEmpty) continue;
        final cleaned = raw.replaceAll(r'\/', '/').replaceAll(r'\u002F', '/');
        if (_looksLikeImageUrl(cleaned)) {
          _addCandidate(cleaned, source: 'api');
        }
      }
    } catch (_) {}
  }

  void _addCandidate(String rawUrl, {required String source}) {
    final originalUrl = normalizeOriginalUrl(rawUrl);
    if (originalUrl.isEmpty) return;
    if (_byOriginalUrl.containsKey(originalUrl)) return;

    final uri = Uri.tryParse(originalUrl);
    final item = MeituanImageItem(
      id: '${DateTime.now().microsecondsSinceEpoch}_${_byOriginalUrl.length}',
      rawUrl: rawUrl,
      originalUrl: originalUrl,
      source: source,
      host: uri?.host ?? 'meituan',
      capturedAt: DateTime.now(),
    );

    _byOriginalUrl[originalUrl] = item;
    final current = List<MeituanImageItem>.from(items.value);
    current.insert(0, item);
    if (current.length > _maxItems) {
      final removed = current.removeLast();
      _byOriginalUrl.remove(removed.originalUrl);
    }
    items.value = current;

    if (autoSave.value && !_pendingAutoDownloads.contains(originalUrl)) {
      _pendingAutoDownloads.add(originalUrl);
      unawaited(downloadAndSave(item).whenComplete(() => _pendingAutoDownloads.remove(originalUrl)));
    }
  }

  void clear() {
    _byOriginalUrl.clear();
    _pendingAutoDownloads.clear();
    items.value = [];
  }

  void _notifyChanged() {
    items.value = List<MeituanImageItem>.from(items.value);
  }

  /// 下载原图（失败自动回退原始抓包 URL）并保存到系统相册 Pictures/MeituanOrig
  Future<bool> downloadAndSave(MeituanImageItem item) async {
    if (item.status == MeituanDownloadStatus.downloading) return false;

    item.status = MeituanDownloadStatus.downloading;
    item.errorMessage = null;
    _notifyChanged();

    try {
      Uint8List? bytes = await _fetchBytes(item.originalUrl);
      if (bytes == null || bytes.length < 256) {
        if (item.rawUrl != item.originalUrl) {
          bytes = await _fetchBytes(item.rawUrl);
        }
      }

      if (bytes == null || bytes.isEmpty) {
        item.status = MeituanDownloadStatus.failed;
        item.errorMessage = '下载失败或返回为空';
        _notifyChanged();
        return false;
      }

      final extAndMime = _detectImageFormat(bytes, item.originalUrl);
      final fileName = _buildFileName(item.originalUrl, extAndMime.$1);
      final savedPath = await _saveBytes(bytes, fileName, extAndMime.$2);

      item.byteSize = bytes.length;
      item.savedPath = savedPath;
      item.status = MeituanDownloadStatus.saved;
      _notifyChanged();
      return true;
    } catch (e) {
      item.status = MeituanDownloadStatus.failed;
      item.errorMessage = e.toString();
      _notifyChanged();
      return false;
    }
  }

  /// 批量下载全部未保存的原图
  Future<(int success, int failed)> downloadAll({void Function(int done, int total)? onProgress}) async {
    final targets = items.value.where((e) => e.status != MeituanDownloadStatus.saved).toList();
    int success = 0;
    int failed = 0;
    int done = 0;

    // 限制并发为 4，兼顾速度与稳定性
    const int concurrency = 4;
    for (int i = 0; i < targets.length; i += concurrency) {
      final batch = targets.skip(i).take(concurrency).toList();
      final results = await Future.wait(batch.map((item) => downloadAndSave(item)));
      for (final ok in results) {
        if (ok) {
          success++;
        } else {
          failed++;
        }
        done++;
        onProgress?.call(done, targets.length);
      }
    }
    return (success, failed);
  }

  Future<Uint8List?> _fetchBytes(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    client.badCertificateCallback = (_, __, ___) => true;
    // 直连图床下载，不走本机代理环路
    client.findProxy = (_) => 'DIRECT';

    try {
      final req = await client.getUrl(uri);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      req.headers.set('Referer', 'https://www.meituan.com/');
      req.headers.set('Accept', 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8');

      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return null;
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _saveBytes(Uint8List bytes, String fileName, String mimeType) async {
    if (Platform.isAndroid) {
      final result = await _mediaChannel.invokeMethod<String>('saveImage', {
        'bytes': bytes,
        'fileName': fileName,
        'mimeType': mimeType,
        'subDir': 'MeituanOrig',
      });
      return result ?? 'Pictures/MeituanOrig/$fileName';
    }

    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}${Platform.pathSeparator}MeituanOrig');
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }
    final file = File('${outDir.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  (String, String) _detectImageFormat(Uint8List bytes, String url) {
    if (bytes.length >= 4) {
      // PNG: 89 50 4E 47
      if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
        return ('png', 'image/png');
      }
      // JPEG: FF D8 FF
      if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
        return ('jpg', 'image/jpeg');
      }
      // GIF: 47 49 46 38
      if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) {
        return ('gif', 'image/gif');
      }
      // WEBP: RIFF....WEBP
      if (bytes.length >= 12 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50) {
        return ('webp', 'image/webp');
      }
    }

    final lower = url.toLowerCase();
    if (lower.endsWith('.png')) return ('png', 'image/png');
    if (lower.endsWith('.webp')) return ('webp', 'image/webp');
    if (lower.endsWith('.gif')) return ('gif', 'image/gif');
    return ('jpg', 'image/jpeg');
  }

  String _buildFileName(String url, String ext) {
    final uri = Uri.tryParse(url);
    String base = uri != null && uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'img';
    base = base.replaceAll(RegExp(r'\.[^.]+$'), '');
    base = base.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    if (base.length > 28) {
      base = base.substring(0, 28);
    }
    if (base.isEmpty) base = 'img';
    final ts = DateTime.now().millisecondsSinceEpoch;
    return 'mt_${ts}_$base.$ext';
  }
}
