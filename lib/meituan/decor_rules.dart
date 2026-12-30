part of 'meituan_image_collector.dart';

/// Classification only. Operates on URLs, JSON and image headers already delivered
/// to the app. No network lookups, no changes to routing or certificate handling.
abstract final class DecorRules {
  static final _size = RegExp(r'/(\d{1,4})\.(\d{1,4})(?:\.\d{1,3})?/');
  static final _store = RegExp(r'/(business|waimaipoi|decorationfe|decoration|waimaihosting|wm-poi|wmshop|wmdecoration|poiimage)/');
  static final _shared = RegExp(r'/(ingee|travelcube|dpmobile|wm-union-stall-bucket|imageenhance)/');
  static final _ignore = RegExp(r'/(?:wmproduct|xianfu|waimaiproduct|phfproductimage|phfproductpicture|wmcomment|avatar|aichequan|deal|codeman|openhfiveimages|review|comment|food|dish|menu|product|spu)/');
  static final _product = RegExp(r'^(?:food|spu|sku|product|goods|dish|comment|review|avatar|userpic|foodlist|foodspus|foodspu|foodspu_tags|foodcategories|productlist|spulist|skulist|goodslist|dishes|commentlist|reviews|kitchen|environment|merchantalbum|albumphotos)$');
  static final _link = RegExp(r'^(?:https?:)?//', caseSensitive: false);
  static final _strip = RegExp('[^a-z0-9\u4e00-\u9fff]');
  static final _cover = RegExp(r'\.(?:jpe?g|png|gif|webp|avif|bmp)(?:[@|%].*)?$');
  static final _pad = RegExp(r'(?:@|[?&/|])pad[_-](?:\d{3,4}w|\d{3,4}x)');
  static final _crop = RegExp(r'(?:@|/|[?&|,_])(?:pad_|crop_)?(\d{2,4})w[_,-](\d{2,4})h');
  static final _host = RegExp(r'^(?:[a-z0-9-]+\.)*(?:meituan\.net|dpfile\.com|sankuai\.com|meituan\.com|dianping\.com|elemecdn\.com)$');

  static bool supported(Uri? u) => u != null && (u.scheme == 'https' || u.scheme == 'http') &&
      u.userInfo.isEmpty && (!u.hasPort || u.port == 80 || u.port == 443) && _host.hasMatch(u.host.toLowerCase());

  static String clean(String s) {
    var v = s.trim().replaceAll(r'\/', '/').replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/').replaceAll(r'\u003A', ':').replaceAll(r'\u003a', ':')
        .replaceAll(r'\u0026', '&').replaceAll(r'\u003D', '=').replaceAll(r'\u003d', '=')
        .replaceAll(r'\u0040', '@').replaceAll('&amp;', '&');
    if (v.length <= 8192 && RegExp(r'^(?:https?%3a)?%2f%2f', caseSensitive: false).hasMatch(v)) {
      try { v = Uri.decodeComponent(v); } on FormatException { return ''; } on ArgumentError { return ''; }
    }
    return v.startsWith('//') ? 'https:$v' : v;
  }

  static MeituanMediaKind? _hint(String k, bool shop) {
    if (RegExp(r'picwall|imagewall|photowall|picturewall|wallpic|wallimage|wallphoto|walllist|poigallery|shopgallery|storegallery|decorgallery|^gallery(?:list|images|pics|url)?$|图片墙|照片墙').hasMatch(k)) {
      return MeituanMediaKind.gallery;
    }
    if (RegExp(r'signboard|shopsign|storesign|shopheader|storeheader|shopbackground|poiback|poibg|shopback|shopbg|storebg|topbackground|headerbackground|^headpicurl$|^bgpicurl$|^toppicurl$|店招|门头').hasMatch(k)) {
      return MeituanMediaKind.signboard;
    }
    if (RegExp(r'poster|poibanner|shopbanner|storebanner|decorbanner|shopcarousel|poicarousel|海报|轮播图').hasMatch(k) ||
        (shop && RegExp(r'^(?:banner|carousel|swiper)(?:url|list|pics|images)?$').hasMatch(k))) {
      return MeituanMediaKind.poster;
    }
    if (RegExp(r'^(?:(?:poi|shop|store|brand)?logo(?:url|pic|image)?|poipicurl|门店头像)$').hasMatch(k) ||
        (shop && k == 'picurl')) return MeituanMediaKind.logo;
    return null;
  }

