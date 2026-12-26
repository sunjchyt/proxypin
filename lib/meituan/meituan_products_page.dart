import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_toastr/flutter_toastr.dart';
import 'package:proxypin/meituan/meituan_exporter.dart';
import 'package:proxypin/meituan/meituan_product_collector.dart';
import 'package:share_plus/share_plus.dart';

/// 手机端「店铺商品表」极简主界面：多规格分行展示 + 导出纯表/带图Excel/全套原图ZIP + 一键发微信
class MaterialProductsTab extends StatefulWidget {
  final bool isCapturing;
  final VoidCallback onToggleCapture;
  final VoidCallback onGoCertTab;

  const MaterialProductsTab({
    super.key,
    required this.isCapturing,
    required this.onToggleCapture,
    required this.onGoCertTab,
  });

  @override
  State<MaterialProductsTab> createState() => _MaterialProductsTabState();
}

class _MaterialProductsTabState extends State<MaterialProductsTab> {
  final MeituanProductCollector _collector = MeituanProductCollector.instance;
  final TextEditingController _searchController = TextEditingController();

  String _selectedShopKey = '';
  String _selectedCategory = ''; // '' = 全部
  String _specialFilter = ''; // '' | 'combo' | 'no_single' | 'multi_spec'
  String _keyword = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<ProductFlatRow> _filterRows(List<ProductFlatRow> rows) {
    final kw = _keyword.trim().toLowerCase();
    return rows.where((r) {
      if (_selectedCategory.isNotEmpty && r.category != _selectedCategory) return false;
      if (_specialFilter == 'combo' && r.comboType == '否') return false;
      if (_specialFilter == 'no_single' && r.singleNoDelivery != '是') return false;
      if (_specialFilter == 'multi_spec' && !r.isMultiSpec) return false;
      if (kw.isNotEmpty) {
        final hay = '${r.name} ${r.spec} ${r.category} ${r.description} ${r.attrsText} ${r.toppingsText} ${r.comboSummary}'
            .toLowerCase();
        if (!hay.contains(kw)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _importJsonOrHar() async {
    try {
      final file = await FilePicker.pickFile(type: FileType.any);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      if (text.trim().isEmpty) {
        if (mounted) FlutterToastr.show('文件内容为空', context);
        return;
      }
      final res = _collector.ingestJsonText(text);
      if (!mounted) return;
      if (res.matched) {
        FlutterToastr.show(
          '导入成功：新增 ${res.addedSpus} 款，更新 ${res.updatedSpus} 款（共 ${res.totalSpus} 款）',
          context,
          duration: FlutterToastr.lengthLong,
        );
      } else {
        FlutterToastr.show('未在文件中识别到美团商品数据', context, duration: FlutterToastr.lengthLong);
      }
    } catch (e) {
      if (mounted) FlutterToastr.show('导入失败：$e', context);
    }
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空已抓商品', style: TextStyle(fontSize: 16)),
        content: const Text('仅清空当前商品列表，不影响已导出的 Excel 表格和相册图片。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok == true) {
      _collector.clear();
      setState(() {
        _selectedShopKey = '';
        _selectedCategory = '';
        _specialFilter = '';
        _keyword = '';
        _searchController.clear();
      });
    }
  }

  void _openExportSheet(int skuRowCount) {
    if (skuRowCount == 0) {
      FlutterToastr.show('暂无商品可导出，请先打开美团门店或导入 JSON/HAR', context);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('导出商品表格与原图', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                '严格多规格分行，导出后可直接发微信或存手机本地',
                style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              _exportOptionTile(
                ctx,
                icon: Icons.table_chart_outlined,
                color: const Color(0xFF16A34A),
                title: '导出纯数据表格 (.xlsx)',
                subtitle: '含商品明细 + 套餐子商品 + 小料属性 + 装修素材 4 张表，秒出',
                onTap: () {
                  Navigator.pop(ctx);
                  _runExport(
                    title: '正在生成纯数据表格',
                    runner: (onProg) => MeituanExporter.exportProductsXlsx(
                      shopKey: _selectedShopKey,
                      withImages: false,
                      onProgress: onProg,
                    ),
                  );
                },
              ),
              _exportOptionTile(
                ctx,
                icon: Icons.photo_size_select_large_rounded,
                color: const Color(0xFF2563EB),
                title: '导出带图表格 (.xlsx)',
                subtitle: '自动下载主图转 PNG 内嵌进 Excel 首列，手机 WPS 打开即看图',
                onTap: () {
                  Navigator.pop(ctx);
                  _runExport(
                    title: '正在生成带图 Excel 表格',
                    runner: (onProg) => MeituanExporter.exportProductsXlsx(
                      shopKey: _selectedShopKey,
                      withImages: true,
                      onProgress: onProg,
                    ),
                  );
                },
              ),
              _exportOptionTile(
                ctx,
                icon: Icons.folder_zip_outlined,
                color: const Color(0xFF7C3AED),
                title: '导出全套交付包 (.zip)',
                subtitle: '1 个压缩包内含：带图 Excel + 按分类命名的商品原图 + 门店装修原图',
                onTap: () {
                  Navigator.pop(ctx);
                  _runExport(
                    title: '正在打包全套表格与原图',
                    runner: (onProg) => MeituanExporter.exportFullBundleZip(
                      shopKey: _selectedShopKey,
                      includeExcel: true,
                      withExcelImages: true,
                      includeDecor: true,
                      onProgress: onProg,
                    ),
                  );
                },
              ),
              _exportOptionTile(
                ctx,
                icon: Icons.collections_outlined,
                color: const Color(0xFFEA580C),
                title: '仅打包全部商品原图 (.zip)',
                subtitle: '按「一级分类/商品名_规格」自动命名整理全部高清原图',
                onTap: () {
                  Navigator.pop(ctx);
                  _runExport(
                    title: '正在打包商品高清原图',
                    runner: (onProg) => MeituanExporter.exportFullBundleZip(
                      shopKey: _selectedShopKey,
                      includeExcel: false,
                      withExcelImages: false,
                      includeDecor: false,
                      onProgress: onProg,
                    ),
                  );
                },
              ),
              _exportOptionTile(
                ctx,
                icon: Icons.description_outlined,
                color: const Color(0xFF475569),
                title: '导出轻量 CSV (.csv)',
                subtitle: 'UTF-8 带 BOM，Excel/WPS 直接打开不乱码',
                onTap: () {
                  Navigator.pop(ctx);
                  _runExport(
                    title: '正在生成 CSV',
                    runner: (_) => MeituanExporter.exportProductsCsv(shopKey: _selectedShopKey),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _exportOptionTile(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: color.withValues(alpha: 0.12),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: onTap,
    );
  }

  Future<void> _runExport({
    required String title,
    required Future<ExportResultFile> Function(ExportProgressCallback onProgress) runner,
  }) async {
    final stageNotifier = ValueNotifier<String>(title);
    final progressNotifier = ValueNotifier<(int, int)>((0, 0));

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
          content: ValueListenableBuilder<String>(
            valueListenable: stageNotifier,
            builder: (_, stage, __) => ValueListenableBuilder<(int, int)>(
              valueListenable: progressNotifier,
              builder: (_, prog, __) {
                final done = prog.$1;
                final total = prog.$2;
                final ratio = total > 0 ? (done / total).clamp(0.0, 1.0) : null;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: ratio),
                    const SizedBox(height: 10),
                    Text(
                      total > 0 ? '$stage ($done / $total)' : stage,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );

    ExportResultFile? result;
    Object? err;
    try {
      result = await runner((stage, done, total) {
        stageNotifier.value = stage;
        progressNotifier.value = (done, total);
      });
    } catch (e) {
      err = e;
    } finally {
      stageNotifier.dispose();
      progressNotifier.dispose();
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }

    if (!mounted) return;
    if (err != null || result == null) {
      FlutterToastr.show('导出失败：${err ?? '未知错误'}', context, duration: FlutterToastr.lengthLong);
      return;
    }

    await showExportReadyDialog(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = widget.isCapturing;

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: running ? const Color(0xFF22C55E) : Colors.grey.shade400,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              running ? '正在采集商品' : '商品表格',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '导入 JSON / HAR 文件',
            icon: const Icon(Icons.file_open_outlined, size: 21),
            onPressed: _importJsonOrHar,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: widget.onToggleCapture,
              style: FilledButton.styleFrom(
                backgroundColor: running ? const Color(0xFFEF4444) : const Color(0xFF16A34A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
                minimumSize: const Size(0, 34),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              ),
              icon: Icon(running ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
              label: Text(running ? '停止' : '开始', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: _collector.version,
        builder: (context, _, __) {
          final shops = _collector.shops;
          if (_selectedShopKey.isNotEmpty && !shops.any((s) => s.shopKey == _selectedShopKey)) {
            _selectedShopKey = '';
          }
          final (allRows, _, _) = _collector.buildFlatTables(shopKey: _selectedShopKey);

          if (allRows.isEmpty && _collector.spuCount == 0) {
            return _buildEmptyState(theme, running);
          }

          final categories = <String>[];
          for (final r in allRows) {
            if (!categories.contains(r.category)) categories.add(r.category);
          }
          if (_selectedCategory.isNotEmpty && !categories.contains(_selectedCategory)) {
            _selectedCategory = '';
          }

          final filtered = _filterRows(allRows);
          final spuSet = allRows.map((e) => '${e.shopKey}|${e.spuId}').toSet();
          final comboCount = allRows.where((e) => e.comboType != '否').length;
          final noSingleCount = allRows.where((e) => e.singleNoDelivery == '是').length;

          return Column(
            children: [
              // 顶部统计 + 店铺切换 + 主导出栏
              Container(
                color: theme.colorScheme.surface,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        if (shops.length > 1)
                          Expanded(
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                isDense: true,
                                isExpanded: true,
                                value: _selectedShopKey,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.onSurface,
                                ),
                                items: [
                                  DropdownMenuItem(value: '', child: Text('全部店铺 (${shops.length}家)')),
                                  for (final s in shops)
                                    DropdownMenuItem(
                                      value: s.shopKey,
                                      child: Text(s.shopName, overflow: TextOverflow.ellipsis),
                                    ),
                                ],
                                onChanged: (v) => setState(() {
                                  _selectedShopKey = v ?? '';
                                  _selectedCategory = '';
                                }),
                              ),
                            ),
                          )
                        else
                          Expanded(
                            child: Text(
                              shops.isNotEmpty ? shops.first.shopName : '当前店铺',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: () => _openExportSheet(allRows.length),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            minimumSize: const Size(0, 34),
                          ),
                          icon: const Icon(Icons.download_rounded, size: 17),
                          label: const Text('导出表格/原图', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        ),
                        IconButton(
                          tooltip: '清空商品',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: _confirmClear,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // 4 项关键计数
                    Row(
                      children: [
                        _statBadge('商品 ${spuSet.length}', const Color(0xFF1E3A8A)),
                        const SizedBox(width: 6),
                        _statBadge('规格行 ${allRows.length}', const Color(0xFF0F766E)),
                        const SizedBox(width: 6),
                        _statBadge('套餐 $comboCount', const Color(0xFF7C3AED)),
                        const SizedBox(width: 6),
                        _statBadge('单点不送 $noSingleCount', const Color(0xFFDC2626)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 搜索框
                    SizedBox(
                      height: 36,
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _keyword = v),
                        style: const TextStyle(fontSize: 13),
                        decoration: InputDecoration(
                          hintText: '搜索商品名 / 规格 / 分类 / 小料 / 套餐',
                          hintStyle: const TextStyle(fontSize: 12.5),
                          prefixIcon: const Icon(Icons.search, size: 18),
                          suffixIcon: _keyword.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 16),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _keyword = '');
                                  },
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                          filled: true,
                          fillColor: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // 分类 + 特殊筛选项
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _chip('全部', _selectedCategory.isEmpty && _specialFilter.isEmpty, () {
                            setState(() {
                              _selectedCategory = '';
                              _specialFilter = '';
                            });
                          }),
                          const SizedBox(width: 6),
                          _chip('仅套餐', _specialFilter == 'combo', () {
                            setState(() => _specialFilter = _specialFilter == 'combo' ? '' : 'combo');
                          }),
                          const SizedBox(width: 6),
                          _chip('单点不送', _specialFilter == 'no_single', () {
                            setState(() => _specialFilter = _specialFilter == 'no_single' ? '' : 'no_single');
                          }),
                          const SizedBox(width: 6),
                          _chip('多规格', _specialFilter == 'multi_spec', () {
                            setState(() => _specialFilter = _specialFilter == 'multi_spec' ? '' : 'multi_spec');
                          }),
                          for (final cat in categories) ...[
                            const SizedBox(width: 6),
                            _chip(cat, _selectedCategory == cat, () {
                              setState(() => _selectedCategory = _selectedCategory == cat ? '' : cat);
                            }),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              // 多规格分行商品列表
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          '当前筛选条件下暂无商品',
                          style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13.5),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(10),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) => _buildProductCard(filtered[index], theme),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _statBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(text, style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            color: selected ? Colors.white : theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildProductCard(ProductFlatRow row, ThemeData theme) {
    final origStr = MeituanProductCollector.formatPrice(row.originPrice);
    final discStr = MeituanProductCollector.formatPrice(row.discountPrice);
    final packStr = MeituanProductCollector.formatPrice(row.packingFee);

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.45)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _showProductDetail(row),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 商品主图缩略图
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: row.mainImage.isNotEmpty
                      ? Image.network(
                          row.mainImage,
                          fit: BoxFit.cover,
                          headers: const {'Referer': 'https://www.meituan.com/'},
                          errorBuilder: (_, __, ___) => Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: const Icon(Icons.fastfood_outlined, size: 24),
                          ),
                        )
                      : Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.fastfood_outlined, size: 24),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 标题 + 标签
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            row.name,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (row.singleNoDelivery == '是')
                          _miniTag('单点不送', const Color(0xFFDC2626)),
                        if (row.comboType != '否') ...[
                          const SizedBox(width: 4),
                          _miniTag(row.comboType, const Color(0xFF7C3AED)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    // 分类 + 规格
                    Wrap(
                      spacing: 6,
                      runSpacing: 3,
                      children: [
                        _miniTag(row.category, const Color(0xFF2563EB)),
                        if (row.spec.isNotEmpty) _miniTag('规格: ${row.spec}', const Color(0xFF0F766E)),
                        if (packStr.isNotEmpty) _miniTag('打包¥$packStr', const Color(0xFF64748B)),
                        if (row.minOrderCount > 1) _miniTag('${row.minOrderCount}份起购', const Color(0xFFD97706)),
                      ],
                    ),
                    const SizedBox(height: 5),
                    // 价格 + 月售
                    Row(
                      children: [
                        if (discStr.isNotEmpty) ...[
                          Text(
                            '¥$discStr',
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Color(0xFFDC2626)),
                          ),
                          const SizedBox(width: 6),
                          if (origStr.isNotEmpty)
                            Text(
                              '¥$origStr',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurfaceVariant,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                        ] else if (origStr.isNotEmpty)
                          Text(
                            '¥$origStr',
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Color(0xFF111827)),
                          ),
                        const Spacer(),
                        if (row.monthSaled.isNotEmpty)
                          Text(
                            '月售 ${row.monthSaled}',
                            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                    // 属性 / 小料 / 套餐子商品摘要
                    if (row.attrsText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          '属性: ${row.attrsText}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                    if (row.toppingsText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '小料: ${row.toppingsText}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFFB45309)),
                        ),
                      ),
                    if (row.comboSummary.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '套餐: ${row.comboSummary}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF6D28D9)),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniTag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w500)),
    );
  }

  void _showProductDetail(ProductFlatRow row) {
    final origStr = MeituanProductCollector.formatPrice(row.originPrice);
    final discStr = MeituanProductCollector.formatPrice(row.discountPrice);
    final packStr = MeituanProductCollector.formatPrice(row.packingFee);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text(row.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              '店铺: ${row.shopName}  |  一级分类: ${row.category}${row.spec.isNotEmpty ? '  |  规格: ${row.spec}' : ''}',
              style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            if (row.mainImage.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 180,
                  child: Image.network(
                    row.mainImage,
                    fit: BoxFit.contain,
                    headers: const {'Referer': 'https://www.meituan.com/'},
                  ),
                ),
              ),
            const SizedBox(height: 12),
            _detailLine('原价', origStr.isEmpty ? '-' : '¥$origStr'),
            _detailLine('折扣价', discStr.isEmpty ? '-' : '¥$discStr'),
            _detailLine('打包费', packStr.isEmpty ? '-' : '¥$packStr'),
            _detailLine('单点不送', row.singleNoDelivery),
            _detailLine('起购量 / 库存', '${row.minOrderCount}份起购 / ${row.stock.isEmpty ? '-' : row.stock}'),
            _detailLine('月售 / 点赞', '${row.monthSaled.isEmpty ? '-' : row.monthSaled} / ${row.praiseNum.isEmpty ? '-' : row.praiseNum}'),
            if (row.promo.isNotEmpty) _detailLine('活动限购', row.promo),
            if (row.description.isNotEmpty) _detailLine('商品描述', row.description),
            if (row.attrsText.isNotEmpty) _detailLine('属性', row.attrsText),
            if (row.toppingsText.isNotEmpty) _detailLine('小料', row.toppingsText),
            if (row.comboType != '否') ...[
              _detailLine('套餐类型', row.comboType),
              if (row.comboGroups.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('套餐子商品明细', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                for (final g in row.comboGroups)
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '分组${g.groupIndex}: ${g.groupName} (${g.groupType}${g.minSelect.isNotEmpty || g.maxSelect.isNotEmpty ? ' 选${g.minSelect}-${g.maxSelect}' : ''})',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        for (final ch in g.items)
                          Text(
                            '· ${ch.childName}${ch.childSpec.isNotEmpty ? '(${ch.childSpec})' : ''} x${ch.count}'
                            '${ch.addPrice > 0 ? ' +¥${MeituanProductCollector.formatPrice(ch.addPrice)}' : ''}',
                            style: const TextStyle(fontSize: 12),
                          ),
                      ],
                    ),
                  ),
              ],
            ],
            _detailLine('SPU / SKU', '${row.spuId} / ${row.skuId}'),
            if (row.mainImage.isNotEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: row.mainImage));
                  if (ctx.mounted) FlutterToastr.show('商品原图链接已复制', ctx);
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('复制高清原图链接'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _detailLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(k, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 12.5))),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, bool running) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              running ? Icons.radar_rounded : Icons.table_view_outlined,
              size: 52,
              color: running ? const Color(0xFF16A34A) : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 14),
            Text(
              running ? '已开始采集，请打开美团门店浏览商品' : '整店商品表 & 原图一键导出',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
              ),
              child: Text(
                '1. 点右上角「开始」开启获取，进入美团外卖小程序或美团门店\n'
                '2. 左侧逐个点一下所有商品分类（点进套餐/多规格详情会自动补全子商品与小料）\n'
                '3. 自动按「多规格分行」整理全字段：分类/规格/原价/折扣价/打包费/单点不送/描述/属性/小料/套餐子商品\n'
                '4. 回到本页一键导出带图 Excel 或全套原图 ZIP，可直接发微信',
                style: TextStyle(fontSize: 13, height: 1.65, color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _importJsonOrHar,
                  icon: const Icon(Icons.file_open_outlined, size: 17),
                  label: const Text('导入 JSON/HAR'),
                ),
                const SizedBox(width: 10),
                if (!running)
                  OutlinedButton.icon(
                    onPressed: widget.onGoCertTab,
                    icon: const Icon(Icons.verified_user_outlined, size: 17),
                    label: const Text('安装证书'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 导出完成后统一弹窗：一键发微信/分享 或 保存到手机本地文件夹
Future<void> showExportReadyDialog(BuildContext context, ExportResultFile result) async {
  final sizeBytes = await result.file.length();
  final sizeText = sizeBytes < 1024 * 1024
      ? '${(sizeBytes / 1024).toStringAsFixed(1)} KB'
      : '${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';

  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('导出文件已生成', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(result.fileName, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            '大小: $sizeText · 记录: ${result.itemCount} 条${result.imageCount > 0 ? ' · 图片: ${result.imageCount} 张' : ''}',
            style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('关闭'),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            try {
              final bytes = await result.file.readAsBytes();
              final saved = await FilePicker.saveFile(
                fileName: result.fileName,
                bytes: bytes,
              );
              if (ctx.mounted && saved != null) {
                FlutterToastr.show('已保存到手机：$saved', ctx, duration: FlutterToastr.lengthLong);
              }
            } catch (e) {
              if (ctx.mounted) FlutterToastr.show('保存失败：$e', ctx);
            }
          },
          icon: const Icon(Icons.save_alt_rounded, size: 17),
          label: const Text('存手机'),
        ),
        FilledButton.icon(
          onPressed: () async {
            try {
              await SharePlus.instance.share(
                ShareParams(
                  files: [XFile(result.file.path, mimeType: result.mimeType)],
                  fileNameOverrides: [result.fileName],
                  text: result.fileName,
                ),
              );
            } catch (e) {
              if (ctx.mounted) FlutterToastr.show('分享失败：$e', ctx);
            }
          },
          icon: const Icon(Icons.share_rounded, size: 17),
          label: const Text('发微信/分享'),
        ),
      ],
    ),
  );
}
