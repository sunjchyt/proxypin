import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:proxypin/network/bin/configuration.dart';
import 'package:proxypin/network/components/host_filter.dart';
import 'package:proxypin/network/http/content_type.dart' as pp_ct;
import 'package:proxypin/network/http/http.dart' as pp_http;

part 'decor_rules.dart';

enum MeituanDownloadStatus { idle, downloading, saved, failed }

enum MeituanMediaKind {
  signboard, // 店招 (/754.0.100/business/ 或 pad_750w)
  video, // 店招/装修视频 (s3plus.../decorationvideo/)
  gallery, // 图片墙 (/0.441.100/business/)
  poster, // 海报 (/1084.0.100/business/)
  logo, // 门店LOGO (/192.0.100/business/)
  decorOther, // 其他门店装修图 (/business/ /waimaipoi/ /decorationfe/)
  dish, // 菜品
  other, // 其他图片
}

extension MeituanMediaKindX on MeituanMediaKind {
  String get label {
    switch (this) {
      case MeituanMediaKind.signboard:
        return '店招';
      case MeituanMediaKind.video:
        return '视频';
      case MeituanMediaKind.gallery:
        return '图片墙';
      case MeituanMediaKind.poster:
        return '海报';
      case MeituanMediaKind.logo:
        return 'LOGO';
      case MeituanMediaKind.decorOther:
        return '待确认';
      case MeituanMediaKind.dish:
        return '菜品';
      case MeituanMediaKind.other:
        return '其他';
    }
  }

  bool get isCoreDecor =>
      this == MeituanMediaKind.signboard ||
      this == MeituanMediaKind.video ||
      this == MeituanMediaKind.gallery ||
      this == MeituanMediaKind.poster ||
      this == MeituanMediaKind.logo;
}

class MeituanImageItem {
  final String id;
  String rawUrl;
  final String originalUrl;
  final String source; // 'image' | 'api' | 'video'
  final String host;
  MeituanMediaKind kind;
  final DateTime capturedAt;

  MeituanDownloadStatus status;
  String? savedPath;
  String? cachePath;
  int? byteSize;
  String? errorMessage;
  bool usedCacheFallback;

  MeituanImageItem({
    required this.id,
    required this.rawUrl,
    required this.originalUrl,
    required this.source,
    required this.host,
    required this.kind,
    required this.capturedAt,
    this.status = MeituanDownloadStatus.idle,
    this.savedPath,
    this.cachePath,
    this.byteSize,
    this.errorMessage,
    this.usedCacheFallback = false,
  });

  bool get isVideo => kind == MeituanMediaKind.video;

  Map<String, dynamic> toJson() => {
        'id': id,
        'rawUrl': rawUrl,
        'originalUrl': originalUrl,
        'source': source,
        'host': host,
        'kind': kind.name,
        'capturedAt': capturedAt.toIso8601String(),
        'status': status == MeituanDownloadStatus.saved ? 'saved' : 'idle',
        'savedPath': savedPath,
        'cachePath': cachePath,
        'byteSize': byteSize,
      };

  factory MeituanImageItem.fromJson(Map<String, dynamic> json) {
    final kindStr = (json['kind'] as String?) ?? 'other';
    final kind = MeituanMediaKind.values.firstWhere(
      (e) => e.name == kindStr,
      orElse: () => kindStr == 'decor' ? MeituanMediaKind.signboard : MeituanMediaKind.other,
    );
    return MeituanImageItem(
      id: (json['id'] as String?) ?? '${DateTime.now().microsecondsSinceEpoch}',
      rawUrl: (json['rawUrl'] as String?) ?? '',
      originalUrl: (json['originalUrl'] as String?) ?? '',
      source: (json['source'] as String?) ?? 'image',
      host: (json['host'] as String?) ?? 'meituan',
      kind: kind,
      capturedAt: DateTime.tryParse((json['capturedAt'] as String?) ?? '') ?? DateTime.now(),
      status: json['status'] == 'saved' ? MeituanDownloadStatus.saved : MeituanDownloadStatus.idle,
      savedPath: json['savedPath'] as String?,
      cachePath: json['cachePath'] as String?,
      byteSize: json['byteSize'] as int?,
    );
  }
}