  /// Keep parent context through arrays, nested objects and JSON-encoded modules.
  static void visit(String text, void Function(String, MeituanMediaKind) emit) {
    if (text.isEmpty || text.length > 4 * 1024 * 1024) return;
    var budget = 65000;
    var nested = 0;
    void walk(dynamic value, MeituanMediaKind? hint, bool shop, int depth) {
      if (depth > 20 || --budget < 0) return;
      if (value is Map) {
        var local = hint;
        for (final tag in const ['module_type', 'moduleType', 'component_type', 'componentType', 'module_name', 'moduleName', 'block_type', 'type_name']) {
          final tagValue = value[tag];
          if (tagValue is String && tagValue.length < 72) {
            local = _hint(tagValue.toLowerCase().replaceAll(_strip, ''), shop) ?? local;
          }
        }
        for (final entry in value.entries) {
          if (budget <= 0) break;
          final k = entry.key.toString().toLowerCase().replaceAll(_strip, '');
          if (_product.hasMatch(k) || k.startsWith('foodspu') || k.startsWith('sku') ||
              k.startsWith('comment') || k.startsWith('product') ||
              k == 'linkurl' || k == 'jumpurl' || k == 'actionurl' || k == 'iconurl') continue;
          final isShop = shop || const {'poi', 'poiinfo', 'wmpoiinfo', 'shop', 'shopinfo', 'storeinfo',
              'decoration', 'decorationinfo', 'poidecoration', 'shopdecoration', 'decorationdata'}.contains(k);
          final next = (local != null && k == 'picurl') ? local : _hint(k, isShop) ?? local;
          walk(entry.value, next, isShop, depth + 1);
        }
      } else if (value is List) {
        for (final child in value) {
          if (budget <= 0) break;
          walk(child, hint, shop, depth + 1);
        }
      } else if (value is String && value.length <= 512 * 1024) {
        final s = value.trim();
        if ((s.startsWith('{') || s.startsWith('[')) && ++nested <= 32) {
          try { walk(jsonDecode(s), hint, shop, depth + 1); } on FormatException { /* plain text */ }
        } else if (hint != null && s.length <= 8192) {
          final url = clean(s);
          if (_link.hasMatch(url) && supported(Uri.tryParse(url))) emit(url, hint);
        }
      }
    }
    try { walk(jsonDecode(text), null, false, 0); } on FormatException { /* HTML and JS use URL scanning. */ }
  }

  /// Read only the header, never decompress or transcode a potentially animated image.
  static (int, int)? dimensions(List<int> b) {
    if (b.length < 12) return null;
    int le(int i) => b[i] | (b[i+1] << 8);
    int be(int i) => (b[i] << 8) | b[i+1];
    if (b[0] == 137 && b[1] == 80 && b[2] == 78 && b[3] == 71 && b.length >= 24) {
      return ((be(16) << 16) | be(18), (be(20) << 16) | be(22));
    }
    if (b[0] == 71 && b[1] == 73 && b[2] == 70) return (le(6), le(8));
    if (b[0] == 82 && b[1] == 73 && b[8] == 87 && b[9] == 69 && b[10] == 66 && b[11] == 80 && b.length >= 30) {
      if (b[15] == 88) return (1 + le(24) + (b[26] << 16), 1 + le(27) + (b[29] << 16));
      if (b[15] == 76 && b[20] == 47) return (1 + (le(21) & 16383), 1 + ((le(22) >> 6) | ((b[24] & 15) << 10)));
      if (b[15] == 32 && b[23] == 157 && b[24] == 1 && b[25] == 42) return (le(26) & 16383, le(28) & 16383);
    }
    if (b[0] == 255 && b[1] == 216) {
      var i = 2;
      while (i + 8 < b.length && i < 131072 && b[i] == 255) {
        while (i < b.length && b[i] == 255) { i++; }
        if (i + 7 >= b.length) break;
        final code = b[i++];
        if (code == 218 || code == 217) break;
        if (code == 1 || (code >= 208 && code <= 215)) continue;
        final len = be(i);
        if (len < 2 || i + len > b.length) break;
        if (len >= 7 && code >= 192 && code <= 207 && code != 196 && code != 200 && code != 204) {
          return (be(i+5), be(i+3));
        }
        i += len;
      }
    }
    return null;
  }

  static MeituanMediaKind? _geometry(int w, int h) {
    if (w < 150 || h < 90 || w > 10000 || h > 10000) return null;
    final ratio = w / h;
    if (h >= 210 && (ratio - 240 / 330).abs() <= 0.035) return MeituanMediaKind.gallery;
    if ((w == 692 || w == 691) && h == 390) return MeituanMediaKind.signboard;
    if (w == 750 && h == 250) return MeituanMediaKind.poster;
    if (w >= 480 && ratio >= 2.45 && ratio <= 3.35) return MeituanMediaKind.signboard;
    if (w >= 540 && ratio >= 1.65 && ratio <= 2.33) return MeituanMediaKind.poster;
    return null;
  }

  static bool paddedHeader(String url) {
    final s = url.toLowerCase();
    return s.contains('/business/') && s.contains('pad_750w');
  }

