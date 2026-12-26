import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:proxypin/meituan/meituan_image_collector.dart';
import 'package:proxypin/network/http/content_type.dart' as pp_ct;
import 'package:proxypin/network/http/http.dart' as pp_http;

class MeituanOptionItem {
  final String groupName;
  final String optionName;
  final double addPrice;
  final String requiredFlag;
  final String minSelect;
  final String maxSelect;
  final String maxCount;

  const MeituanOptionItem({
    required this.groupName,
    required this.optionName,
    this.addPrice = 0.0,
    this.requiredFlag = '',
    this.minSelect = '',
    this.maxSelect = '',
    this.maxCount = '',
  });
}

class MeituanComboChild {
  final String childSpu;
  final String childSku;
  final String childName;
  final String childSpec;
  final int count;
  final double addPrice;
  final double? originPrice;
  final String defaultSelected;
  final String picUrl;

  const MeituanComboChild({
    required this.childSpu,
    required this.childSku,
    required this.childName,
    required this.childSpec,
    required this.count,
    required this.addPrice,
    required this.originPrice,
    required this.defaultSelected,
    required this.picUrl,
  });
}

class MeituanComboGroup {
  final int groupIndex;
  final String groupName;
  final String groupType;
  final String minSelect;
  final String maxSelect;
  final String repeatable;
  final List<MeituanComboChild> items;

  const MeituanComboGroup({
    required this.groupIndex,
    required this.groupName,
    required this.groupType,
    required this.minSelect,
    required this.maxSelect,
    required this.repeatable,
    required this.items,
  });
}

class MeituanSkuItem {
  final String skuId;
  String spec;
  double? originPrice;
  double? discountPrice;
  double? packingFee;
  String singleNoDelivery; // '是' | '否'
  int minOrderCount;
  String stock;
  String promo;
  String status;
  List<MeituanOptionItem> attrs;
  List<MeituanOptionItem> toppings;
  String comboType; // '否' | '固定套餐' | '可选套餐' | '组合套餐'
  List<MeituanComboGroup> comboGroups;
  String mainImage;
  List<String> allImages;
  String localImage;

  MeituanSkuItem({
    required this.skuId,
    required this.spec,
    this.originPrice,
    this.discountPrice,
    this.packingFee,
    this.singleNoDelivery = '否',
    this.minOrderCount = 1,
    this.stock = '',
    this.promo = '',
    this.status = '在售',
    List<MeituanOptionItem>? attrs,
    List<MeituanOptionItem>? toppings,
    this.comboType = '否',
    List<MeituanComboGroup>? comboGroups,
    this.mainImage = '',
    List<String>? allImages,
    this.localImage = '',
  })  : attrs = attrs ?? [],
        toppings = toppings ?? [],
        comboGroups = comboGroups ?? [],
        allImages = allImages ?? [];
}

class MeituanSpuItem {
  final String shopKey;
  final String shopName;
  final String shopId;
  final String spuId;
  final String name;
  String primaryCategory;
  String fallbackCategory;
  final List<String> extraCategories;
  String description;
  String monthSaled;
  String praiseNum;
  String mainImage;
  final List<String> allImages;
  final Map<String, MeituanSkuItem> skus;

  MeituanSpuItem({
    required this.shopKey,
    required this.shopName,
    required this.shopId,
    required this.spuId,
    required this.name,
    this.primaryCategory = '',
    this.fallbackCategory = '',
    List<String>? extraCategories,
    this.description = '',
    this.monthSaled = '',
    this.praiseNum = '',
    this.mainImage = '',
    List<String>? allImages,
    Map<String, MeituanSkuItem>? skus,
  })  : extraCategories = extraCategories ?? [],
        allImages = allImages ?? [],
        skus = skus ?? {};

  String get displayCategory =>
      primaryCategory.isNotEmpty ? primaryCategory : (fallbackCategory.isNotEmpty ? fallbackCategory : '未分类');
}

class MeituanShopSummary {
  final String shopKey;
  String shopName;
  String shopId;
  int apiHits;
  DateTime updatedAt;

  MeituanShopSummary({
    required this.shopKey,
    required this.shopName,
    required this.shopId,
    this.apiHits = 0,
    required this.updatedAt,
  });
}

class ProductFlatRow {
  final String shopKey;
  final String shopName;
  final String category;
  final String extraCategories;
  final String name;
  final String spec;
  final double? originPrice;
  final double? discountPrice;
  final double? packingFee;
  final String singleNoDelivery;
  final int minOrderCount;
  final String stock;
  final String monthSaled;
  final String praiseNum;
  final String description;
  final String attrsText;
  final String toppingsText;
  final String comboType;
  final String comboSummary;
  final String promo;
  final String status;
  final String mainImage;
  final List<String> allImages;
  String localImageFile;
  final String spuId;
  final String skuId;
  final bool isMultiSpec;
  final List<MeituanOptionItem> attrs;
  final List<MeituanOptionItem> toppings;
  final List<MeituanComboGroup> comboGroups;

  ProductFlatRow({
    required this.shopKey,
    required this.shopName,
    required this.category,
    required this.extraCategories,
    required this.name,
    required this.spec,
    required this.originPrice,
    required this.discountPrice,
    required this.packingFee,
    required this.singleNoDelivery,
    required this.minOrderCount,
    required this.stock,
    required this.monthSaled,
    required this.praiseNum,
    required this.description,
    required this.attrsText,
    required this.toppingsText,
    required this.comboType,
    required this.comboSummary,
    required this.promo,
    required this.status,
    required this.mainImage,
    required this.allImages,
    required this.localImageFile,
    required this.spuId,
    required this.skuId,
    required this.isMultiSpec,
    required this.attrs,
    required this.toppings,
    required this.comboGroups,
  });
}

class ComboFlatRow {
  final String shopName;
  final String comboSpu;
  final String comboSku;
  final String comboName;
  final String comboSpec;
  final String comboType;
  final int groupIndex;
  final String groupName;
  final String groupRule;
  final String minSelect;
  final String maxSelect;
  final String repeatable;
  final String childSpu;
  final String childSku;
  final String childName;
  final String childSpec;
  final int count;
  final double addPrice;
  final double? originPrice;
  final String defaultSelected;
  final String picUrl;

  const ComboFlatRow({
    required this.shopName,
    required this.comboSpu,
    required this.comboSku,
    required this.comboName,
    required this.comboSpec,
    required this.comboType,
    required this.groupIndex,
    required this.groupName,
    required this.groupRule,
    required this.minSelect,
    required this.maxSelect,
    required this.repeatable,
    required this.childSpu,
    required this.childSku,
    required this.childName,
    required this.childSpec,
    required this.count,
    required this.addPrice,
    required this.originPrice,
    required this.defaultSelected,
    required this.picUrl,
  });
}

class OptionFlatRow {
  final String shopName;
  final String spuId;
  final String skuId;
  final String productName;
  final String category;
  final String optionKind; // '属性' | '小料'
  final String groupName;
  final String optionName;
  final double addPrice;
  final String requiredFlag;
  final String minSelect;
  final String maxSelect;
  final String maxCount;

  const OptionFlatRow({
    required this.shopName,
    required this.spuId,
    required this.skuId,
    required this.productName,
    required this.category,
    required this.optionKind,
    required this.groupName,
    required this.optionName,
    required this.addPrice,
    required this.requiredFlag,
    required this.minSelect,
    required this.maxSelect,
    required this.maxCount,
  });
}

class ProductIngestResult {
  final bool matched;
  final String shopName;
  final int addedSpus;
  final int updatedSpus;
  final int totalSpus;