class MaterialHistorySession {
  final String id;
  final DateTime createdAt;
  String note;
  final List<MeituanImageItem> items;

  MaterialHistorySession({
    required this.id,
    required this.createdAt,
    required this.items,
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'note': note,
        'items': items.map((e) => e.toJson()).toList(),
      };

  factory MaterialHistorySession.fromJson(Map<String, dynamic> json) {
    final list = (json['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => MeituanImageItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return MaterialHistorySession(
      id: (json['id'] as String?) ?? '${DateTime.now().millisecondsSinceEpoch}',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now(),
      note: (json['note'] as String?) ?? '',
      items: list,
    );
  }
}

/// 门店素材（美团/外卖/点评装修原图与视频）嗅探、去压缩还原、历史归档引擎
class MeituanImageCollector {
  MeituanImageCollector._();

  static final MeituanImageCollector instance = MeituanImageCollector._();

  static const MethodChannel _mediaChannel = MethodChannel('com.network.proxy/media_save');

  final ValueNotifier<List<MeituanImageItem>> items = ValueNotifier<List<MeituanImageItem>>([]);
  final ValueNotifier<List<MaterialHistorySession>> histories = ValueNotifier<List<MaterialHistorySession>>([]);
  final ValueNotifier<bool> onlyMediaCdnSsl = ValueNotifier<bool>(true);

  final Map<String, MeituanImageItem> _byOriginalUrl = {};
  final Map<String, int> _scores = {};
  final ValueNotifier<int> visibleRequests = ValueNotifier(0);
  final ValueNotifier<int> imageResponses = ValueNotifier(0);
  int _revision = 0;
  static const int _maxItems = 800;
  bool _initialized = false;

  /// 防报错模式：仅解密素材 CDN 与微信小程序接口，美团/外卖主 App 业务域名全部透传，避免开 VPN 进不去店铺
  static const List<String> mediaCdnWhitelistPatterns = [
    '*.meituan.net',
    '*.dpfile.com',
    'img.meituan.com',
    'p0.meituan.com',
    'p1.meituan.com',
    's3plus.meituan.net',
    'vfile.meituan.net',
    'vod.meituan.net',
    's3plus.sankuai.com',
    'wx.waimai.meituan.com',
    'wx-shangou.meituan.com',
    '*.elemecdn.com',
  ];

  static const List<String> _meituanDomains = [
    'meituan.net',
    'dpfile.com',
    'meituan.com',
    'dianping.com',
    'sankuai.com',
    'elemecdn.com',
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
    's3plus.sankuai.com',
    'meituan.net',
    'dpfile.com',
    'elemecdn.com',
  ];

  static final RegExp _urlInTextReg = RegExp(
    r'''(?:https?:)?\\?/\\?/[a-zA-Z0-9._\-]+(?:meituan\.net|dpfile\.com|sankuai\.com|meituan\.com|dianping\.com|elemecdn\.com)[^\s"'<>\\`\[\]{}()]+''',
    caseSensitive: false,
  );

  static final RegExp _decorVideoPathReg = RegExp(r'(?:/decorationvideo/|sucai_video)', caseSensitive: false);

  static final RegExp _decorBucketReg = RegExp(r'/(?:business|waimaipoi|decorationfe|decoration|waimaihosting|wm-poi|wmshop|wmdecoration|poiimage)/', caseSensitive: false);
  static final RegExp _sizeSegmentReg = RegExp(r'/\d{1,4}\.\d{1,4}(?:\.\d{1,3})?/');
  static final RegExp _imageExtReg = RegExp(r'\.(jpg|jpeg|png|webp|gif|bmp|avif)(?:[@?|%].*)?$', caseSensitive: false);
  static final RegExp _videoExtReg = RegExp(r'\.(mp4|mov)(?:[@?].*)?$', caseSensitive: false);
  static final RegExp _noiseKeywordReg = RegExp(
    r'(?:avatar|favicon|emoji|sticker|badge|icon[_/\-]|loading|placeholder|watermark_icon)',
    caseSensitive: false,
  );
  static final RegExp _dishPathReg = RegExp(
    r'(?:/dish/|/food/|/menu/|/spu/|/product/|/wmproduct/)',
    caseSensitive: false,
  );

  /// 应用启动时加载历史记录并应用默认防报错白名单
  Future<void> init(Configuration configuration) async {
    if (_initialized) return;
    _initialized = true;

    // Default to CDN-only SSL decryption so native Meituan APIs pass through untouched
    // while HTTPS media CDNs (p0/p1/img/s3plus.meituan.net) remain visible.
    configuration.enableSsl = true;
    configuration.enableSocks5 = false;
    configuration.externalProxy = null;
    configuration.remoteHost = null;
    applySslCdnMode(configuration, onlyMediaCdnSsl.value, flush: true);
    await _loadHistory();
  }

  /// 切换「仅解密素材 CDN（防美团报错）」或「全域名解密」
  void applySslCdnMode(Configuration configuration, bool cdnOnly, {bool flush = true}) {
    onlyMediaCdnSsl.value = cdnOnly;
    HostFilter.whitelist.list.clear();
    if (cdnOnly) {
      for (final p in mediaCdnWhitelistPatterns) {
        HostFilter.whitelist.add(p);
      }
      HostFilter.whitelist.enabled = true;
    } else {
      HostFilter.whitelist.enabled = false;
    }
    if (flush) {
      unawaited(configuration.flushConfig());
    }
  }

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
    // Preserve the entire direct video URL, including protocol and query.
    final path = Uri.tryParse(url)?.path ?? url;
    if (_videoExtReg.hasMatch(path) || _decorVideoPathReg.hasMatch(path)) return url;
    if (url.startsWith('http://')) {
      url = 'https://${url.substring(7)}';
    }

    // 1. 去掉美团/阿里云 CDN 的 @ / %40 / | 裁剪缩放参数，如 @750w_1l.webp / @pad_750w...
    final hashIdx = url.indexOf('#');
    if (hashIdx > 8) {
      url = url.substring(0, hashIdx);
    }
    final qIdx = url.indexOf('?');
    if (qIdx > 8) {
      url = url.substring(0, qIdx);
    }
    for (final marker in ['@', '%40', '|', '%7c', '%7C']) {
      final idx = url.indexOf(marker);
      if (idx > 8) {
        url = url.substring(0, idx);
      }
    }

    // 2. 去掉路径中的 /{w}.{h}/ 或 /{w}.{h}.{q}/ 动态缩略段（含 0.441.100 / 754.0.100 / 1084.0.100 / 192.0.100）
    url = url.replaceAll(_sizeSegmentReg, '/');

    // 3. 还原强转后缀，如 .jpg.webp -> .jpg, .png.webp -> .png
    url = url.replaceAllMapped(
      RegExp(r'\.(jpg|jpeg|png|gif|bmp)\.webp$', caseSensitive: false),
      (m) => '.${m.group(1)}',
    );

    return url;
  }

  bool _looksLikeVideoUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return false;
    if (!_isMeituanHost(uri.host)) return false;
    final lower = url.toLowerCase();
    return _videoExtReg.hasMatch(uri.path) || _decorVideoPathReg.hasMatch(lower);
  }

