import 'dart:typed_data';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:proxypin/meituan/meituan_image_collector.dart';
import 'package:proxypin/network/http/http.dart' as http;

void main() {
  const root = 'https://p1.meituan.net';
  final collector = MeituanImageCollector.instance;
  void image(String path) => collector.inspectRequest(http.HttpRequest(http.HttpMethod.get, '$root/$path'));
  List<MeituanMediaKind> kinds() => collector.items.value.map((e) => e.kind).toList();
  setUp(collector.clear);

  test('Point-of-sale gallery, header and carousel plus logo and video', () {
    image('0.441.100/business/a.webp');
    image('business/b.png%40pad_750w_288h.webp');
    image('754.0.100/business/c.jpg?t=1');
    image('1084.0.100/business/d.jpg?t=2');
    image('1084.0.100/business/kitchen_no_ts.jpg');
    image('192.0.100/waimaipoi/e.png.webp');
    image('decorationvideo/f.mp4?ts=1');
    expect(kinds().where((k) => k.isCoreDecor), unorderedEquals([
      MeituanMediaKind.gallery,
      MeituanMediaKind.signboard,
      MeituanMediaKind.poster,
      MeituanMediaKind.poster,
      MeituanMediaKind.logo,
      MeituanMediaKind.video,
    ]));
  });

  test('Sixi Yunchu live storefront: 1 logo, 1 padded signboard, 3 gallery, 1 single 754 poster, skip video covers', () {
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://p0.meituan.net/192.0.100/business/de870159c479703e5c9a04ba883d7e671221727.png.webp'));
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://p0.meituan.net/1084.0.100/business/8015cad52bd01123f66e55e083c0f9bb4521510.jpg@pad_750w_578h_847e55color@0_0_750_500a.webp'));
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://p1.meituan.net/0.441.100/business/43b294584dc18aa357fbe783204cded22078181.jpg.webp?t=1796025599658'));
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://p0.meituan.net/0.441.100/business/110b015ea418f87cea76db754ef45d361818093.jpg.webp?t=1796025613469'));
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://p0.meituan.net/0.441.100/business/e814ba49245c3fa7ba81a1eb2c11ae842062508.jpg.webp?t=1796025630246'));
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://p0.meituan.net/754.0.100/business/98b358937216cdcd201f5213208c806a3879638.jpg.webp?t=1796025527619'));
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
        'http://s3plus.meituan.net/v1/mss_0b65c6e091934c3284dbec4e190b16e7/decorationvideo/30005D13CDB0BED81EB71DB6D3154EC2.jpg'));
    expect(kinds().where((k) => k == MeituanMediaKind.logo).length, 1);
    expect(kinds().where((k) => k == MeituanMediaKind.signboard).length, 1);
    expect(kinds().where((k) => k == MeituanMediaKind.gallery).length, 3);
    expect(kinds().where((k) => k == MeituanMediaKind.poster).length, 1);
    expect(kinds().where((k) => k == MeituanMediaKind.video).length, 0);
  });

  test('Exact mappings on both CDN hosts take priority even without a timestamp', () {
    for (final host in ['p0.meituan.net','p1.meituan.net']) {
      final cases = {
        '754.0.100/business/cover.jpg.webp': MeituanMediaKind.poster,
        'business/cover.jpg@pad_750w_288h.webp': MeituanMediaKind.signboard,
        'business/cover.jpg?format=pad_750w': MeituanMediaKind.signboard,
        '1084.0.100/business/cover.jpg.webp?t=1': MeituanMediaKind.poster,
        '0.441.100/business/cover.jpg.webp': MeituanMediaKind.gallery,
        '192.0.100/business/cover.jpg.webp': MeituanMediaKind.logo,
      };
      for (final entry in cases.entries) {
        final url = 'https://$host/${entry.key}';
        expect(DecorRules.resolve(url, hint: MeituanMediaKind.poster, pixels: (240,330)).$1,entry.value, reason: url);
        expect(MeituanImageCollector.normalizeOriginalUrl(url),'https://$host/business/cover.jpg');
      }
    }
    expect(MeituanImageCollector.normalizeOriginalUrl('$root/0.441.100/business/animated.webp'), '$root/business/animated.webp');
  });

  test('Keep both complete signed video paths including non-mp4 URLs', () {
    for (final url in ['https://s3plus.meituan.net/decorationvideo/one.mp4?ts=1&x=abc',
        'https://s3plus.sankuai.com/sucai_video/two?ts=2&x=abc']) {
      collector.inspectRequest(http.HttpRequest(http.HttpMethod.get, url));
      expect(collector.items.value.first.kind, MeituanMediaKind.video);
      expect(collector.items.value.first.originalUrl, url);
    }
  });

  test('Nested modules, camelCase, arrays, encoded JSON and original-size URLs', () {
    collector.inspectText(jsonEncode({'data': {'poi_info': {
      'image_wall': [{'pic_url':'$root/business/one.webp'}, {'url':'//p1.meituan.net/business/two.jpg'}, '$root/business/three.gif'],
      'poiBackPicUrl': '$root/decorationfe/header.png',
      'modules': [jsonEncode({'module_type': 'poster', 'list': [{'imageUrl': '$root/business/banner.png'}]})],
      'pic_url': '$root/waimaipoi/brand.png',
    }}}));
    expect(kinds().where((k) => k == MeituanMediaKind.gallery).length, 3);
    expect(kinds(), containsAll([MeituanMediaKind.signboard, MeituanMediaKind.poster, MeituanMediaKind.logo]));
    expect(kinds().length, 6);
  });

  test('Sized shared media, encoded transformations and two-dimensional thumbnails', () {
    image('0.441.95/ingee/a.jpg');
    image('240.330.80/decorationfe/b.webp');
    image('waimaihosting/c.jpg@720w_240h');
    image('1084.0.100/dpmobile/d.webp?t=1');
    expect(kinds(), unorderedEquals([MeituanMediaKind.gallery, MeituanMediaKind.gallery,
        MeituanMediaKind.signboard, MeituanMediaKind.poster]));
  });

  test('Animated WebP VP8X dimensions rescue an unsized gallery response', () {
    final bytes = List<int>.filled(30, 0);
    bytes.setRange(0,4,ascii.encode('RIFF'));
    bytes.setRange(8,16,ascii.encode('WEBPVP8X'));
    bytes[20] = 2;
    bytes[24] = 239;
    bytes[27] = 73;
    bytes[28] = 1;
    expect(DecorRules.dimensions(bytes), (240,330));
    image('business/animated.webp');
    expect(kinds().single, MeituanMediaKind.decorOther);
    final req = http.HttpRequest(http.HttpMethod.get, '$root/business/animated.webp');
    final response = http.HttpResponse(http.HttpStatus.ok)..body = bytes;
    collector.inspectResponse(req, response);
    expect(kinds().single, MeituanMediaKind.gallery);
    expect(collector.imageResponses.value, 1);
  });

  test('PNG, JPEG, GIF headers and malformed packets', () {
    expect(DecorRules.dimensions([137,80,78,71,...List<int>.filled(12,0),0,0,2,238,0,0,1,32]), (750,288));
    expect(DecorRules.dimensions([255,216,255,192,0,8,8,1,74,0,240,0]), (240,330));
    expect(DecorRules.dimensions([71,73,70,56,57,97,240,0,74,1,0,0]), (240,330));
    expect(DecorRules.dimensions([255,216,255,192,255,255,8,1,74,0,240,0]), isNull);
    expect(DecorRules.resolve('$root/business/x.png',pixels:(750,288)).$1, MeituanMediaKind.signboard);
    expect(DecorRules.resolve('$root/business/y.png',pixels:(1084,542)).$1, MeituanMediaKind.poster);
  });

  test('Prefer semantic evidence over earlier CDN guesses, keep manual corrections', () async {
    image('1084.0.85/business/item.png.webp?t=1');
    expect(kinds().single,MeituanMediaKind.poster);
    image('business/item.png@pad_720w');
    expect(kinds().single,MeituanMediaKind.signboard);
    collector.inspectText(jsonEncode({'pictureWall': ['$root/business/item.png']}));
    expect(kinds().single,MeituanMediaKind.gallery);
    await collector.setImageKind(collector.items.value.single, MeituanMediaKind.poster);
    image('business/item.png@pad_750w');
    expect(kinds().single,MeituanMediaKind.poster);
  });

  test('Product photos, comments, video covers and unrelated origins stay out', () {
    image('0.441.100/wmproduct/dish.jpg');
    image('754.0.100/wmcomment/review.webp');
    image('decorationvideo/cover.jpg');
    collector.inspectText(jsonEncode({'food_spus':[{'poster':'$root/wmproduct/a.png'}],
      'image_wall':['https://p1.meituan.net.example.org/business/one.png','https://invalid.example/business/no.jpg']}));
    expect(kinds().where((k) => k.isCoreDecor), isEmpty);
  });

  test('Padded 1084 and 0.2448 are headers, never carousel posters', () {
    for (final size in ['1084.0.100','0.2448.100']) {
      final url = '$root/$size/business/header.png@pad_750w_578h_ff0011color@0_0_750_500a.webp';
      expect(DecorRules.resolve(url).$1, MeituanMediaKind.signboard);
      expect(MeituanImageCollector.normalizeOriginalUrl(url), '$root/business/header.png');
    }
    expect(DecorRules.resolve('$root/business/s.png', pixels: (692,390)).$1, MeituanMediaKind.signboard);
    expect(DecorRules.resolve('$root/business/p.png', pixels: (750,250)).$1, MeituanMediaKind.poster);
  });

  test('One padded header, three cards and two carousel banners in either order', () {
    final urls = [
      for (int i=1; i<=3; i++) '0.441.100/business/wall$i.png.webp?t=$i',
      '1084.0.100/business/sign.png@pad_750w_578h_ff0011color@0_0_750_500a.webp',
      '754.0.100/business/banner_a.png.webp?t=101',
      '754.0.100/business/banner_b.png.webp?t=102',
    ];
    for (final order in [urls,urls.reversed.toList(),[urls[4],urls[2],urls[3],urls[1],urls[5],urls[0]]]) {
      collector.clear();
      for (final s in order) { image(s); }
      for (final s in order.reversed) { image(s); }
      expect(kinds().where((k) => k == MeituanMediaKind.gallery).length,3);
      expect(kinds().where((k) => k == MeituanMediaKind.signboard).length,1);
      expect(kinds().where((k) => k == MeituanMediaKind.poster).length,2);
      expect(kinds().length,6);
      expect(collector.items.value.singleWhere((e) => e.kind == MeituanMediaKind.signboard).originalUrl,
          '$root/business/sign.png');
    }
  });

  test('A single 754 banner is still classified as poster, not signboard', () {
    image('1084.0.100/business/sign.png@pad_750w_578h');
    image('754.0.100/business/banner.png.webp?t=101');
    expect(kinds(), unorderedEquals([MeituanMediaKind.signboard, MeituanMediaKind.poster]));
  });

  test('A large menu cannot evict the earlier storefront', () {
    image('0.441.100/business/top.jpg');
    for (var i=0; i<830; i++) { image('wmproduct/dish$i.png'); }
    expect(kinds().length,800);
    expect(kinds().where((k) => k.isCoreDecor).single,MeituanMediaKind.gallery);
    collector.clear();
    expect(kinds(),isEmpty);
    expect(collector.imageResponses.value,0);
  });

  test('Plain HTTP gallery URL yields unscaled HTTPS source and a readable request', () {
    collector.inspectRequest(http.HttpRequest(http.HttpMethod.get,
      'http://p0.meituan.net/0.441.100/business/wall-a.png.webp'));
    expect(collector.visibleRequests.value, 1);
    expect(collector.items.value.single.originalUrl, 'https://p0.meituan.net/business/wall-a.png');
    collector.clear();
    expect(collector.visibleRequests.value, 0);
  });

  test('Invalid bodies and HTML cannot be exported as original media', () {
    final html = Uint8List.fromList(utf8.encode('<html>' * 200));
    expect(MeituanImageCollector.validOriginal(html, video: false),isFalse);
    expect(MeituanImageCollector.validOriginal(html, video: true),isFalse);
    final png = Uint8List.fromList([137,80,78,71,...List<int>.filled(12,0),
      0,0,0,240,0,0,1,74,...List<int>.filled(256,0)]);
    expect(MeituanImageCollector.validOriginal(png, video: false),isTrue);
    expect(MeituanImageCollector.validOriginal(png, video: true),isFalse);
  });
}
