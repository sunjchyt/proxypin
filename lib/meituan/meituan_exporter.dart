import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'package:proxypin/meituan/meituan_image_collector.dart';
import 'package:proxypin/meituan/meituan_product_collector.dart';

typedef ExportProgressCallback = void Function(String stage, int done, int total);

class ExportResultFile {
  final File file;
  final String fileName;
  final String mimeType;
  final int itemCount;
  final int imageCount;

  const ExportResultFile({
    required this.file,
    required this.fileName,
    required this.mimeType,
    required this.itemCount,
    this.imageCount = 0,
  });
}

/// 纯 Dart 美团商品表 (.xlsx / 带图 .xlsx / .csv) 与原图打包 (.zip) 导出引擎
/// 零新增第三方 pub 依赖，直接复用 archive 与 Flutter dart:ui 图像管线
class MeituanExporter {
  MeituanExporter._();

  static const List<String> mainSheetHeaders = [
    '店铺名称',
    '一级分类',
    '附加分类/标签',
    '商品名称',
    '规格',
    '原价',
    '折扣价',
    '打包费',
    '单点不送',
    '起购量',
    '库存',
    '月售',
    '点赞数',
    '商品描述',
    '属性',
    '小料',
    '是否套餐',
    '套餐对应的子商品',
    '活动/限购说明',
    '商品状态',
    '主图原图URL',
    '全部原图URL',
    '本地图片文件名',
    'SPU',
    'SKU',
  ];

  static const List<String> comboSheetHeaders = [
    '店铺名称',
    '套餐SPU',
    '套餐SKU',
    '套餐名称',
    '套餐规格',
    '套餐类型',
    '分组序号',
    '分组名称',
    '分组规则',
    '最少选',
    '最多选',
    '可重复选',
    '子商品SPU',
    '子商品SKU',
    '子商品名称',
    '子商品规格',
    '份数',
    '套餐加价',
    '子商品原价',
    '默认选中',
    '子商品原图URL',
  ];

  static const List<String> optionSheetHeaders = [
    '店铺名称',
    'SPU',
    'SKU',
    '商品名称',
    '一级分类',
    '类型',
    '维度/分组名称',
    '选项名称',
    '加价',
    '是否必选',
    '最少选',
    '最多选',
    '最大份数',
  ];

  static const List<String> decoSheetHeaders = [
    '素材分类',
    '媒体类型',
    '来源',
    '原图URL',
    '原始抓取URL',
    '捕获时间',
  ];

  /// 1. 导出 Excel (.xlsx)：支持纯数据表 或 带内嵌高清缩略图表格，包含 4 张完整工作表
  static Future<ExportResultFile> exportProductsXlsx({
    String shopKey = '',
    bool withImages = false,
    ExportProgressCallback? onProgress,
  }) async {
    final (mainRows, comboRows, optionRows) = MeituanProductCollector.instance.buildFlatTables(shopKey: shopKey);
    final decoItems = MeituanImageCollector.instance.items.value.where((e) => e.kind.isCoreDecor).toList();

    final Map<String, Uint8List> thumbByUrl = {};
    if (withImages) {
      final uniqueUrls = <String>{
        for (final r in mainRows)
          if (r.mainImage.isNotEmpty) r.mainImage,
      }.toList();
      int done = 0;
      onProgress?.call('正在下载并转换商品缩略图', 0, uniqueUrls.length);
      const int batchSize = 5;
      for (int i = 0; i < uniqueUrls.length; i += batchSize) {
        final batch = uniqueUrls.skip(i).take(batchSize).toList();
        await Future.wait(batch.map((url) async {
          final raw = await _fetchBytes(url);
          if (raw != null && raw.length >= 128) {
            final png = await _convertToThumbPng(raw, maxEdge: 120);
            if (png != null && png.isNotEmpty) {
              thumbByUrl[url] = png;
            }
          }
          done++;
          onProgress?.call('正在下载并转换商品缩略图', done, uniqueUrls.length);
        }));
      }
    }

    onProgress?.call('正在生成 Excel 表格', 1, 1);
    final xlsxBytes = _buildWorkbookBytes(
      mainRows: mainRows,
      comboRows: comboRows,
      optionRows: optionRows,
      decoItems: decoItems,
      withImages: withImages,
      thumbByUrl: thumbByUrl,
    );

    final prefix = _shopFilePrefix(shopKey, mainRows);
    final ts = _timestamp();
    final fileName = '${prefix}_商品表${withImages ? '_带图' : ''}_$ts.xlsx';
    final file = await _writeExportFile(fileName, xlsxBytes);
    return ExportResultFile(
      file: file,
      fileName: fileName,
      mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      itemCount: mainRows.length,
      imageCount: thumbByUrl.length,
    );
  }