  bool _looksLikeImageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return false;
    if (!_isImageHost(uri.host) && !(_isMeituanHost(uri.host) && _decorBucketReg.hasMatch(uri.path))) return false;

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

    if (_noiseKeywordReg.hasMatch(pathLower)) {
      return false;
    }

    if (_decorBucketReg.hasMatch(pathLower)) return true;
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

  /// Only accept shop media links, never general navigation URLs.
  void addHintUrl(String rawUrl, {required MeituanMediaKind kind}) {
    final cleaned = DecorRules.clean(rawUrl);
    final u = Uri.tryParse(cleaned);
    if (!DecorRules.supported(u) || u == null) return;
    if (!_looksLikeImageUrl(cleaned) && !_looksLikeVideoUrl(cleaned) &&
        !_imageExtReg.hasMatch(u.path)) return;
    final video = kind == MeituanMediaKind.video || _looksLikeVideoUrl(cleaned);
    _addCandidate(cleaned, source: video ? 'video' : 'api', isVideo: video, hint: kind);
  }

  /// 在 onRequest 时检查图片或视频请求
  void inspectRequest(pp_http.HttpRequest request) {
    try {
      final url = request.requestUrl;
      if (url.isEmpty) return;
      if (_isMeituanHost(Uri.tryParse(url)?.host ?? '')) visibleRequests.value++;
      if (_looksLikeVideoUrl(url)) {
        _addCandidate(url, source: 'video', isVideo: true);
      } else if (_looksLikeImageUrl(url)) {
        _addCandidate(url, source: 'image', isVideo: false);
      }
    } catch (_) {}
  }