  const ProductIngestResult({
    required this.matched,
    this.shopName = '',
    this.addedSpus = 0,
    this.updatedSpus = 0,
    this.totalSpus = 0,
  });
}

/// 美团外卖全字段商品采集与实时多规格合并引擎（移动端纯 Dart 独立运行）
class MeituanProductCollector {
  MeituanProductCollector._();

  static final MeituanProductCollector instance = MeituanProductCollector._();

  /// 每次商品/店铺数据变化时递增，驱动界面刷新
  final ValueNotifier<int> version = ValueNotifier<int>(0);

  final Map<String, MeituanSpuItem> _spus = {};
  final List<String> _spuOrder = [];
  final Map<String, MeituanShopSummary> _shops = {};
  String _currentShopKey = '';
  int _apiHits = 0;

  int get spuCount => _spus.length;
  int get apiHits => _apiHits;
  String get currentShopKey => _currentShopKey;
  List<MeituanShopSummary> get shops => _shops.values.toList();

  static const List<String> _virtualCategoryKeywords = [
    '热销', '折扣', '进店必买', '网友推荐', '老板推荐', '店内招牌', '优惠',
    '人气', '爆款', '福利', '秒杀', '买赠', '特价', '满减', '神券', '畅销',
    '好评', '复购', '回头客', '热卖', '必点', '超值', '活动', '新品尝鲜',
  ];

  static const List<String> _singleNoDeliveryKeywords = [
    '单点不送', '不单独配送', '单点不配', '不可单点', '需搭配', '不单送',
  ];

  static const List<String> _meituanDomains = [
    'meituan.com',
    'meituan.net',
    'dianping.com',
    'sankuai.com',
  ];

  void clear() {
    _spus.clear();
    _spuOrder.clear();
    _shops.clear();
    _currentShopKey = '';
    _apiHits = 0;
    version.value++;
  }

  bool _isMeituanHost(String host) {
    final lower = host.toLowerCase();
    for (final d in _meituanDomains) {
      if (lower == d || lower.endsWith('.$d')) return true;
    }
    return false;
  }

  /// 在抓包 onResponse 时自动嗅探美团商品列表、分页分类、商品详情与套餐 JSON
  void inspectResponse(pp_http.HttpRequest? request, pp_http.HttpResponse response) {
    try {
      final reqUrl = request?.requestUrl ?? response.requestUrl ?? '';
      if (reqUrl.isEmpty) return;
      final uri = Uri.tryParse(reqUrl);
      if (uri == null || !_isMeituanHost(uri.host)) return;

      final ct = response.contentType;
      final headerCt = response.headers.contentType.toLowerCase();
      final looksJson = ct == pp_ct.ContentType.json ||
          ct == pp_ct.ContentType.text ||
          headerCt.contains('json') ||
          headerCt.contains('text/plain');
      if (!looksJson) return;

      unawaited(_decodeAndIngest(response, reqUrl));
    } catch (_) {}
  }

  Future<void> _decodeAndIngest(pp_http.HttpResponse response, String url) async {
    try {
      final bodyStr = await response.decodeBodyString();
      if (bodyStr.length < 60 || bodyStr.length > 8 * 1024 * 1024) return;
      final trimmed = bodyStr.trimLeft();
      if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return;
      if (!_quickContainsProductHint(trimmed)) return;
      ingestJsonText(trimmed, url: url);
    } catch (_) {}
  }

  bool _quickContainsProductHint(String text) {
    return text.contains('"spus"') ||
        text.contains('"food_spu_tags"') ||
        text.contains('"spu_tags"') ||
        text.contains('"product_spu_list"') ||
        text.contains('"spu_list"') ||
        text.contains('"skus"') ||
        text.contains('"sku_list"') ||
        text.contains('"food_spu"') ||
        text.contains('"combo_info"') ||
        text.contains('"combo_groups"') ||
        text.contains('"poi_info"');
  }

  /// 直接解析 JSON 字符串或 HAR 抓包文件内容
  ProductIngestResult ingestJsonText(String text, {String url = '', String shopHint = ''}) {
    dynamic payload;
    try {
      payload = jsonDecode(text);
    } catch (_) {
      return ProductIngestResult(matched: false, totalSpus: _spus.length);
    }

    // 兼容 HAR 抓包文件导入
    if (payload is Map && payload['log'] is Map && (payload['log'] as Map)['entries'] is List) {
      int totalAdded = 0;
      int totalUpdated = 0;
      String lastShop = '';
      for (final entry in (payload['log'] as Map)['entries'] as List) {
        if (entry is! Map) continue;
        final resp = entry['response'];
        final content = resp is Map ? resp['content'] : null;
        final respText = content is Map ? content['text'] : null;
        final req = entry['request'];
        final reqUrl = req is Map ? (req['url']?.toString() ?? '') : '';
        if (respText is String && respText.trimLeft().startsWith('{')) {
          final r = ingestJsonText(respText, url: reqUrl, shopHint: shopHint);
          if (r.matched) {
            totalAdded += r.addedSpus;
            totalUpdated += r.updatedSpus;
            if (r.shopName.isNotEmpty) lastShop = r.shopName;
          }
        }
      }
      return ProductIngestResult(
        matched: totalAdded > 0 || totalUpdated > 0,
        shopName: lastShop,
        addedSpus: totalAdded,
        updatedSpus: totalUpdated,
        totalSpus: _spus.length,
      );
    }

    if (payload is! Map) {
      return ProductIngestResult(matched: false, totalSpus: _spus.length);
    }
    final map = Map<String, dynamic>.from(payload);

    final (extractedShopName, extractedShopId, decoHints) = _extractPoiMeta(map);
    // 把门店信息里的店招/LOGO/海报自动回喂给素材页，不漏装修图
    for (final hint in decoHints) {
      MeituanImageCollector.instance.addHintUrl(hint.$2, kind: hint.$1);
    }

    String shopName = extractedShopName.isNotEmpty ? extractedShopName : shopHint.trim();
    String shopId = extractedShopId;

    final rawGroups = <(String, bool, List<Map<String, dynamic>>)>[];
    _walkCollectSpuGroups(map, rawGroups, 0);
    if (rawGroups.isEmpty) {
      return ProductIngestResult(matched: false, totalSpus: _spus.length);
    }

    _apiHits++;

    String shopKey;
    if (shopName.isEmpty && shopId.isEmpty && _currentShopKey.isNotEmpty && _shops.containsKey(_currentShopKey)) {
      shopKey = _currentShopKey;
      shopName = _shops[shopKey]!.shopName;
      shopId = _shops[shopKey]!.shopId;
    } else {
      shopKey = shopId.isNotEmpty ? shopId : (shopName.isNotEmpty ? shopName : '默认店铺');
      final existingShop = _shops[shopKey];
      if (existingShop == null) {
        _shops[shopKey] = MeituanShopSummary(
          shopKey: shopKey,
          shopName: shopName.isNotEmpty ? shopName : shopKey,
          shopId: shopId,
          apiHits: 0,
          updatedAt: DateTime.now(),
        );
      } else if (shopName.isNotEmpty && existingShop.shopName == shopKey) {
        existingShop.shopName = shopName;
      }
      _currentShopKey = shopKey;
    }

    final shopSummary = _shops[shopKey]!;
    shopSummary.apiHits++;
    shopSummary.updatedAt = DateTime.now();
    final resolvedShopName = shopSummary.shopName;

    int added = 0;
    int updated = 0;

    for (final grp in rawGroups) {
      final catName = grp.$1;
      final isVirt = grp.$2;
      for (final rawSpu in grp.$3) {
        final norm = _normalizeSpu(rawSpu, catName, isVirt, shopKey, resolvedShopName, shopId);
        if (norm == null) continue;
        final compositeKey = '$shopKey||${norm.spuId}';
        final existing = _spus[compositeKey];
        if (existing == null) {
          _spus[compositeKey] = norm;
          _spuOrder.add(compositeKey);
          added++;
        } else {
          _mergeSpu(existing, norm);
          updated++;
        }
      }
    }

    if (added > 0 || updated > 0) {
      version.value++;
    }

    return ProductIngestResult(
      matched: added > 0 || updated > 0,
      shopName: resolvedShopName,
      addedSpus: added,
      updatedSpus: updated,
      totalSpus: _spus.length,
    );
  }