  /// 2. 导出 UTF-8 BOM CSV（兼容手机 WPS / 电脑 Excel 直接打开不乱码）
  static Future<ExportResultFile> exportProductsCsv({String shopKey = ''}) async {
    final (mainRows, _, _) = MeituanProductCollector.instance.buildFlatTables(shopKey: shopKey);
    final sb = StringBuffer();
    sb.writeln(mainSheetHeaders.map(_csvEscape).join(','));
    for (final r in mainRows) {
      final cols = _mainRowValues(r).map((v) => _csvEscape(v?.toString() ?? '')).join(',');
      sb.writeln(cols);
    }
    final utf8Bytes = utf8.encode(sb.toString());
    final withBom = Uint8List(utf8Bytes.length + 3)
      ..[0] = 0xEF
      ..[1] = 0xBB
      ..[2] = 0xBF
      ..setRange(3, utf8Bytes.length + 3, utf8Bytes);

    final prefix = _shopFilePrefix(shopKey, mainRows);
    final fileName = '${prefix}_商品表_${_timestamp()}.csv';
    final file = await _writeExportFile(fileName, withBom);
    return ExportResultFile(
      file: file,
      fileName: fileName,
      mimeType: 'text/csv',
      itemCount: mainRows.length,
    );
  }

  /// 3. 导出全套交付包 ZIP（带图/纯数据 Excel + 按分类命名的商品高清原图 + 门店装修原图）
  static Future<ExportResultFile> exportFullBundleZip({
    String shopKey = '',
    bool includeExcel = true,
    bool withExcelImages = true,
    bool includeDecor = true,
    ExportProgressCallback? onProgress,
  }) async {
    final (mainRows, comboRows, optionRows) = MeituanProductCollector.instance.buildFlatTables(shopKey: shopKey);
    final decoItems = includeDecor
        ? MeituanImageCollector.instance.items.value.where((e) => e.kind.isCoreDecor).toList()
        : const <MeituanImageItem>[];

    final archive = Archive();
    final Map<String, Uint8List> rawCacheByUrl = {};
    final Map<String, Uint8List> thumbByUrl = {};

    // 收集全部待下载商品主图原图
    final uniqueProductUrls = <String>{
      for (final r in mainRows)
        if (r.mainImage.isNotEmpty) r.mainImage,
    }.toList();

    final totalTasks = uniqueProductUrls.length + decoItems.length;
    int doneTasks = 0;

    onProgress?.call('正在下载商品高清原图', 0, totalTasks);
    const int batchSize = 5;
    for (int i = 0; i < uniqueProductUrls.length; i += batchSize) {
      final batch = uniqueProductUrls.skip(i).take(batchSize).toList();
      await Future.wait(batch.map((url) async {
        final raw = await _fetchBytes(url);
        if (raw != null && raw.length >= 128) {
          rawCacheByUrl[url] = raw;
          if (includeExcel && withExcelImages) {
            final png = await _convertToThumbPng(raw, maxEdge: 120);
            if (png != null && png.isNotEmpty) {
              thumbByUrl[url] = png;
            }
          }
        }
        doneTasks++;
        onProgress?.call('正在下载商品高清原图', doneTasks, totalTasks);
      }));
    }

    // 写入商品原图并回填每行本地图片文件名
    final usedNames = <String>{};
    int savedProductImgs = 0;
    for (int idx = 0; idx < mainRows.length; idx++) {
      final r = mainRows[idx];
      if (r.mainImage.isEmpty) continue;
      final bytes = rawCacheByUrl[r.mainImage];
      if (bytes == null) continue;

      final ext = _detectExt(bytes, r.mainImage);
      final catDir = _sanitizeFileName(r.category, maxLen: 24);
      final base = _sanitizeFileName(
        r.spec.isNotEmpty ? '${r.name}_${r.spec}' : r.name,
        maxLen: 36,
      );
      String relPath = '商品原图/$catDir/$base.$ext';
      int dup = 2;
      while (!usedNames.add(relPath)) {
        relPath = '商品原图/$catDir/${base}_$dup.$ext';
        dup++;
      }
      r.localImageFile = relPath;
      archive.addFile(ArchiveFile(relPath, bytes.length, bytes));
      savedProductImgs++;
    }

    // 写入装修原图/视频
    int savedDecorCount = 0;
    if (decoItems.isNotEmpty) {
      for (int i = 0; i < decoItems.length; i += 4) {
        final batch = decoItems.skip(i).take(4).toList();
        await Future.wait(batch.map((item) async {
          Uint8List? bytes = await _fetchBytes(item.originalUrl, timeoutSec: item.isVideo ? 45 : 20);
          if ((bytes == null || bytes.length < 128) && item.rawUrl != item.originalUrl) {
            bytes = await _fetchBytes(item.rawUrl);
          }
          if ((bytes == null || bytes.length < 128) && item.cachePath != null) {
            final f = File(item.cachePath!);
            if (f.existsSync()) {
              bytes = await f.readAsBytes();
            }
          }
          if (bytes != null && bytes.length >= 128) {
            final folder = _decorFolderName(item.kind);
            final ext = item.isVideo ? 'mp4' : _detectExt(bytes, item.originalUrl);
            final tail = _urlTail(item.originalUrl);
            String relPath = '装修原图/$folder/${savedDecorCount + 1}_$tail.$ext';
            int dup = 2;
            while (!usedNames.add(relPath)) {
              relPath = '装修原图/$folder/${savedDecorCount + 1}_${tail}_$dup.$ext';
              dup++;
            }
            archive.addFile(ArchiveFile(relPath, bytes.length, bytes));
            savedDecorCount++;
          }
          doneTasks++;
          onProgress?.call('正在下载门店装修原图', doneTasks, totalTasks);
        }));
      }
    }

    final prefix = _shopFilePrefix(shopKey, mainRows);
    if (includeExcel) {
      onProgress?.call('正在写入 Excel 与压缩 ZIP', totalTasks, totalTasks);
      final xlsxBytes = _buildWorkbookBytes(
        mainRows: mainRows,
        comboRows: comboRows,
        optionRows: optionRows,
        decoItems: decoItems,
        withImages: withExcelImages,
        thumbByUrl: thumbByUrl,
      );
      final excelName = '${prefix}_商品表${withExcelImages ? '_带图' : ''}.xlsx';
      archive.addFile(ArchiveFile(excelName, xlsxBytes.length, xlsxBytes));
    }

    onProgress?.call('正在压缩打包 ZIP', totalTasks, totalTasks);
    final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final tag = includeExcel ? '全套表格原图' : '商品原图';
    final fileName = '${prefix}_${tag}_${_timestamp()}.zip';
    final file = await _writeExportFile(fileName, zipBytes);

    return ExportResultFile(
      file: file,
      fileName: fileName,
      mimeType: 'application/zip',
      itemCount: mainRows.length,
      imageCount: savedProductImgs + savedDecorCount,
    );
  }