  static bool carouselCandidate(String url) {
    final s = url.toLowerCase();
    return s.contains('/754.0.100/business/') && !s.contains('pad_') &&
        (s.contains('?t=') || s.contains('&t='));
  }

  /// Higher scores supersede weaker thumbnail guesses for the same original.
  static (MeituanMediaKind, int) resolve(String raw, {MeituanMediaKind? hint,
      bool video = false, (int, int)? pixels}) {
    const other = (MeituanMediaKind.other, 0);
    final u = Uri.tryParse(raw);
    if (!supported(u)) return other;
    final path = u!.path.toLowerCase().replaceAll('%40', '@').replaceAll('%2f', '/').replaceAll('%7c', '|');
    if (path.isEmpty || path == '/' || path.endsWith('.html') || path.endsWith('.json') || path.endsWith('.js')) return other;
    if (_ignore.hasMatch(path)) return other;
    if (video || hint == MeituanMediaKind.video || MeituanImageCollector._decorVideoPathReg.hasMatch(path)) {
      if (_cover.hasMatch(path)) return other;
      return (MeituanMediaKind.video, 100);
    }
    final store = _store.hasMatch(path);
    final shared = _shared.hasMatch(path);
    final markers = path + (u.hasQuery ? '?' + u.query.toLowerCase().replaceAll('%40', '@') : '');
    // Confirmed storefront CDN routes take precedence over field and pixel heuristics.
    if (u.host == 'p0.meituan.net' || u.host == 'p1.meituan.net' || u.host == 'img.meituan.net') {
      if (path.contains('/0.441.100/business/')) return (MeituanMediaKind.gallery, 120);
      if (path.contains('/192.0.100/business/') || path.contains('/192.0.100/waimaipoi/')) {
        return (MeituanMediaKind.logo, 120);
      }
      // Padded /business/ header (e.g. 1084.0.100/business/...@pad_750w_... or 0.2448.100/business/...@pad_750w_...)
      if (path.contains('/business/') && (markers.contains('pad_750w') || markers.contains('@pad_'))) {
        return (MeituanMediaKind.signboard, 125);
      }
      // Verified on Chaoyixing (2 posters) & Sixi Yunchu (1 poster 8505x2835): /754.0.100/business/ is always a poster banner.
      if (path.contains('/754.0.100/business/')) return (MeituanMediaKind.poster, 120);
      // /1084.0.100/business/ WITHOUT @pad_ and WITHOUT ?t= is merchant environment/kitchen photo pollution; require ?t= / &t=.
      if (path.contains('/1084.0.100/business/')) {
        if (u.queryParameters.containsKey('t') || markers.contains('?t=') || markers.contains('&t=')) {
          return (MeituanMediaKind.poster, 120);
        }
        return other;
      }
    }
    if (hint != null && hint.isCoreDecor) return (hint, 100);
    if (!store && !shared) return other;
    if (_pad.hasMatch(markers)) return (MeituanMediaKind.signboard, 96);
    final dim = _size.firstMatch(path);
    final w = int.tryParse(dim?.group(1) ?? '') ?? 0;
    final h = int.tryParse(dim?.group(2) ?? '') ?? 0;
    if (w == 0 && h == 441) return (MeituanMediaKind.gallery, 88);
    if (path.contains('/waimaipoi/') && w >= 120 && w <= 260 && h == 0) return (MeituanMediaKind.logo, 86);
    if (w == 192 && h == 0 && store) return (MeituanMediaKind.logo, 86);
    final crop = _crop.firstMatch(markers);
    if (crop != null) {
      final hit = _geometry(int.parse(crop[1]!), int.parse(crop[2]!));
      if (hit != null) return (hit, 84);
    }
    if (w > 0 && h > 0) {
      final hit = _geometry(w, h);
      if (hit != null) return (hit, 84);
    }
    if (pixels != null) {
      final hit = _geometry(pixels.$1, pixels.$2);
      if (hit != null && (store || dim != null)) return (hit, 80);
    }
    if (w == 0 && h >= 380 && h <= 520 && store) return (MeituanMediaKind.gallery, 64);
    if (h == 0 && w >= 700 && w <= 800 && store) return (MeituanMediaKind.poster, 62);
    if (h == 0 && w >= 1000 && w <= 1200 && store) {
      return (u.queryParameters.containsKey('t') || markers.contains('?t=') || markers.contains('&t='))
          ? (MeituanMediaKind.poster, 62)
          : other;
    }
    if (w >= 120 && w <= 260 && h == 0 && store) return (MeituanMediaKind.logo, 55);
    if (h == 0 && w >= 680 && w <= 1150 && store && u.queryParameters.containsKey('t')) {
      return (MeituanMediaKind.poster, 52);
    }
    return store || (shared && dim != null) ? (MeituanMediaKind.decorOther, 10) : other;
  }
}