  /// 生成严格多规格分行的扁平表（主表 / 套餐子商品表 / 小料属性表）
  (List<ProductFlatRow>, List<ComboFlatRow>, List<OptionFlatRow>) buildFlatTables({String shopKey = ''}) {
    final mainRows = <ProductFlatRow>[];
    final comboRows = <ComboFlatRow>[];
    final optionRows = <OptionFlatRow>[];

    for (final key in _spuOrder) {
      final spu = _spus[key];
      if (spu == null) continue;
      if (shopKey.isNotEmpty && spu.shopKey != shopKey) continue;

      final cat = spu.displayCategory;
      final extras = spu.extraCategories.where((c) => c.isNotEmpty && c != cat).toList();
      final extraCatStr = extras.join(' / ');
      final skusList = spu.skus.values.toList();
      final multiSpec = skusList.length > 1;

      for (final sku in skusList) {
        final specLabel = sku.spec.isNotEmpty ? sku.spec : (multiSpec ? '默认规格' : '');
        final attrsTxt = formatOptionsSummary(sku.attrs, showPrice: false);
        final toppingsTxt = formatOptionsSummary(sku.toppings, showPrice: true);
        String comboTxt = formatComboSummary(sku.comboGroups);
        if (sku.comboType != '否' && comboTxt.isEmpty) {
          comboTxt = '套餐(点进商品详情可补全子商品)';
        }
        final imgs = sku.allImages.isNotEmpty ? sku.allImages : spu.allImages;
        final mainImg = sku.mainImage.isNotEmpty ? sku.mainImage : spu.mainImage;

        mainRows.add(ProductFlatRow(
          shopKey: spu.shopKey,
          shopName: spu.shopName,
          category: cat,
          extraCategories: extraCatStr,
          name: spu.name,
          spec: specLabel,
          originPrice: sku.originPrice,
          discountPrice: sku.discountPrice,
          packingFee: sku.packingFee,
          singleNoDelivery: sku.singleNoDelivery,
          minOrderCount: sku.minOrderCount,
          stock: sku.stock,
          monthSaled: spu.monthSaled,
          praiseNum: spu.praiseNum,
          description: spu.description,
          attrsText: attrsTxt,
          toppingsText: toppingsTxt,
          comboType: sku.comboType,
          comboSummary: comboTxt,
          promo: sku.promo,
          status: sku.status,
          mainImage: mainImg,
          allImages: imgs,
          localImageFile: sku.localImage,
          spuId: spu.spuId,
          skuId: sku.skuId,
          isMultiSpec: multiSpec,
          attrs: sku.attrs,
          toppings: sku.toppings,
          comboGroups: sku.comboGroups,
        ));

        for (final g in sku.comboGroups) {
          final ruleStr = (g.minSelect.isNotEmpty || g.maxSelect.isNotEmpty)
              ? '选${g.minSelect}-${g.maxSelect}'
              : g.groupType;
          for (final ch in g.items) {
            comboRows.add(ComboFlatRow(
              shopName: spu.shopName,
              comboSpu: spu.spuId,
              comboSku: sku.skuId,
              comboName: spu.name,
              comboSpec: specLabel,
              comboType: sku.comboType,
              groupIndex: g.groupIndex,
              groupName: g.groupName,
              groupRule: ruleStr,
              minSelect: g.minSelect,
              maxSelect: g.maxSelect,
              repeatable: g.repeatable,
              childSpu: ch.childSpu,
              childSku: ch.childSku,
              childName: ch.childName,
              childSpec: ch.childSpec,
              count: ch.count,
              addPrice: ch.addPrice,
              originPrice: ch.originPrice,
              defaultSelected: ch.defaultSelected,
              picUrl: ch.picUrl,
            ));
          }
        }

        for (final a in sku.attrs) {
          optionRows.add(OptionFlatRow(
            shopName: spu.shopName,
            spuId: spu.spuId,
            skuId: sku.skuId,
            productName: spu.name,
            category: cat,
            optionKind: '属性',
            groupName: a.groupName,
            optionName: a.optionName,
            addPrice: a.addPrice,
            requiredFlag: a.requiredFlag,
            minSelect: a.minSelect,
            maxSelect: a.maxSelect,
            maxCount: a.maxCount,
          ));
        }

        for (final t in sku.toppings) {
          optionRows.add(OptionFlatRow(
            shopName: spu.shopName,
            spuId: spu.spuId,
            skuId: sku.skuId,
            productName: spu.name,
            category: cat,
            optionKind: '小料',
            groupName: t.groupName,
            optionName: t.optionName,
            addPrice: t.addPrice,
            requiredFlag: t.requiredFlag,
            minSelect: t.minSelect,
            maxSelect: t.maxSelect,
            maxCount: t.maxCount,
          ));
        }
      }
    }

    return (mainRows, comboRows, optionRows);
  }