  /// 在 onResponse 时同时检查图片/视频响应（并落盘抓包缓存做兜底）与 JSON 接口链接
  void inspectResponse(pp_http.HttpRequest? request, pp_http.HttpResponse response) {
    try {
      final reqUrl = request?.requestUrl ?? response.requestUrl ?? '';
      if (reqUrl.isEmpty) return;
      final uri = Uri.tryParse(reqUrl);
      if (uri == null || !_isMeituanHost(uri.host)) return;

      final ct = response.contentType;
      final contentTypeHeader = (response.headers.contentType).toLowerCase();

      if (contentTypeHeader.contains('video/') || _looksLikeVideoUrl(reqUrl)) {
        _addCandidate(reqUrl, source: 'video', isVideo: true);
        return;
      }

      final body = response.body;
      final pixels = body != null && (ct == pp_ct.ContentType.image || ct == pp_ct.ContentType.http)
          ? DecorRules.dimensions(body) : null;
      if (ct == pp_ct.ContentType.image || contentTypeHeader.startsWith('image/') || pixels != null) {
        if (response.status.code < 200 || response.status.code >= 300) return;
        imageResponses.value++;
        if (_looksLikeImageUrl(reqUrl) || _decorBucketReg.hasMatch(uri.path)) {
          final item = _addCandidate(reqUrl, source: 'image', isVideo: false, pixels: pixels);
          if (item != null && body != null && body.length >= 128 && item.cachePath == null &&
              response.status.code == 200 && body.length <= 24 * 1024 * 1024) {
            unawaited(_saveResponseCache(item, Uint8List.fromList(body)));
          }
        }
        return;
      }

      if (ct == pp_ct.ContentType.json || ct == pp_ct.ContentType.html ||
          ct == pp_ct.ContentType.text || ct == pp_ct.ContentType.js ||
          (ct == pp_ct.ContentType.http && body != null && body.isNotEmpty &&
              (body.first == 123 || body.first == 91))) {
        unawaited(_extractFromBody(response));
      }
    } catch (_) {}
  }

  Future<void> _saveResponseCache(MeituanImageItem item, Uint8List bytes) async {
    try {
      if (item.cachePath != null) return;
      final dir = await _imageCacheDir();
      final file = File('${dir.path}${Platform.pathSeparator}${item.id}.cache');
      await file.writeAsBytes(bytes, flush: false);
      item.cachePath = file.path;
      if (identical(_byOriginalUrl[item.originalUrl], item) &&
          (item.kind.isCoreDecor || item.kind == MeituanMediaKind.decorOther)) {
        _notifyChanged();
      }
    } catch (_) {}
  }

  Future<void> _extractFromBody(pp_http.HttpResponse response) async {
    final revision = _revision;
    try {
      final text = await response.decodeBodyString();
      if (revision == _revision) inspectText(text);
    } catch (_) { /* A malformed response must not interrupt the next one. */ }
  }

  /// Parse only text already supplied by the existing listener.
  void inspectText(String text) {
    if (text.isEmpty || text.length > 4 * 1024 * 1024 ||
        !_meituanDomains.any((d) => text.contains(d))) return;
    DecorRules.visit(text, (url, kind) => addHintUrl(url, kind: kind));
    final plain = text.replaceAll(r'\/', '/').replaceAll(r'\u002F', '/').replaceAll(r'\u002f', '/');
    for (final m in _urlInTextReg.allMatches(plain).take(4500)) {
      final raw = m.group(0);
      if (raw == null || raw.length > 8192) continue;
      final cleaned = DecorRules.clean(raw);
      if (_looksLikeVideoUrl(cleaned)) {
        _addCandidate(cleaned, source: 'video', isVideo: true);
      } else if (_looksLikeImageUrl(cleaned)) {
        _addCandidate(cleaned, source: 'api', isVideo: false);
      }
    }
  }