  /// 4. 仅将「素材」页抓取到的门店装修原图/视频按分类文件夹打包成一个 ZIP
  static Future<ExportResultFile> exportDecorImagesZip({
    required List<MeituanImageItem> items,
    ExportProgressCallback? onProgress,
  }) async {
    final archive = Archive();
    final usedNames = <String>{};
    int done = 0;
    int saved = 0;

    onProgress?.call('正在打包装修高清原图', 0, items.length);
    for (int i = 0; i < items.length; i += 4) {
      final batch = items.skip(i).take(4).toList();
      await Future.wait(batch.map((item) async {
        Uint8List? bytes = await _fetchBytes(item.originalUrl, timeoutSec: item.isVideo ? 45 : 20);
        if ((bytes == null || bytes.length < 128) && item.rawUrl != item.originalUrl) {
          bytes = await _fetchBytes(item.rawUrl);
        }
        if ((bytes == null || bytes.length < 128) && item.cachePath != null) {
          final f = File(item.cachePath!);
          if (f.existsSync()) {
            bytes = await f.readAsBytes();
          }
        }
        if (bytes != null && bytes.length >= 128) {
          final folder = _decorFolderName(item.kind);
          final ext = item.isVideo ? 'mp4' : _detectExt(bytes, item.originalUrl);
          final tail = _urlTail(item.originalUrl);
          String relPath = '$folder/${(done + 1).toString().padLeft(2, '0')}_$tail.$ext';
          int dup = 2;
          while (!usedNames.add(relPath)) {
            relPath = '$folder/${(done + 1).toString().padLeft(2, '0')}_${tail}_$dup.$ext';
            dup++;
          }
          archive.addFile(ArchiveFile(relPath, bytes.length, bytes));
          saved++;
        }
        done++;
        onProgress?.call('正在打包装修高清原图', done, items.length);
      }));
    }

    onProgress?.call('正在压缩 ZIP 包', items.length, items.length);
    final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final fileName = '美团装修原图_${saved}项_${_timestamp()}.zip';
    final file = await _writeExportFile(fileName, zipBytes);

    return ExportResultFile(
      file: file,
      fileName: fileName,
      mimeType: 'application/zip',
      itemCount: saved,
      imageCount: saved,
    );
  }

