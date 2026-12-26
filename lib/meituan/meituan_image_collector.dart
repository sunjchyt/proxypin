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

enum MeituanDownloadStatus { idle, downloading, saved, failed }

enum MeituanMediaKind {
  signboard, // 店招 (@pad_750w)
  video, // 店招/装修视频 (s3plus.../decorationvideo/)
  gallery, // 图片墙 (/0.441.100/business/)
  poster, // 海报 (/754.0.100/business/)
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
        return '装修';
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
  static const int _maxItems = 800;
  bool _initialized = false;

  /// 防报错模式：解密素材 CDN + 美团外卖小程序/H5 门店商品与装修接口，登录/风控域名透传不报错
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
    'wx-c.waimai.meituan.com',
    'i.waimai.meituan.com',
    'waimai.meituan.com',
    'wmapi.meituan.com',
    'wmapi-mt.meituan.com',
    'apimeishi.meituan.com',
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

  // 精准识别美团 5 大装修接口路径特征（必须在 normalizeOriginalUrl 去尺寸段之前匹配！）
  static final RegExp _galleryPathReg = RegExp(r'/0\.441\.100/business/', caseSensitive: false);
  static final RegExp _signboardPathReg = RegExp(r'/754\.0\.100/business/', caseSensitive: false);
  static final RegExp _posterPathReg = RegExp(r'/1084\.0\.100/business/', caseSensitive: false);
  static final RegExp _logoPathReg = RegExp(r'/192\.0\.100/business/', caseSensitive: false);
  static final RegExp _decorVideoPathReg = RegExp(r'(?:/decorationvideo/|sucai_video)', caseSensitive: false);

  // JSON 接口响应体中的装修字段语义提示
  static final RegExp _jsonFieldUrlReg = RegExp(
    r'"([a-zA-Z0-9_]+)"\s*:\s*"((?:https?:)?\\?/\\?/[a-zA-Z0-9._\-]+(?:meituan\.net|dpfile\.com|sankuai\.com|meituan\.com)[^"]+)"',
    caseSensitive: false,
  );

  static final RegExp _businessSizeReg = RegExp(r'/(\d{1,4})\.(\d{1,4})(?:\.\d{1,3})?/business/', caseSensitive: false);
  static final RegExp _waimaipoiSizeReg = RegExp(r'/(\d{1,4})\.(\d{1,4})(?:\.\d{1,3})?/waimaipoi/', caseSensitive: false);
  static final RegExp _decorBucketReg = RegExp(r'(?:/business/|/waimaipoi/|/decorationfe/)', caseSensitive: false);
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

    // 默认启用 HTTPS 抓包与防报错 CDN 白名单
    if (!configuration.enableSsl) {
      configuration.enableSsl = true;
    }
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
    if (url.startsWith('http://')) {
      url = 'https://${url.substring(7)}';
    }