  MeituanImageItem? _addCandidate(
    String rawUrl, {
    required String source,
    required bool isVideo,
    MeituanMediaKind? hint,
    (int, int)? pixels,
  }) {
    if (rawUrl.length > 8192 || !DecorRules.supported(Uri.tryParse(rawUrl))) return null;
    final originalUrl = normalizeOriginalUrl(rawUrl);
    if (originalUrl.isEmpty) return null;
    final (newKind, score) = DecorRules.resolve(rawUrl, hint: hint, video: isVideo, pixels: pixels);
    final existing = _byOriginalUrl[originalUrl];
    if (existing != null) {
      if (score > (_scores[originalUrl] ?? 0)) {
        _scores[originalUrl] = score;
        existing.kind = newKind;
        existing.rawUrl = rawUrl;
        _resolveCarousel(existing, items.value);
        _notifyChanged();
      }
      return existing;
    }

    // Large menus must not evict the earlier storefront images.
    final current = List<MeituanImageItem>.from(items.value);
    if (current.length >= _maxItems) {
      var index = current.lastIndexWhere((e) => !e.kind.isCoreDecor && e.kind != MeituanMediaKind.decorOther);
      if (index < 0 && newKind != MeituanMediaKind.other) {
        index = current.lastIndexWhere((e) => !e.kind.isCoreDecor);
      }
      if (index < 0 && !newKind.isCoreDecor) return null;
      final removed = current.removeAt(index < 0 ? current.length - 1 : index);
      _byOriginalUrl.remove(removed.originalUrl);
      _scores.remove(removed.originalUrl);
    }
    _scores[originalUrl] = score;
    final uri = Uri.tryParse(originalUrl);
    final item = MeituanImageItem(
      id: '${DateTime.now().microsecondsSinceEpoch}_${_byOriginalUrl.length}',
      rawUrl: rawUrl,
      originalUrl: originalUrl,
      source: source,
      host: uri?.host ?? 'meituan',
      kind: newKind,
      capturedAt: DateTime.now(),
    );

    _byOriginalUrl[originalUrl] = item;
    current.insert(0, item);
    _resolveCarousel(item, current);
    items.value = current;
    return item;
  }

  // Some pages have one padded header and multiple timestamped 754 banners.
  // Never group an isolated 754 URL, and only compare simultaneous arrivals.
  void _resolveCarousel(MeituanImageItem changed, List<MeituanImageItem> current) {
    if (!DecorRules.paddedHeader(changed.rawUrl) && !DecorRules.carouselCandidate(changed.rawUrl)) return;
    final nearby = current.where((item) =>
        item.capturedAt.difference(changed.capturedAt).abs() <= const Duration(seconds: 8) &&
        (_scores[item.originalUrl] ?? 0) < 200).toList();
    final headers = nearby.where((e) => DecorRules.paddedHeader(e.rawUrl)).toList();
    if (headers.length != 1) return;
    final slides = nearby.where((e) => DecorRules.carouselCandidate(e.rawUrl) &&
        e.capturedAt.difference(headers.single.capturedAt).abs() <= const Duration(seconds: 8)).toList();
    final assets = slides.map((e) => Uri.tryParse(e.originalUrl)?.path).whereType<String>().toSet();
    if (assets.length < 2) return;
    for (final item in slides) {
      item.kind = MeituanMediaKind.poster;
      _scores[item.originalUrl] = 130;
    }
  }

  Future<void> setImageKind(MeituanImageItem item, MeituanMediaKind kind) async {
    if (item.isVideo || kind == MeituanMediaKind.video) return;
    item.kind = kind;
    if (identical(_byOriginalUrl[item.originalUrl], item)) {
      _scores[item.originalUrl] = 200;
      _notifyChanged();
    }
    if (histories.value.any((s) => s.items.contains(item))) {
      histories.value = List<MaterialHistorySession>.from(histories.value);
      await _persistHistory();
    }
  }

  void clear() {
    _revision++;
    _byOriginalUrl.clear();
    _scores.clear();
    visibleRequests.value = 0;
    imageResponses.value = 0;
    items.value = [];
  }

  void _notifyChanged() {
    items.value = List<MeituanImageItem>.from(items.value);
  }