  // -------------------- OOXML (.xlsx) Builder --------------------

  static Uint8List _buildWorkbookBytes({
    required List<ProductFlatRow> mainRows,
    required List<ComboFlatRow> comboRows,
    required List<OptionFlatRow> optionRows,
    required List<MeituanImageItem> decoItems,
    required bool withImages,
    required Map<String, Uint8List> thumbByUrl,
  }) {
    final archive = Archive();

    void addUtf8(String path, String content) {
      final data = utf8.encode(content);
      archive.addFile(ArchiveFile(path, data.length, data));
    }

    // 收集需要内嵌到 Sheet1 的图片
    final embeddedImages = <({int rowIdx1Based, String mediaPath, Uint8List pngBytes})>[];
    if (withImages) {
      int imgSeq = 0;
      for (int i = 0; i < mainRows.length; i++) {
        final url = mainRows[i].mainImage;
        final png = thumbByUrl[url];
        if (png != null && png.isNotEmpty) {
          imgSeq++;
          embeddedImages.add((
            rowIdx1Based: i + 2, // row 1 is header
            mediaPath: 'xl/media/image$imgSeq.png',
            pngBytes: png,
          ));
        }
      }
    }
    final hasDrawings = embeddedImages.isNotEmpty;

    // 1. [Content_Types].xml
    addUtf8('[Content_Types].xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  ${hasDrawings ? '<Default Extension="png" ContentType="image/png"/>' : ''}
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/worksheets/sheet3.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/worksheets/sheet4.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  ${hasDrawings ? '<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>' : ''}
</Types>''');

    // 2. _rels/.rels
    addUtf8('_rels/.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''');

    // 3. xl/workbook.xml
    addUtf8('xl/workbook.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="商品明细" sheetId="1" r:id="rId1"/>
    <sheet name="套餐子商品明细" sheetId="2" r:id="rId2"/>
    <sheet name="小料与属性明细" sheetId="3" r:id="rId3"/>
    <sheet name="门店装修素材" sheetId="4" r:id="rId4"/>
  </sheets>
</workbook>''');

    // 4. xl/_rels/workbook.xml.rels
    addUtf8('xl/_rels/workbook.xml.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>
  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet3.xml"/>
  <Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet4.xml"/>
  <Relationship Id="rId5" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>''');

    // 5. xl/styles.xml
    // Style 0: default
    // Style 1: header (navy fill, white bold text, centered, thin border)
    // Style 2: normal body (left, wrap, v-center, thin border)
    // Style 3: zebra body (light blue-gray fill, left, wrap, v-center, thin border)
    // Style 4: normal numeric (right, v-center, thin border)
    // Style 5: zebra numeric (light blue-gray fill, right, v-center, thin border)
    addUtf8('xl/styles.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="2">
    <font><sz val="10"/><color rgb="FF1F2937"/><name val="Microsoft YaHei"/></font>
    <font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Microsoft YaHei"/></font>
  </fonts>
  <fills count="4">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF1E3A8A"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFF8FAFC"/><bgColor indexed="64"/></patternFill></fill>
  </fills>
  <borders count="2">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border>
      <left style="thin"><color rgb="FFE2E8F0"/></left>
      <right style="thin"><color rgb="FFE2E8F0"/></right>
      <top style="thin"><color rgb="FFE2E8F0"/></top>
      <bottom style="thin"><color rgb="FFE2E8F0"/></bottom>
      <diagonal/>
    </border>
  </borders>
  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
  <cellXfs count="6">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>
    <xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>
  </cellXfs>
</styleSheet>''');

    // 6. Sheet 1: 商品明细
    final s1Headers = withImages ? ['商品图片', ...mainSheetHeaders] : mainSheetHeaders;
    final s1Widths = withImages
        ? <double>[14, 18, 14, 14, 24, 14, 9, 9, 9, 9, 8, 8, 8, 8, 28, 28, 30, 11, 36, 18, 10, 34, 34, 26, 16, 16]
        : <double>[18, 14, 14, 24, 14, 9, 9, 9, 9, 8, 8, 8, 8, 28, 28, 30, 11, 36, 18, 10, 34, 34, 26, 16, 16];
    final s1Rows = <List<dynamic>>[
      for (final r in mainRows) withImages ? ['', ..._mainRowValues(r)] : _mainRowValues(r),
    ];
    addUtf8(
      'xl/worksheets/sheet1.xml',
      _buildWorksheetXml(
        headers: s1Headers,
        rows: s1Rows,
        colWidths: s1Widths,
        bodyRowHeight: withImages ? 66.0 : 22.0,
        drawingRelId: hasDrawings ? 'rId1' : null,
      ),
    );

    // 7. Sheet 2: 套餐子商品明细
    final s2Rows = <List<dynamic>>[
      for (final c in comboRows)
        [
          c.shopName,
          c.comboSpu,
          c.comboSku,
          c.comboName,
          c.comboSpec,
          c.comboType,
          c.groupIndex,
          c.groupName,
          c.groupRule,
          c.minSelect,
          c.maxSelect,
          c.repeatable,
          c.childSpu,
          c.childSku,
          c.childName,
          c.childSpec,
          c.count,
          c.addPrice,
          c.originPrice,
          c.defaultSelected,
          c.picUrl,
        ],
    ];
    addUtf8(
      'xl/worksheets/sheet2.xml',
      _buildWorksheetXml(
        headers: comboSheetHeaders,
        rows: s2Rows,
        colWidths: const [18, 14, 14, 22, 12, 11, 9, 16, 14, 8, 8, 9, 14, 14, 22, 12, 8, 9, 10, 9, 32],
      ),
    );

    // 8. Sheet 3: 小料与属性明细
    final s3Rows = <List<dynamic>>[
      for (final o in optionRows)
        [
          o.shopName,
          o.spuId,
          o.skuId,
          o.productName,
          o.category,
          o.optionKind,
          o.groupName,
          o.optionName,
          o.addPrice,
          o.requiredFlag,
          o.minSelect,
          o.maxSelect,
          o.maxCount,
        ],
    ];
    addUtf8(
      'xl/worksheets/sheet3.xml',
      _buildWorksheetXml(
        headers: optionSheetHeaders,
        rows: s3Rows,
        colWidths: const [18, 14, 14, 22, 14, 8, 16, 18, 9, 9, 8, 8, 9],
      ),
    );

    // 9. Sheet 4: 门店装修素材
    final s4Rows = <List<dynamic>>[
      for (final d in decoItems)
        [
          d.kind.label,
          d.isVideo ? '视频' : '图片',
          d.source,
          d.originalUrl,
          d.rawUrl,
          d.capturedAt.toIso8601String(),
        ],
    ];
    addUtf8(
      'xl/worksheets/sheet4.xml',
      _buildWorksheetXml(
        headers: decoSheetHeaders,
        rows: s4Rows,
        colWidths: const [12, 10, 10, 48, 48, 22],
      ),
    );

    // 10. 若带图，写入 Drawing + Media
    if (hasDrawings) {
      addUtf8('xl/worksheets/_rels/sheet1.xml.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing1.xml"/>
</Relationships>''');

      final relSb = StringBuffer()
        ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
        ..writeln('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
      final drawSb = StringBuffer()
        ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
        ..writeln(
            '<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">');

      for (int i = 0; i < embeddedImages.length; i++) {
        final item = embeddedImages[i];
        final rId = 'rId${i + 1}';
        final picId = i + 2;
        final mediaName = 'image${i + 1}.png';
        archive.addFile(ArchiveFile(item.mediaPath, item.pngBytes.length, item.pngBytes));
        relSb.writeln(
            '  <Relationship Id="$rId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/$mediaName"/>');

        final rowZero = item.rowIdx1Based - 1;
        // 锚定在 A 列当前行，留微小边距，避免遮盖边框
        drawSb.writeln('''  <xdr:twoCellAnchor editAs="oneCell">
    <xdr:from><xdr:col>0</xdr:col><xdr:colOff>57150</xdr:colOff><xdr:row>$rowZero</xdr:row><xdr:rowOff>47625</xdr:rowOff></xdr:from>
    <xdr:to><xdr:col>0</xdr:col><xdr:colOff>876300</xdr:colOff><xdr:row>$rowZero</xdr:row><xdr:rowOff>790575</xdr:rowOff></xdr:to>
    <xdr:pic>
      <xdr:nvPicPr>
        <xdr:cNvPr id="$picId" name="ProductImg$picId"/>
        <xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr>
      </xdr:nvPicPr>
      <xdr:blipFill>
        <a:blip r:embed="$rId"/>
        <a:stretch><a:fillRect/></a:stretch>
      </xdr:blipFill>
      <xdr:spPr>
        <a:xfrm><a:off x="0" y="0"/><a:ext cx="819150" cy="742950"/></a:xfrm>
        <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
      </xdr:spPr>
    </xdr:pic>
    <xdr:clientData/>
  </xdr:twoCellAnchor>''');
      }

      relSb.writeln('</Relationships>');
      drawSb.writeln('</xdr:wsDr>');
      addUtf8('xl/drawings/_rels/drawing1.xml.rels', relSb.toString());
      addUtf8('xl/drawings/drawing1.xml', drawSb.toString());
    }

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  static String _buildWorksheetXml({
    required List<String> headers,
    required List<List<dynamic>> rows,
    required List<double> colWidths,
    double bodyRowHeight = 22.0,
    String? drawingRelId,
  }) {
    final sb = StringBuffer();
    sb.writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    sb.writeln(
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">');
    sb.writeln('  <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>');
    sb.writeln('  <sheetFormatPr defaultRowHeight="$bodyRowHeight"/>');

    if (colWidths.isNotEmpty) {
      sb.writeln('  <cols>');
      for (int i = 0; i < colWidths.length; i++) {
        sb.writeln('    <col min="${i + 1}" max="${i + 1}" width="${colWidths[i]}" customWidth="1"/>');
      }
      sb.writeln('  </cols>');
    }

    sb.writeln('  <sheetData>');
    // Header row (row 1)
    sb.write('    <row r="1" ht="26" customHeight="1">');
    for (int c = 0; c < headers.length; c++) {
      final ref = '${_colLetter(c + 1)}1';
      sb.write('<c r="$ref" s="1" t="inlineStr"><is><t>${_xmlEscape(headers[c])}</t></is></c>');
    }
    sb.writeln('</row>');

    // Body rows
    for (int rIdx = 0; rIdx < rows.length; rIdx++) {
      final rowNum = rIdx + 2;
      final isZebra = rIdx % 2 == 1;
      final row = rows[rIdx];
      sb.write('    <row r="$rowNum" ht="$bodyRowHeight" customHeight="1">');
      for (int c = 0; c < headers.length; c++) {
        final val = c < row.length ? row[c] : null;
        final ref = '${_colLetter(c + 1)}$rowNum';
        if (val == null) {
          sb.write('<c r="$ref" s="${isZebra ? 3 : 2}"/>');
        } else if (val is num && val.isFinite) {
          sb.write('<c r="$ref" s="${isZebra ? 5 : 4}"><v>$val</v></c>');
        } else {
          final str = val.toString();
          if (str.isEmpty) {
            sb.write('<c r="$ref" s="${isZebra ? 3 : 2}"/>');
          } else {
            sb.write('<c r="$ref" s="${isZebra ? 3 : 2}" t="inlineStr"><is><t xml:space="preserve">${_xmlEscape(str)}</t></is></c>');
          }
        }
      }
      sb.writeln('</row>');
    }
    sb.writeln('  </sheetData>');

    if (headers.isNotEmpty) {
      final lastCol = _colLetter(headers.length);
      final lastRow = rows.length + 1;
      sb.writeln('  <autoFilter ref="A1:$lastCol$lastRow"/>');
    }
    if (drawingRelId != null) {
      sb.writeln('  <drawing r:id="$drawingRelId"/>');
    }
    sb.writeln('</worksheet>');
    return sb.toString();
  }

  static List<dynamic> _mainRowValues(ProductFlatRow r) => [
        r.shopName,
        r.category,
        r.extraCategories,
        r.name,
        r.spec,
        r.originPrice,
        r.discountPrice,
        r.packingFee,
        r.singleNoDelivery,
        r.minOrderCount,
        r.stock,
        r.monthSaled,
        r.praiseNum,
        r.description,
        r.attrsText,
        r.toppingsText,
        r.comboType,
        r.comboSummary,
        r.promo,
        r.status,
        r.mainImage,
        r.allImages.join('\n'),
        r.localImageFile,
        r.spuId,
        r.skuId,
      ];

  static String _colLetter(int col1Based) {
    int n = col1Based;
    final chars = <int>[];
    while (n > 0) {
      n--;
      chars.add(65 + (n % 26));
      n ~/= 26;
    }
    return String.fromCharCodes(chars.reversed);
  }

  static String _xmlEscape(String input) {
    // 剔除 XML 1.0 不允许的控制字符，防止 Excel/WPS 打开报“发现不可读取的内容”
    final cleaned = input.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');
    return cleaned
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static String _csvEscape(String s) {
    if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  // -------------------- Image & File Utilities --------------------

  static Future<Uint8List?> _fetchBytes(String url, {int timeoutSec = 20}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 12);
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
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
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

  /// 通过 Flutter 内置 dart:ui 把任意格式图片（含 WebP/JPEG/PNG）转成轻量 120px PNG 嵌入 Excel
  static Future<Uint8List?> _convertToThumbPng(Uint8List rawBytes, {int maxEdge = 120}) async {
    ui.Codec? codec;
    ui.FrameInfo? frame;
    try {
      codec = await ui.instantiateImageCodec(rawBytes, targetWidth: maxEdge);
      frame = await codec.getNextFrame();
      final bd = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      return bd?.buffer.asUint8List();
    } catch (_) {
      return null;
    } finally {
      frame?.image.dispose();
      codec?.dispose();
    }
  }

  static String _detectExt(Uint8List bytes, String url) {
    if (bytes.length >= 12) {
      if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return 'png';
      if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'jpg';
      if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) return 'gif';
      if (bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50) {
        return 'webp';
      }
    }
    final low = url.toLowerCase();
    if (low.endsWith('.png')) return 'png';
    if (low.endsWith('.webp')) return 'webp';
    if (low.endsWith('.gif')) return 'gif';
    return 'jpg';
  }

  static String _decorFolderName(MeituanMediaKind kind) {
    switch (kind) {
      case MeituanMediaKind.signboard:
        return '01_店招';
      case MeituanMediaKind.poster:
        return '02_海报';
      case MeituanMediaKind.gallery:
        return '03_图片墙';
      case MeituanMediaKind.logo:
        return '04_门店LOGO';
      case MeituanMediaKind.video:
        return '05_装修视频';
      case MeituanMediaKind.decorOther:
        return '06_其他装修图';
      case MeituanMediaKind.dish:
        return '07_菜品图';
      case MeituanMediaKind.other:
        return '08_其他素材';
    }
  }

  static String _urlTail(String url) {
    final uri = Uri.tryParse(url);
    String base = (uri != null && uri.pathSegments.isNotEmpty) ? uri.pathSegments.last : 'media';
    base = base.replaceAll(RegExp(r'\.[^.]+$'), '');
    return _sanitizeFileName(base, maxLen: 20);
  }

  static String _shopFilePrefix(String shopKey, List<ProductFlatRow> rows) {
    String name = '';
    if (shopKey.isNotEmpty) {
      for (final s in MeituanProductCollector.instance.shops) {
        if (s.shopKey == shopKey) {
          name = s.shopName;
          break;
        }
      }
    }
    if (name.isEmpty && rows.isNotEmpty) {
      name = rows.first.shopName;
    }
    if (name.isEmpty) name = '美团店铺';
    return _sanitizeFileName(name, maxLen: 24);
  }

  static String _sanitizeFileName(String s, {int maxLen = 32}) {
    var clean = s.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), '_').trim();
    clean = clean.replaceAll(RegExp(r'_+'), '_');
    if (clean.isEmpty) clean = 'item';
    if (clean.length > maxLen) clean = clean.substring(0, maxLen);
    return clean;
  }

  static String _timestamp() {
    final dt = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}${two(dt.month)}${two(dt.day)}_${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
  }

  static Future<File> _writeExportFile(String fileName, Uint8List bytes) async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}meituan_exports');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}