  static String formatPrice(double? val) {
    if (val == null) return '';
    final rounded = val.roundToDouble();
    if ((val - rounded).abs() < 1e-6) {
      return rounded.toInt().toString();
    }
    var s = val.toStringAsFixed(2);
    while (s.endsWith('0')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String formatOptionsSummary(List<MeituanOptionItem> items, {bool showPrice = false}) {
    if (items.isEmpty) return '';
    final grouped = <String, List<MeituanOptionItem>>{};
    for (final it in items) {
      grouped.putIfAbsent(it.groupName, () => []).add(it);
    }
    final parts = <String>[];
    for (final entry in grouped.entries) {
      final opts = entry.value;
      final first = opts.first;
      final ruleBits = <String>[];
      if (first.requiredFlag == '是') ruleBits.add('必选');
      if (first.minSelect.isNotEmpty || first.maxSelect.isNotEmpty) {
        ruleBits.add('选${first.minSelect.isEmpty ? '0' : first.minSelect}-${first.maxSelect.isEmpty ? '不限' : first.maxSelect}');
      }
      final ruleTxt = ruleBits.isEmpty ? '' : '(${ruleBits.join(',')})';
      final optStrs = <String>[];
      for (final o in opts) {
        if (showPrice && o.addPrice > 0) {
          optStrs.add('${o.optionName}(+${formatPrice(o.addPrice)}元)');
        } else if (showPrice) {
          optStrs.add('${o.optionName}(0元)');
        } else {
          optStrs.add(o.optionName);
        }
      }
      parts.add('${entry.key}$ruleTxt: ${optStrs.join(' / ')}');
    }
    return parts.join('; ');
  }

  static String formatComboSummary(List<MeituanComboGroup> groups) {
    if (groups.isEmpty) return '';
    final out = <String>[];
    for (final g in groups) {
      String rule = '';
      if (g.minSelect.isNotEmpty && g.maxSelect.isNotEmpty && g.minSelect == g.maxSelect) {
        final mn = int.tryParse(g.minSelect) ?? 0;
        rule = g.items.length > mn && mn > 0 ? '${g.items.length}选$mn' : '固定${g.minSelect}份';
      } else if (g.minSelect.isNotEmpty || g.maxSelect.isNotEmpty) {
        rule = '选${g.minSelect.isEmpty ? '0' : g.minSelect}-${g.maxSelect.isEmpty ? '不限' : g.maxSelect}';
      } else {
        rule = g.groupType;
      }
      final head = rule.isNotEmpty ? '[${g.groupName}($rule)]' : '[${g.groupName}]';
      final cstrs = <String>[];
      for (final ch in g.items) {
        final specT = ch.childSpec.isNotEmpty ? '(${ch.childSpec})' : '';
        final cntT = ch.count > 1 ? 'x${ch.count}' : '';
        final addT = ch.addPrice > 0 ? '(+${formatPrice(ch.addPrice)}元)' : '';
        cstrs.add('${ch.childName}$specT$cntT$addT');
      }
      out.add('$head ${cstrs.join(' / ')}');
    }
    return out.join('; ');
  }

  // -------------------- Internal parsing helpers --------------------

  static String _cleanText(dynamic val) {
    if (val == null) return '';
    final s = val.toString().replaceAll('\r\n', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ').trim();
    return s.replaceAll(RegExp(r'\s{2,}'), ' ');
  }

  static String _safeId(dynamic val) {
    if (val == null || val is bool) return '';
    if (val is num) {
      if (val.toInt() == 0) return '';
      return val.toInt().toString();
    }
    final s = val.toString().trim();
    if (s.isEmpty || s == '0' || s == 'null' || s == 'None') return '';
    return s;
  }

  static double? _safeDouble(dynamic val) {
    if (val == null || val is bool) return null;
    if (val is num) return double.parse(val.toDouble().toStringAsFixed(2));
    final s = val.toString().trim().replaceAll('¥', '').replaceAll('￥', '').replaceAll('元', '');
    if (s.isEmpty) return null;
    final parsed = double.tryParse(s);
    if (parsed == null) return null;
    return double.parse(parsed.toStringAsFixed(2));
  }

  static int? _safeInt(dynamic val) {
    if (val == null || val is bool) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    final parsed = double.tryParse(val.toString().trim());
    return parsed?.toInt();
  }

  static String _stableHash(String input) {
    int hash = 0x811c9dc5;
    for (final unit in utf8.encode(input)) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static bool _isVirtualCategory(String name, Map<String, dynamic>? tagObj) {
    if (tagObj != null) {
      final tagType = _safeInt(tagObj['type'] ?? tagObj['tag_type']);
      if (tagType != null && const {1, 2, 3, 5, 11, 12, 13}.contains(tagType)) {
        return true;
      }
      final tagId = (tagObj['tag']?.toString() ?? '').toLowerCase();
      for (final k in const ['activity', 'discount', 'hot', 'recommend', 'act_']) {
        if (tagId.contains(k)) return true;
      }
    }
    if (name.isEmpty) return true;
    for (final k in _virtualCategoryKeywords) {
      if (name.contains(k)) return true;
    }
    return false;
  }

  static List<String> _extractImages(Map<String, dynamic> obj) {
    final urls = <String>[];

    void addUrl(dynamic u) {
      if (u is String && u.trim().isNotEmpty) {
        final orig = MeituanImageCollector.normalizeOriginalUrl(u);
        if (orig.startsWith('http') && !urls.contains(orig)) {
          urls.add(orig);
        }
      } else if (u is Map) {
        for (final k in const ['url', 'pic_url', 'picture', 'picUrl', 'imageUrl', 'img', 'origin_url']) {
          if (u[k] != null) addUrl(u[k]);
        }
      }
    }

    for (final k in const [
      'picture', 'pic_url', 'picUrl', 'image', 'image_url', 'imageUrl',
      'main_pic', 'cover', 'head_pic_url', 'sku_pic',
    ]) {
      if (obj[k] != null) addUrl(obj[k]);
    }

    for (final lk in const ['pictures', 'picture_list', 'pic_list', 'pics', 'images', 'image_list', 'spu_pics']) {
      final arr = obj[lk];
      if (arr is List) {
        for (final it in arr) {
          addUrl(it);
        }
      } else if (arr is String && arr.trim().isNotEmpty) {
        for (final part in arr.split(RegExp(r'[,;\n]+'))) {
          addUrl(part);
        }
      }
    }

    return urls;
  }

  static String _detectSingleNoDelivery(Map<String, dynamic> spu, Map<String, dynamic>? sku, String category) {
    for (final obj in [if (sku != null) sku, spu]) {
      for (final k in const [
        'single_order_no_delivery',
        'singleOrderNoDelivery',
        'not_single_delivery',
        'is_single_no_delivery',
        'single_no_delivery',
        'only_with_main',
      ]) {
        final v = obj[k];
        if (v == true || v == 1 || v == '1' || v == 'true' || v == 'True' || v == '是') {
          return '是';
        }
      }
      if (_safeInt(obj['delivery_type']) == 2) {
        return '是';
      }
    }

    final bag = <String>[category];
    for (final obj in [if (sku != null) sku, spu]) {
      for (final k in const [
        'status_description', 'tag_content', 'tag_name', 'name', 'description',
        'promotion_info', 'label_text', 'sub_title', 'spu_tag_name', 'delivery_tip',
      ]) {
        if (obj[k] != null) bag.add(obj[k].toString());
      }
      for (final lk in const [
        'product_label_picture_list', 'label_list', 'labels', 'spu_tags',
        'tags', 'tag_list', 'product_tags', 'extra_tags',
      ]) {
        final arr = obj[lk];
        if (arr is List) {
          for (final item in arr) {
            if (item is String) {
              bag.add(item);
            } else if (item is Map) {
              for (final tk in const ['text', 'name', 'content', 'label', 'title', 'tag_name', 'desc']) {
                if (item[tk] != null) bag.add(item[tk].toString());
              }
            }
          }
        }
      }
    }

    final joined = bag.join(' ');
    for (final kw in _singleNoDeliveryKeywords) {
      if (joined.contains(kw)) return '是';
    }
    return '否';
  }

  static (List<MeituanOptionItem>, List<MeituanOptionItem>) _parseAttrsAndToppings(
    Map<String, dynamic> spu,
    Map<String, dynamic>? sku,
  ) {
    final attrs = <MeituanOptionItem>[];
    final toppings = <MeituanOptionItem>[];
    final seenAttr = <String>{};
    final seenTop = <String>{};

    void push(
      List<MeituanOptionItem> target,
      Set<String> seen,
      String group,
      String opt, {
      double addPrice = 0.0,
      String requiredFlag = '',
      dynamic minS,
      dynamic maxS,
      dynamic maxC,
    }) {
      final g = _cleanText(group).isNotEmpty ? _cleanText(group) : '默认';
      final o = _cleanText(opt);
      if (o.isEmpty) return;
      final roundedP = double.parse(addPrice.toStringAsFixed(2));
      final sig = '$g||$o||$roundedP';
      if (!seen.add(sig)) return;
      target.add(MeituanOptionItem(
        groupName: g,
        optionName: o,
        addPrice: roundedP,
        requiredFlag: requiredFlag,
        minSelect: minS == null ? '' : minS.toString(),
        maxSelect: maxS == null ? '' : maxS.toString(),
        maxCount: maxC == null ? '' : maxC.toString(),
      ));
    }

    String boolStr(dynamic v) {
      if (v == true || v == 1 || v == '1' || v == 'true') return '是';
      if (v == false || v == 0 || v == '0' || v == 'false') return '否';
      return '';
    }

    final containers = [spu, if (sku != null) sku];

    // 1. 标准属性（若含加价或组名为小料/加料/配料，自动归入小料）
    for (final c in containers) {
      for (final ak in const ['attrs', 'spu_attrs', 'sale_attrs', 'properties', 'food_attr', 'attr_list', 'property_list']) {
        final arr = c[ak];
        if (arr is! List) continue;
        for (final grp in arr) {
          if (grp is! Map) continue;
          final gname = _cleanText(grp['name'] ?? grp['attr_name'] ?? grp['title'] ?? grp['propertyName'] ?? '属性');
          final reqFlag = grp['required'] ?? grp['is_required'] ?? grp['must_select'];
          final reqStr = boolStr(reqFlag);
          final minS = grp['min_select'] ?? grp['min_count'];
          final maxS = grp['max_select'] ?? grp['max_count'];
          final values = grp['values'] ?? grp['attr_values'] ?? grp['options'] ?? grp['items'] ?? grp['value_list'];
          if (values is! List) continue;
          for (final v in values) {
            if (v is String) {
              push(attrs, seenAttr, gname, v, requiredFlag: reqStr, minS: minS, maxS: maxS);
            } else if (v is Map) {
              final oname = _cleanText(v['value'] ?? v['name'] ?? v['text'] ?? v['title'] ?? '');
              final p = _safeDouble(v['price'] ?? v['add_price'] ?? v['extra_price']) ?? 0.0;
              final isTopName = gname.contains('小料') ||
                  gname.contains('加料') ||
                  gname.contains('加购') ||
                  gname.contains('配料') ||
                  gname.contains('配菜');
              if (p > 0 || isTopName) {
                push(toppings, seenTop, gname, oname,
                    addPrice: p, requiredFlag: reqStr, minS: minS, maxS: maxS, maxC: v['max_count']);
              } else {
                push(attrs, seenAttr, gname, oname, requiredFlag: reqStr, minS: minS, maxS: maxS);
              }
            }
          }
        }
      }
    }

    // 2. 显式小料/加料分组
    for (final c in containers) {
      for (final tk in const [
        'topping_groups', 'toppingGroups', 'toppings', 'topping_list', 'toppingList',
        'ingredient_groups', 'ingredientGroups', 'ingredients',
        'add_ons', 'addons', 'extra_attrs', 'material_groups', 'premium_attrs',
        'dish_add_ons', 'side_dishes',
      ]) {
        final arr = c[tk];
        if (arr is! List) continue;
        for (final item in arr) {
          if (item is! Map) continue;
          final subItems = item['toppings'] ??
              item['topping_list'] ??
              item['toppingList'] ??
              item['items'] ??
              item['values'] ??
              item['options'] ??
              item['ingredients'] ??
              item['sub_list'] ??
              item['details'];
          if (subItems is List && subItems.isNotEmpty) {
            final gname = _cleanText(item['name'] ?? item['group_name'] ?? item['groupName'] ?? item['title'] ?? '小料');
            final minS = item['min_select'] ?? item['minSelect'] ?? item['min_count'];
            final maxS = item['max_select'] ?? item['maxSelect'] ?? item['max_count'];
            dynamic reqV = item['required'] ?? item['mandatory'];
            if (reqV == null && (_safeInt(minS) ?? 0) > 0) reqV = true;
            final reqStr = boolStr(reqV);
            for (final sub in subItems) {
              if (sub is String) {
                push(toppings, seenTop, gname, sub, requiredFlag: reqStr, minS: minS, maxS: maxS);
              } else if (sub is Map) {
                final oname = _cleanText(sub['name'] ?? sub['topping_name'] ?? sub['value'] ?? sub['title'] ?? '');
                final p = _safeDouble(sub['price'] ?? sub['add_price'] ?? sub['extra_price']) ?? 0.0;
                final mc = sub['limit_stock'] ?? sub['max_count'] ?? sub['max_num'] ?? sub['maxSelect'];
                push(toppings, seenTop, gname, oname,
                    addPrice: p, requiredFlag: reqStr, minS: minS, maxS: maxS, maxC: mc);
              }
            }
          } else {
            final oname = _cleanText(item['name'] ?? item['topping_name'] ?? item['value'] ?? item['title'] ?? '');
            if (oname.isNotEmpty) {
              final gname = _cleanText(item['group_name'] ?? item['groupName'] ?? '小料');
              final p = _safeDouble(item['price'] ?? item['add_price'] ?? item['extra_price']) ?? 0.0;
              push(toppings, seenTop, gname, oname, addPrice: p, maxC: item['max_count']);
            }
          }
        }
      }
    }

    return (attrs, toppings);
  }

  static (String, List<MeituanComboGroup>) _extractComboGroups(
    Map<String, dynamic> spu,
    Map<String, dynamic>? sku,
  ) {
    final groupsRaw = <dynamic>[];
    bool detectedCombo = false;
    String comboKindHint = '';

    final baseObjs = [spu, if (sku != null) sku];
    for (final obj in baseObjs) {
      final ptype = _safeInt(obj['product_type'] ?? obj['spu_type'] ?? obj['type'] ?? obj['package_type']);
      if (ptype == 11 ||
          obj['is_combo'] == 1 ||
          obj['is_combo'] == true ||
          obj['is_combo'] == '1' ||
          obj['set_meal'] == 1 ||
          obj['set_meal'] == true ||
          obj['setMeal'] == 1 ||
          obj['setMeal'] == true) {
        detectedCombo = true;
      }
      final ck = obj['combo_type'] ?? obj['comboType'] ?? obj['package_type_name'];
      if (ck != null && ck.toString().trim().isNotEmpty) {
        comboKindHint = ck.toString().trim();
        detectedCombo = true;
      }
    }

    final containers = <Map<String, dynamic>>[...baseObjs];
    for (final base in List<Map<String, dynamic>>.from(containers)) {
      for (final nk in const [
        'combo_info', 'comboInfo', 'combo_detail', 'comboDetail',
        'package_info', 'packageInfo', 'meal_info', 'sku_combo',
        'combo', 'group_combo', 'meituanCombo',
      ]) {
        final sub = base[nk];
        if (sub is Map) {
          detectedCombo = true;
          containers.add(Map<String, dynamic>.from(sub));
        } else if (sub is List && sub.isNotEmpty) {
          detectedCombo = true;
          groupsRaw.addAll(sub);
        }
      }
    }

    for (final c in containers) {
      for (final gk in const [
        'combo_groups', 'comboGroups', 'group_list', 'groupList',
        'package_groups', 'packageGroups', 'groups', 'sku_combos',
        'skuCombos', 'combo_sku_list', 'combo_items', 'sub_items',
        'package_items', 'meal_groups', 'dish_groups',
      ]) {
        final arr = c[gk];
        if (arr is List && arr.isNotEmpty) {
          detectedCombo = true;
          groupsRaw.addAll(arr);
        }
      }
    }

    final parsedGroups = <MeituanComboGroup>[];
    final seenGroupSig = <String>{};

    for (int i = 0; i < groupsRaw.length; i++) {
      final raw = groupsRaw[i];
      if (raw is! Map) continue;
      final g = Map<String, dynamic>.from(raw);

      final nested = g['groups'] ?? g['combo_groups'] ?? g['group_list'];
      final hasDirectChildren = g.containsKey('items') ||
          g.containsKey('skus') ||
          g.containsKey('foods') ||
          g.containsKey('spus') ||
          g.containsKey('details') ||
          g.containsKey('dishes') ||
          g.containsKey('sub_items') ||
          g.containsKey('combo_skus');
      if (nested is List && nested.isNotEmpty && !hasDirectChildren) {
        for (final ng in nested) {
          if (ng is Map) groupsRaw.add(ng);
        }
        continue;
      }

      dynamic childList = g['items'] ??
          g['combo_skus'] ??
          g['comboSkus'] ??
          g['skus'] ??
          g['foods'] ??
          g['spus'] ??
          g['details'] ??
          g['dishes'] ??
          g['sub_items'] ??
          g['options'] ??
          g['sku_list'] ??
          g['food_list'];

      String gname;
      String gtypeRaw;
      int? minS;
      int? maxS;
      String rep;

      if (childList is! List) {
        if (g.containsKey('name') ||
            g.containsKey('spu_name') ||
            g.containsKey('food_name') ||
            g.containsKey('sku_name') ||
            g.containsKey('sub_name')) {
          childList = [g];
          gname = '固定搭配';
          gtypeRaw = '固定搭配';
          minS = 1;
          maxS = 1;
          rep = '否';
        } else {
          continue;
        }
      } else {
        gname = _cleanText(g['name'] ?? g['group_name'] ?? g['groupName'] ?? g['title'] ?? '套餐分组${i + 1}');
        final gtCode = (g['group_type'] ?? g['type'] ?? '').toString().toUpperCase();
        if (gtCode == '1' || gtCode == 'FIXED' || gtCode == '固定' || gtCode == '固定搭配') {
          gtypeRaw = '固定搭配';
        } else if (gtCode == '2' ||
            gtCode == 'OPTIONAL' ||
            gtCode == 'CUSTOM' ||
            gtCode == 'GROUP_CHOOSE' ||
            gtCode == '可选' ||
            gtCode == '分组可选') {
          gtypeRaw = '分组可选';
        } else {
          gtypeRaw = _cleanText(g['rule_desc'] ?? '');
        }
        minS = _safeInt(g['min_select'] ?? g['min_count'] ?? g['select_count']);
        maxS = _safeInt(g['max_select'] ?? g['max_count'] ?? g['select_count']);
        final repV = g['repeatable'] ?? g['can_repeat'] ?? g['repeat_select'];
        if (repV == true || repV == 1 || repV == '1' || repV == 'true') {
          rep = '是';
        } else if (repV == false || repV == 0 || repV == '0' || repV == 'false') {
          rep = '否';
        } else {
          rep = '';
        }
      }

      final parsedChildren = <MeituanComboChild>[];
      for (final chRaw in childList) {
        if (chRaw is! Map) continue;
        final ch = Map<String, dynamic>.from(chRaw);
        final cname = _cleanText(
          ch['name'] ?? ch['spu_name'] ?? ch['spuName'] ?? ch['food_name'] ?? ch['foodName'] ?? ch['sub_name'] ?? ch['title'],
        );
        if (cname.isEmpty) continue;
        final cspec = _cleanText(ch['spec'] ?? ch['sku_spec'] ?? ch['skuSpec'] ?? ch['sku_name'] ?? '');
        final cnt = _safeInt(ch['count'] ?? ch['num'] ?? ch['quantity'] ?? ch['piece']) ?? 1;
        final addP = _safeDouble(ch['add_price'] ?? ch['extra_price'] ?? ch['append_price'] ?? ch['surcharge']) ?? 0.0;
        final origP = _safeDouble(ch['origin_price'] ?? ch['price'] ?? ch['single_price']);
        final defV = ch['default_selected'] ?? ch['is_default'] ?? ch['selected'];
        final defStr = (defV == true || defV == 1 || defV == '1')
            ? '是'
            : ((defV == false || defV == 0 || defV == '0') ? '否' : '');
        final imgs = _extractImages(ch);
        parsedChildren.add(MeituanComboChild(
          childSpu: _safeId(ch['spu_id'] ?? ch['spuId'] ?? ch['food_id'] ?? ch['id']),
          childSku: _safeId(ch['sku_id'] ?? ch['skuId']),
          childName: cname,
          childSpec: cspec,
          count: cnt > 0 ? cnt : 1,
          addPrice: addP,
          originPrice: origP,
          defaultSelected: defStr,
          picUrl: imgs.isNotEmpty ? imgs.first : '',
        ));
      }

      if (parsedChildren.isEmpty) continue;

      if (gtypeRaw.isEmpty) {
        if (minS != null && maxS != null && minS == maxS && minS == parsedChildren.length) {
          gtypeRaw = '固定搭配';
        } else if (parsedChildren.length > 1 && (maxS ?? 1) < parsedChildren.length) {
          gtypeRaw = '分组可选';
        } else {
          gtypeRaw = '套餐分组';
        }
      }

      final sig = '$gname|${parsedChildren.map((x) => '${x.childName}:${x.childSpec}:${x.count}').join('|')}';
      if (!seenGroupSig.add(sig)) continue;

      parsedGroups.add(MeituanComboGroup(
        groupIndex: parsedGroups.length + 1,
        groupName: gname,
        groupType: gtypeRaw,
        minSelect: minS == null ? '' : minS.toString(),
        maxSelect: maxS == null ? '' : maxS.toString(),
        repeatable: rep,
        items: parsedChildren,
      ));
    }

    if (parsedGroups.isNotEmpty) detectedCombo = true;
    if (!detectedCombo) return ('否', const []);

    final hintUpper = comboKindHint.toUpperCase();
    if (hintUpper == '1' || hintUpper == 'FIXED' || hintUpper == '固定套餐' || hintUpper == '固定搭配') {
      return ('固定套餐', parsedGroups);
    }
    if (hintUpper == '2' ||
        hintUpper == 'CUSTOM' ||
        hintUpper == 'GROUP_CHOOSE' ||
        hintUpper == '可选套餐' ||
        hintUpper == '分组可选') {
      return ('可选套餐', parsedGroups);
    }
    if (parsedGroups.isNotEmpty) {
      if (parsedGroups.any((g) => g.groupType == '分组可选')) return ('可选套餐', parsedGroups);
      if (parsedGroups.every((g) => g.groupType == '固定搭配')) return ('固定套餐', parsedGroups);
    }
    return ('组合套餐', parsedGroups);
  }

  static (String, String, List<(MeituanMediaKind, String)>) _extractPoiMeta(Map<String, dynamic> payload) {
    String shopName = '';
    String shopId = '';
    final decoHints = <(MeituanMediaKind, String)>[];

    final data = payload['data'] is Map ? Map<String, dynamic>.from(payload['data'] as Map) : payload;
    final candidates = <Map<String, dynamic>>[data];
    for (final k in const ['poi_info', 'poiInfo', 'shop_info', 'shopInfo', 'wm_poi_info', 'base_info', 'poi']) {
      if (data[k] is Map) {
        candidates.add(Map<String, dynamic>.from(data[k] as Map));
      }
    }

    const decoFieldMap = <String, MeituanMediaKind>{
      'pic_url': MeituanMediaKind.logo,
      'poi_pic_url': MeituanMediaKind.logo,
      'head_pic_url': MeituanMediaKind.signboard,
      'poi_back_pic_url': MeituanMediaKind.signboard,
      'bg_pic_url': MeituanMediaKind.signboard,
      'banner_url': MeituanMediaKind.poster,
    };

    for (final c in candidates) {
      if (shopName.isEmpty) {
        for (final nk in const ['name', 'poi_name', 'poiName', 'shop_name', 'shopName', 'wm_poi_name']) {
          final v = c[nk];
          if (v is String && v.trim().length >= 2) {
            final clean = _cleanText(v);
            shopName = clean.length > 50 ? clean.substring(0, 50) : clean;
            break;
          }
        }
      }
      if (shopId.isEmpty) {
        for (final ik in const ['wm_poi_id_str', 'poi_id_str', 'wm_poi_id', 'poi_id', 'poiId', 'id', 'shop_id']) {
          final sid = _safeId(c[ik]);
          if (sid.isNotEmpty) {
            shopId = sid;
            break;
          }
        }
      }
      for (final entry in decoFieldMap.entries) {
        final val = c[entry.key];
        if (val is String && val.contains('meituan.net')) {
          decoHints.add((entry.value, val));
        }
      }
    }

    return (shopName, shopId, decoHints);
  }

  static void _walkCollectSpuGroups(
    dynamic node,
    List<(String, bool, List<Map<String, dynamic>>)> outGroups,
    int depth,
  ) {
    if (depth > 6) return;
    if (node is Map) {
      final map = Map<String, dynamic>.from(node);

      // Pattern 1: food_spu_tags / spu_tags / tag_list / category_list
      for (final lk in const [
        'food_spu_tags', 'spu_tags', 'tag_list', 'category_list',
        'categories', 'menu_list', 'spu_tag_list', 'tagList',
      ]) {
        final arr = map[lk];
        if (arr is! List || arr.isEmpty) continue;
        for (final rawTag in arr) {
          if (rawTag is! Map) continue;
          final tagObj = Map<String, dynamic>.from(rawTag);
          final catName = _cleanText(tagObj['name'] ?? tagObj['tag_name'] ?? tagObj['category_name'] ?? '');
          final isVirt = _isVirtualCategory(catName, tagObj);
          final spus = tagObj['spus'] ?? tagObj['product_list'] ?? tagObj['spu_list'] ?? tagObj['foods'] ?? tagObj['items'];
          if (spus is List && spus.isNotEmpty) {
            final list = spus.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
            if (list.isNotEmpty) outGroups.add((catName, isVirt, list));
          }
          final subTags = tagObj['tags'] ?? tagObj['sub_tags'] ?? tagObj['children'];
          if (subTags is List) {
            for (final rawSt in subTags) {
              if (rawSt is! Map) continue;
              final st = Map<String, dynamic>.from(rawSt);
              final stName = _cleanText(st['name'] ?? st['tag_name'] ?? catName);
              final stSpus = st['spus'] ?? st['product_list'] ?? st['spu_list'];
              if (stSpus is List && stSpus.isNotEmpty) {
                final label = (catName.isNotEmpty && stName.isNotEmpty && catName != stName)
                    ? '$catName/$stName'
                    : (stName.isNotEmpty ? stName : catName);
                final list = stSpus.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                if (list.isNotEmpty) outGroups.add((label, isVirt, list));
              }
            }
          }
        }
      }

      // Pattern 2: paginated list endpoint (/poi/sputag/products, /poi/productlist)
      for (final pk in const ['product_spu_list', 'spu_list', 'spus', 'product_list', 'food_list']) {
        final arr = map[pk];
        if (arr is List && arr.isNotEmpty && arr.first is Map) {
          final sample = arr.first as Map;
          if (sample.containsKey('skus') ||
              sample.containsKey('min_price') ||
              sample.containsKey('spu_id') ||
              sample.containsKey('picture') ||
              sample.containsKey('price') ||
              sample.containsKey('name')) {
            final catName = _cleanText(map['tag_name'] ?? map['category_name'] ?? map['name'] ?? '');
            final isVirt = _isVirtualCategory(catName, catName.isNotEmpty ? map : null);
            final list = arr.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
            if (list.isNotEmpty) outGroups.add((catName, isVirt, list));
          }
        }
      }

      // Pattern 3: single product detail / combo detail
      for (final dk in const ['food_spu', 'spu', 'spu_info', 'product', 'wmProductSpu', 'combo_spu']) {
        final sub = map[dk];
        if (sub is Map && (sub['name'] != null || sub['spu_id'] != null || sub['id'] != null)) {
          final subMap = Map<String, dynamic>.from(sub);
          final catName = _cleanText(subMap['tag_name'] ?? subMap['category_name'] ?? map['tag_name'] ?? '');
          outGroups.add((catName, false, [subMap]));
        }
      }

      for (final wk in const ['data', 'result', 'container', 'poi_food_data', 'menu']) {
        final child = map[wk];
        if (child is Map || child is List) {
          _walkCollectSpuGroups(child, outGroups, depth + 1);
        }
      }
    } else if (node is List) {
      final limit = node.length > 100 ? 100 : node.length;
      for (int i = 0; i < limit; i++) {
        if (node[i] is Map) {
          _walkCollectSpuGroups(node[i], outGroups, depth + 1);
        }
      }
    }
  }

  static MeituanSpuItem? _normalizeSpu(
    Map<String, dynamic> spu,
    String category,
    bool isVirtualCat,
    String shopKey,
    String shopName,
    String shopId,
  ) {
    final name = _cleanText(spu['name'] ?? spu['spu_name'] ?? spu['food_name'] ?? spu['title']);
    if (name.isEmpty) return null;

    var spuId = _safeId(spu['id'] ?? spu['spu_id'] ?? spu['spuId'] ?? spu['food_id']);
    if (spuId.isEmpty) {
      spuId = 'SPU_${_stableHash('$shopName|$name')}';
    }

    final desc = _cleanText(spu['description'] ?? spu['desc'] ?? spu['food_desc'] ?? spu['intro'] ?? '');
    final spuImgs = _extractImages(spu);

    String monthSaled = '';
    if (spu['month_saled'] != null) {
      monthSaled = spu['month_saled'].toString();
    } else {
      final msTxt = _cleanText(spu['month_saled_content'] ?? spu['monthSaledContent'] ?? '');
      final m = RegExp(r'(\d+)').firstMatch(msTxt);
      monthSaled = m != null ? (m.group(1) ?? msTxt) : msTxt;
    }
    final praiseRaw = spu['praise_num'] ?? spu['praise_num_new'];
    final praise = praiseRaw == null ? '' : praiseRaw.toString();
    final promo = _cleanText(
      spu['promotion_info'] ?? spu['activity_tag'] ?? spu['discount_desc'] ?? spu['restrict_desc'] ?? '',
    );

    final (spuAttrs, spuToppings) = _parseAttrsAndToppings(spu, null);
    final (spuComboType, spuComboGroups) = _extractComboGroups(spu, null);

    final rawSkusField = spu['skus'] ?? spu['sku_list'] ?? spu['skuList'];
    final List<Map<String, dynamic>> rawSkus;
    if (rawSkusField is List && rawSkusField.isNotEmpty) {
      rawSkus = rawSkusField.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } else {
      rawSkus = [
        {
          'id': spu['sku_id'] ?? spuId,
          'spec': _cleanText(spu['spec'] ?? ''),
          'price': spu['min_price'] ?? spu['price'],
          'origin_price': spu['origin_price'] ?? spu['min_price'],
          'box_price': spu['box_price'] ?? spu['packing_fee'],
          'box_num': spu['box_num'] ?? 1,
          'min_order_count': spu['min_order_count'] ?? 1,
          'real_stock': spu['real_stock'] ?? spu['stock'],
          'status': spu['status'] ?? 0,
        },
      ];
    }

    final normalizedSkus = <String, MeituanSkuItem>{};
    for (int idx = 0; idx < rawSkus.length; idx++) {
      final sku = rawSkus[idx];
      final skuId = _safeId(sku['id'] ?? sku['sku_id'] ?? sku['skuId']);
      final resolvedSkuId = skuId.isNotEmpty ? skuId : '${spuId}_${idx + 1}';

      String spec = _cleanText(sku['spec'] ?? sku['sku_spec'] ?? sku['spec_name'] ?? sku['description'] ?? '');
      if (spec == desc && spec.length > 20) spec = '';

      double? pCur = _safeDouble(sku['price'] ?? sku['activity_price'] ?? spu['min_price']);
      double? pOrig = _safeDouble(sku['origin_price'] ?? sku['original_price']);
      final double? pAct = _safeDouble(sku['activity_price'] ?? sku['promotion_price'] ?? sku['discount_price']);

      if (pOrig == null && pCur != null) pOrig = pCur;
      if (pOrig != null && pCur != null && pOrig < pCur) {
        final tmp = pOrig;
        pOrig = pCur;
        pCur = tmp;
      }

      double? discountPrice;
      if (pAct != null && pOrig != null && pAct >= 0 && pAct < pOrig) {
        discountPrice = pAct;
      } else if (pOrig != null && pCur != null && pCur >= 0 && pCur < pOrig) {
        discountPrice = pCur;
      }

      final rawBoxPrice = _safeDouble(sku['box_price'] ?? sku['packing_fee'] ?? sku['package_fee'] ?? spu['box_price']);
      final boxNum = _safeInt(sku['box_num'] ?? spu['box_num']) ?? 1;
      final double? packingFee = rawBoxPrice != null
          ? double.parse((rawBoxPrice * (boxNum < 1 ? 1 : boxNum)).toStringAsFixed(2))
          : null;

      final minOrder = _safeInt(sku['min_order_count'] ?? spu['min_order_count']) ?? 1;
      final stockInt = _safeInt(sku['real_stock'] ?? sku['stock']);
      final String stockStr;
      if (stockInt == null) {
        stockStr = '';
      } else if (stockInt < 0) {
        stockStr = '无限';
      } else {
        stockStr = stockInt.toString();
      }

      final stVal = _safeInt(sku['status'] ?? spu['status']) ?? 0;
      final statusStr = (stockInt == 0 || stVal == 1 || stVal == 2) ? '售罄/下架' : '在售';

      final restrict = _safeInt(sku['restrict']) ?? 0;
      final skuPromoParts = <String>[];
      if (promo.isNotEmpty) skuPromoParts.add(promo);
      if (restrict > 0) skuPromoParts.add('限购$restrict份');
      final skuP = _cleanText(sku['promotion_info'] ?? '');
      if (skuP.isNotEmpty && !skuPromoParts.contains(skuP)) skuPromoParts.add(skuP);

      final skuImgs = _extractImages(sku);
      final allImgs = <String>[];
      for (final u in [...skuImgs, ...spuImgs]) {
        if (!allImgs.contains(u)) allImgs.add(u);
      }

      final (skuAttrs, skuToppings) = _parseAttrsAndToppings(spu, sku);
      final (skuComboType, skuComboGroups) = _extractComboGroups(spu, sku);

      normalizedSkus[resolvedSkuId] = MeituanSkuItem(
        skuId: resolvedSkuId,
        spec: spec,
        originPrice: pOrig,
        discountPrice: discountPrice,
        packingFee: packingFee,
        singleNoDelivery: _detectSingleNoDelivery(spu, sku, category),
        minOrderCount: minOrder,
        stock: stockStr,
        promo: skuPromoParts.join('; '),
        status: statusStr,
        attrs: skuAttrs.isNotEmpty ? skuAttrs : spuAttrs,
        toppings: skuToppings.isNotEmpty ? skuToppings : spuToppings,
        comboType: skuComboType != '否' ? skuComboType : spuComboType,
        comboGroups: skuComboGroups.isNotEmpty ? skuComboGroups : spuComboGroups,
        mainImage: allImgs.isNotEmpty ? allImgs.first : '',
        allImages: allImgs,
      );
    }

    return MeituanSpuItem(
      shopKey: shopKey,
      shopName: shopName,
      shopId: shopId,
      spuId: spuId,
      name: name,
      primaryCategory: isVirtualCat ? '' : category,
      fallbackCategory: category,
      extraCategories: (category.isNotEmpty && isVirtualCat) ? [category] : [],
      description: desc,
      monthSaled: monthSaled,
      praiseNum: praise,
      mainImage: spuImgs.isNotEmpty ? spuImgs.first : '',
      allImages: spuImgs,
      skus: normalizedSkus,
    );
  }

  static void _mergeSpu(MeituanSpuItem existing, MeituanSpuItem incoming) {
    if (existing.primaryCategory.isEmpty && incoming.primaryCategory.isNotEmpty) {
      existing.primaryCategory = incoming.primaryCategory;
    }
    if (incoming.fallbackCategory.isNotEmpty) {
      if (existing.fallbackCategory.isEmpty) {
        existing.fallbackCategory = incoming.fallbackCategory;
      }
      if (incoming.fallbackCategory != existing.primaryCategory &&
          !existing.extraCategories.contains(incoming.fallbackCategory)) {
        existing.extraCategories.add(incoming.fallbackCategory);
      }
    }
    for (final ec in incoming.extraCategories) {
      if (ec.isNotEmpty && ec != existing.primaryCategory && !existing.extraCategories.contains(ec)) {
        existing.extraCategories.add(ec);
      }
    }

    if (incoming.description.length > existing.description.length) {
      existing.description = incoming.description;
    }
    if (existing.monthSaled.isEmpty && incoming.monthSaled.isNotEmpty) {
      existing.monthSaled = incoming.monthSaled;
    }
    if (existing.praiseNum.isEmpty && incoming.praiseNum.isNotEmpty) {
      existing.praiseNum = incoming.praiseNum;
    }
    for (final u in incoming.allImages) {
      if (!existing.allImages.contains(u)) existing.allImages.add(u);
    }
    if (existing.mainImage.isEmpty && existing.allImages.isNotEmpty) {
      existing.mainImage = existing.allImages.first;
    }

    for (final entry in incoming.skus.entries) {
      final exSku = existing.skus[entry.key];
      final inSku = entry.value;
      if (exSku == null) {
        existing.skus[entry.key] = inSku;
      } else {
        if (exSku.spec.isEmpty && inSku.spec.isNotEmpty) exSku.spec = inSku.spec;
        exSku.originPrice ??= inSku.originPrice;
        exSku.discountPrice ??= inSku.discountPrice;
        exSku.packingFee ??= inSku.packingFee;
        if (inSku.singleNoDelivery == '是') exSku.singleNoDelivery = '是';
        if (inSku.attrs.length > exSku.attrs.length) exSku.attrs = inSku.attrs;
        if (inSku.toppings.length > exSku.toppings.length) exSku.toppings = inSku.toppings;
        if (inSku.comboType != '否') exSku.comboType = inSku.comboType;
        if (inSku.comboGroups.length > exSku.comboGroups.length) exSku.comboGroups = inSku.comboGroups;
        for (final u in inSku.allImages) {
          if (!exSku.allImages.contains(u)) exSku.allImages.add(u);
        }
        if (exSku.mainImage.isEmpty && exSku.allImages.isNotEmpty) {
          exSku.mainImage = exSku.allImages.first;
        }
      }
    }
  }
}