    // 视频链接保留 query（很多视频带签名 token）
    final lower = url.toLowerCase();
    if (lower.contains('.mp4') || lower.contains('decorationvideo')) {
      return url;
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

  // 点菜页之外的污染源：商家页环境/后厨图、菜品、评论、头像等一律不收
  static final RegExp _skipBucketReg = RegExp(
    r'/(?:imageenhance|wm-union-stall-bucket|wmproduct|xianfu|waimaiproduct|phfproductimage|phfproductpicture|wmcomment|avatar|travelcube|aichequan|waimaihosting|deal|ingee|codeman|openhfiveimages)/',
    caseSensitive: false,
  );

  MeituanMediaKind _classifyKind(String rawUrl, String originalUrl, {required bool isVideo, String? fieldHint}) {
    final rawLower = rawUrl.toLowerCase();
    // 视频：只认真实 mp4/mov 或 video 流，.jpeg/.jpg 封面帧不算
    if (isVideo || _decorVideoPathReg.hasMatch(rawLower)) {
      final path = (Uri.tryParse(rawUrl)?.path ?? rawLower).toLowerCase();
      if (_imageExtReg.hasMatch(path)) return MeituanMediaKind.other;
      return MeituanMediaKind.video;
    }
    if (_skipBucketReg.hasMatch(rawLower)) return MeituanMediaKind.other;

    // 门店LOGO 另一桶：/192.0.100/waimaipoi/xxx.png.webp（美团/外卖店铺头部 LOGO）
    final poiSizeMatch = _waimaipoiSizeReg.firstMatch(rawLower);
    if (poiSizeMatch != null) {
      final w = int.tryParse(poiSizeMatch.group(1) ?? '') ?? 0;
      final h = int.tryParse(poiSizeMatch.group(2) ?? '') ?? 0;
      if (w >= 120 && w <= 260 && h == 0) return MeituanMediaKind.logo;
      return MeituanMediaKind.other;
    }

    if (!rawLower.contains('/business/')) return MeituanMediaKind.other;

    // 店招：@pad_750w 顶部横幅
    if (rawLower.contains('@pad_') || rawLower.contains('%40pad_')) return MeituanMediaKind.signboard;
    // 图片墙：3 张独立竖卡 /0.441.100/business/
    if (_galleryPathReg.hasMatch(rawLower)) return MeituanMediaKind.gallery;
    // LOGO
    if (_logoPathReg.hasMatch(rawLower)) return MeituanMediaKind.logo;
    // 海报：轮播横幅 /754.0.100/business/
    if (_signboardPathReg.hasMatch(rawLower)) return MeituanMediaKind.poster;
    // /1084.0.100/business/ 仅带 ?t= 时视为点菜页海报（商家页环境图没有 t）
    if (_posterPathReg.hasMatch(rawLower) && (rawLower.contains('?t=') || rawLower.contains('&t='))) {
      return MeituanMediaKind.poster;
    }

    final sizeMatch = _businessSizeReg.firstMatch(rawLower);
    if (sizeMatch != null) {
      final w = int.tryParse(sizeMatch.group(1) ?? '') ?? 0;
      final h = int.tryParse(sizeMatch.group(2) ?? '') ?? 0;
      if (w == 0 && h >= 380 && h <= 520) return MeituanMediaKind.gallery;
      if (w >= 120 && w <= 260 && h == 0) return MeituanMediaKind.logo;
      if (w >= 700 && w <= 800 && h == 0) return MeituanMediaKind.poster;
      if (w >= 680 && w <= 1100 && h == 0 && (rawLower.contains('?t=') || rawLower.contains('&t='))) {
        return MeituanMediaKind.poster;
      }
    }
    return MeituanMediaKind.other;
  }

  /// 从商品接口 poi_info 回喂店招/LOGO/海报原图链接，避免漏掉装修图
  void addHintUrl(String rawUrl, {required MeituanMediaKind kind}) {
    final cleaned = _unescapeUrl(rawUrl.trim());
    if (cleaned.isEmpty) return;
    final isVideo = kind == MeituanMediaKind.video || _looksLikeVideoUrl(cleaned);
    final resolvedKind = isVideo ? MeituanMediaKind.video : kind;
    final originalUrl = normalizeOriginalUrl(cleaned);
    if (originalUrl.isEmpty) return;
    final existing = _byOriginalUrl[originalUrl];
    if (existing != null) {
      if (!existing.kind.isCoreDecor || existing.kind == MeituanMediaKind.decorOther) {
        existing.kind = resolvedKind;
        _notifyChanged();
      }
      return;
    }
    final uri = Uri.tryParse(originalUrl);
    final item = MeituanImageItem(
      id: '${DateTime.now().microsecondsSinceEpoch}_${_byOriginalUrl.length}',
      rawUrl: cleaned,
      originalUrl: originalUrl,
      source: isVideo ? 'video' : 'api',
      host: uri?.host ?? 'meituan',
      kind: resolvedKind,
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
  }

  /// 在 onRequest 时检查图片或视频请求
  void inspectRequest(pp_http.HttpRequest request) {
    try {
      final url = request.requestUrl;
      if (url.isEmpty) return;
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

      if (ct == pp_ct.ContentType.image) {
        if (_looksLikeImageUrl(reqUrl)) {
          final item = _addCandidate(reqUrl, source: 'image', isVideo: false);
          if (item != null && response.body != null && response.body!.length >= 1024) {
            unawaited(_saveResponseCache(item, Uint8List.fromList(response.body!)));
          }
        }
        return;
      }

      if (ct == pp_ct.ContentType.json ||
          ct == pp_ct.ContentType.html ||
          ct == pp_ct.ContentType.text ||
          ct == pp_ct.ContentType.js) {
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
    } catch (_) {}
  }

  Future<void> _extractFromBody(pp_http.HttpResponse response) async {
    try {
      final bodyStr = await response.decodeBodyString();
      if (bodyStr.isEmpty || bodyStr.length > 4 * 1024 * 1024) return;
      if (!bodyStr.contains('meituan.net') &&
          !bodyStr.contains('dpfile.com') &&
          !bodyStr.contains('sankuai.com') &&
          !bodyStr.contains('elemecdn.com')) {
        return;
      }

      // 1. 先按 JSON "fieldName": "url" 提取，保留字段语义（店招/海报/图片墙/LOGO/视频）
      for (final m in _jsonFieldUrlReg.allMatches(bodyStr)) {
        final field = m.group(1);
        final raw = m.group(2);
        if (raw == null || raw.isEmpty) continue;
        final cleaned = _unescapeUrl(raw);
        if (_looksLikeVideoUrl(cleaned)) {
          _addCandidate(cleaned, source: 'video', isVideo: true, fieldHint: field);
        } else if (_looksLikeImageUrl(cleaned)) {
          _addCandidate(cleaned, source: 'api', isVideo: false, fieldHint: field);
        }
      }

      // 2. 再全量扫描漏网的 URL
      final matches = _urlInTextReg.allMatches(bodyStr);
      for (final m in matches) {
        final raw = m.group(0);
        if (raw == null || raw.isEmpty) continue;
        final cleaned = _unescapeUrl(raw);
        if (_looksLikeVideoUrl(cleaned)) {
          _addCandidate(cleaned, source: 'video', isVideo: true);
        } else if (_looksLikeImageUrl(cleaned)) {
          _addCandidate(cleaned, source: 'api', isVideo: false);
        }
      }
    } catch (_) {}
  }

  String _unescapeUrl(String raw) {
    String s = raw.replaceAll(r'\/', '/').replaceAll(r'\u002F', '/').replaceAll(r'\u0026', '&');
    if (s.startsWith('//')) {
      s = 'https:$s';
    }
    return s;
  }

  MeituanImageItem? _addCandidate(
    String rawUrl, {
    required String source,
    required bool isVideo,
    String? fieldHint,
  }) {
    final originalUrl = normalizeOriginalUrl(rawUrl);
    if (originalUrl.isEmpty) return null;

    final newKind = _classifyKind(rawUrl, originalUrl, isVideo: isVideo, fieldHint: fieldHint);

    final existing = _byOriginalUrl[originalUrl];
    if (existing != null) {
      // 如果之前归类为「其他/装修兜底」，后来拿到了精准装修分类（店招/海报/图片墙/LOGO/视频），自动升级分类
      final isSpecificDecor = newKind.isCoreDecor && newKind != MeituanMediaKind.decorOther;
      final existingSpecificDecor = existing.kind.isCoreDecor && existing.kind != MeituanMediaKind.decorOther;
      if ((!existing.kind.isCoreDecor && newKind.isCoreDecor) || (!existingSpecificDecor && isSpecificDecor)) {
        existing.kind = newKind;
        existing.rawUrl = rawUrl;
        _notifyChanged();
      }
      return existing;
    }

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
    final current = List<MeituanImageItem>.from(items.value);
    current.insert(0, item);
    if (current.length > _maxItems) {
      final removed = current.removeLast();
      _byOriginalUrl.remove(removed.originalUrl);
    }
    items.value = current;
    return item;
  }

  void clear() {
    _byOriginalUrl.clear();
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

      Uint8List? bytes = await _fetchBytes(item.originalUrl);
      if (bytes == null || bytes.length < 256) {
        if (item.rawUrl != item.originalUrl) {
          bytes = await _fetchBytes(item.rawUrl);
        }
      }
      // 原图拉取失败时自动回退抓包缓存
      if ((bytes == null || bytes.length < 256) && item.cachePath != null) {
        final cacheFile = File(item.cachePath!);
        if (cacheFile.existsSync()) {
          bytes = await cacheFile.readAsBytes();
          item.usedCacheFallback = true;
        }
      }

      if (bytes == null || bytes.isEmpty) {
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
    final bytes = await _fetchBytes(item.originalUrl, timeoutSec: 60);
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

  Future<Uint8List?> _fetchBytes(String url, {int timeoutSec = 25}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    client.badCertificateCallback = (_, __, ___) => true;
    client.findProxy = (_) => 'DIRECT';

    try {
      final req = await client.getUrl(uri);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      req.headers.set('Referer', 'https://www.meituan.com/');
      req.headers.set('Accept', '*/*');

      final resp = await req.close().timeout(Duration(seconds: timeoutSec));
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