  /// 停止抓包时自动把本次素材归档进历史记录
  Future<MaterialHistorySession?> archiveCurrentSession() async {
    final current = items.value;
    if (current.isEmpty) return null;

    final session = MaterialHistorySession(
      id: '${DateTime.now().millisecondsSinceEpoch}',
      createdAt: DateTime.now(),
      items: List<MeituanImageItem>.from(current),
    );
    final list = List<MaterialHistorySession>.from(histories.value);
    list.insert(0, session);
    if (list.length > 50) {
      list.removeRange(50, list.length);
    }
    histories.value = list;
    await _persistHistory();
    return session;
  }

  Future<void> updateHistoryNote(String sessionId, String note) async {
    final list = List<MaterialHistorySession>.from(histories.value);
    for (final s in list) {
      if (s.id == sessionId) {
        s.note = note.trim();
        break;
      }
    }
    histories.value = list;
    await _persistHistory();
  }

  Future<void> deleteHistory(String sessionId) async {
    final list = List<MaterialHistorySession>.from(histories.value);
    list.removeWhere((s) => s.id == sessionId);
    histories.value = list;
    await _persistHistory();
  }

  Future<void> clearHistory() async {
    histories.value = [];
    await _persistHistory();
  }

  Future<int> getCacheSizeBytes() async {
    int total = 0;
    for (final dir in [await _imageCacheDir(), await _videoCacheDir()]) {
      if (dir.existsSync()) {
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            total += await entity.length();
          }
        }
      }
    }
    return total;
  }

  Future<void> clearCacheFiles() async {
    for (final dir in [await _imageCacheDir(), await _videoCacheDir()]) {
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
        await dir.create(recursive: true);
      }
    }
  }

  /// 下载高清原图或视频并保存到手机相册（Pictures/门店素材 或 Movies/门店素材）
  Future<bool> downloadAndSave(MeituanImageItem item) async {
    if (item.status == MeituanDownloadStatus.downloading) return false;

    item.status = MeituanDownloadStatus.downloading;
    item.errorMessage = null;
    item.usedCacheFallback = false;
    _notifyChanged();

    try {
      if (item.isVideo) {
        return await _downloadAndSaveVideo(item);
      }

      final bytes = await fetchOriginal(item);
      if (bytes == null) {
        item.status = MeituanDownloadStatus.failed;
        item.errorMessage = '原图拉取失败，请检查网络后重试';
        _notifyChanged();
        return false;
      }

      final extAndMime = _detectImageFormat(bytes, item.originalUrl);
      final fileName = _buildFileName(item.originalUrl, extAndMime.$1);
      final savedPath = await _saveImageBytes(bytes, fileName, extAndMime.$2);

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

  Future<bool> _downloadAndSaveVideo(MeituanImageItem item) async {
    final bytes = await fetchOriginal(item);
    if (bytes == null || bytes.length < 1024) {
      item.status = MeituanDownloadStatus.failed;
      item.errorMessage = '视频下载失败，请先停止抓包后重试';
      _notifyChanged();
      return false;
    }

    final dir = await _videoCacheDir();
    final fileName = _buildFileName(item.originalUrl, 'mp4', prefix: 'video');
    final tempFile = File('${dir.path}${Platform.pathSeparator}$fileName');
    await tempFile.writeAsBytes(bytes, flush: true);

    String savedPath;
    if (Platform.isAndroid) {
      final res = await _mediaChannel.invokeMethod<String>('saveVideo', {
        'filePath': tempFile.path,
        'fileName': fileName,
        'mimeType': 'video/mp4',
        'subDir': '门店素材',
      });
      savedPath = res ?? 'Movies/门店素材/$fileName';
      unawaited(tempFile.delete().catchError((_) => tempFile));
    } else {
      savedPath = tempFile.path;
    }

    item.byteSize = bytes.length;
    item.savedPath = savedPath;
    item.status = MeituanDownloadStatus.saved;
    _notifyChanged();
    return true;
  }

  /// 批量下载指定列表中的素材（默认下载全部未保存的图片）
  Future<(int success, int failed)> downloadBatch(
    List<MeituanImageItem> targets, {
    void Function(int done, int total)? onProgress,
  }) async {
    final pending = targets.where((e) => e.status != MeituanDownloadStatus.saved).toList();
    int success = 0;
    int failed = 0;
    int done = 0;

    const int concurrency = 4;
    for (int i = 0; i < pending.length; i += concurrency) {
      final batch = pending.skip(i).take(concurrency).toList();
      final results = await Future.wait(batch.map((item) => downloadAndSave(item)));
      for (final ok in results) {
        if (ok) {
          success++;
        } else {
          failed++;
        }
        done++;
        onProgress?.call(done, pending.length);
      }
    }
    return (success, failed);
  }

  static bool validOriginal(Uint8List data, {required bool video}) {
    if (video) {
      return data.length >= 1024 && data[4] == 0x66 && data[5] == 0x74 &&
          data[6] == 0x79 && data[7] == 0x70;
    }
    if (data.length < 128) return false;
    final size = DecorRules.dimensions(data);
    return size != null && size.$1 > 0 && size.$2 > 0;
  }

  /// A failed original must never silently become a preview or a CDN thumbnail.
  Future<Uint8List?> fetchOriginal(MeituanImageItem item) async {
    final uri = Uri.tryParse(item.originalUrl);
    if (uri == null || !DecorRules.supported(uri)) return null;
    final bytes = await _fetchBytes(uri.toString(), timeoutSec: item.isVideo ? 60 : 22);
    return bytes != null && validOriginal(bytes, video: item.isVideo) ? bytes : null;
  }

  Future<Uint8List?> _fetchBytes(String url, {int timeoutSec = 25}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    client.findProxy = (_) => 'DIRECT';

    try {
      final req = await client.getUrl(uri);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      req.headers.set('Referer', 'https://www.meituan.com/');
      req.headers.set('Accept', '*/*');

      req.followRedirects = false;
      final resp = await req.close().timeout(Duration(seconds: timeoutSec));
      if (resp.statusCode != 200) {
        return null;
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        if (builder.length + chunk.length > 96 * 1024 * 1024) return null;
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _saveImageBytes(Uint8List bytes, String fileName, String mimeType) async {
    if (Platform.isAndroid) {
      final result = await _mediaChannel.invokeMethod<String>('saveImage', {
        'bytes': bytes,
        'fileName': fileName,
        'mimeType': mimeType,
        'subDir': '门店素材',
      });
      return result ?? 'Pictures/门店素材/$fileName';
    }

    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}${Platform.pathSeparator}门店素材');
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }
    final file = File('${outDir.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<Directory> _imageCacheDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}material_cache${Platform.pathSeparator}images');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<Directory> _videoCacheDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}material_cache${Platform.pathSeparator}videos');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<File> _historyFile() async {
    final base = await getApplicationDocumentsDirectory();
    return File('${base.path}${Platform.pathSeparator}material_history.json');
  }

  Future<void> _loadHistory() async {
    try {
      final file = await _historyFile();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        histories.value = decoded
            .whereType<Map>()
            .map((e) => MaterialHistorySession.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        for (final session in histories.value) {
          for (final item in session.items) {
            if (item.kind.isCoreDecor) continue;
            try {
              final result = DecorRules.resolve(item.rawUrl);
              if (result.$2 > 0) item.kind = result.$1;
            } catch (_) { /* Keep malformed legacy entries unchanged. */ }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistHistory() async {
    try {
      final file = await _historyFile();
      final payload = jsonEncode(histories.value.map((e) => e.toJson()).toList());
      await file.writeAsString(payload, flush: true);
    } catch (_) {}
  }

  (String, String) _detectImageFormat(Uint8List bytes, String url) {
    if (bytes.length >= 4) {
      if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
        return ('png', 'image/png');
      }
      if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
        return ('jpg', 'image/jpeg');
      }
      if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) {
        return ('gif', 'image/gif');
      }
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

  String _buildFileName(String url, String ext, {String prefix = 'mt'}) {
    final uri = Uri.tryParse(url);
    String base = uri != null && uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'img';
    base = base.replaceAll(RegExp(r'\.[^.]+$'), '');
    base = base.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    if (base.length > 24) {
      base = base.substring(0, 24);
    }
    if (base.isEmpty) base = 'item';
    final ts = DateTime.now().millisecondsSinceEpoch;
    return '${prefix}_${ts}_$base.$ext';
  }
}
