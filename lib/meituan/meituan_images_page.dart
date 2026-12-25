import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_toastr/flutter_toastr.dart';
import 'package:proxypin/meituan/meituan_image_collector.dart';

class MeituanImagesPage extends StatefulWidget {
  const MeituanImagesPage({super.key});

  @override
  State<MeituanImagesPage> createState() => _MeituanImagesPageState();
}

class _MeituanImagesPageState extends State<MeituanImagesPage> {
  final MeituanImageCollector _collector = MeituanImageCollector.instance;
  bool _batchDownloading = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  String _keyword = '';

  Future<void> _downloadAll() async {
    if (_batchDownloading) return;
    final pendingCount = _collector.items.value.where((e) => e.status != MeituanDownloadStatus.saved).length;
    if (pendingCount == 0) {
      FlutterToastr.show('全部原图已保存到相册', context);
      return;
    }

    setState(() {
      _batchDownloading = true;
      _batchDone = 0;
      _batchTotal = pendingCount;
    });

    final (success, failed) = await _collector.downloadAll(onProgress: (done, total) {
      if (!mounted) return;
      setState(() {
        _batchDone = done;
        _batchTotal = total;
      });
    });

    if (!mounted) return;
    setState(() {
      _batchDownloading = false;
    });
    FlutterToastr.show(
      '保存完成：成功 $success 张${failed > 0 ? '，失败 $failed 张' : ''}（相册/Pictures/MeituanOrig）',
      context,
      duration: FlutterToastr.lengthLong,
    );
  }

  String _formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)}MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('美团装修原图', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500)),
        centerTitle: false,
        actions: [
          ValueListenableBuilder<List<MeituanImageItem>>(
            valueListenable: _collector.items,
            builder: (context, list, _) {
              if (list.isEmpty) return const SizedBox.shrink();
              return TextButton.icon(
                onPressed: _batchDownloading ? null : _downloadAll,
                icon: _batchDownloading
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download_for_offline_outlined, size: 18),
                label: Text(_batchDownloading ? '$_batchDone/$_batchTotal' : '一键全下'),
              );
            },
          ),
          IconButton(
            tooltip: '清空列表',
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              _collector.clear();
              FlutterToastr.show('已清空已捕获图片', context);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // 顶部控制栏：自动落盘 + 过滤小图标 + 关键词搜索
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4), width: 0.5)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: _collector.autoSave,
                      builder: (context, auto, _) => Expanded(
                        child: InkWell(
                          onTap: () => _collector.autoSave.value = !auto,
                          child: Row(
                            children: [
                              Switch(
                                value: auto,
                                onChanged: (v) => _collector.autoSave.value = v,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              const SizedBox(width: 4),
                              const Flexible(
                                child: Text('抓到自动存相册', style: TextStyle(fontSize: 12.5)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: _collector.filterSmallIcons,
                      builder: (context, filter, _) => InkWell(
                        onTap: () => _collector.filterSmallIcons.value = !filter,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: filter,
                              onChanged: (v) => _collector.filterSmallIcons.value = v ?? true,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            const Text('过滤头像/图标', style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 34,
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: '按 URL 关键词筛选（如 waimaipoi / banner / poster）',
                      hintStyle: const TextStyle(fontSize: 12),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    style: const TextStyle(fontSize: 12.5),
                    onChanged: (v) => setState(() => _keyword = v.trim().toLowerCase()),
                  ),
                ),
              ],
            ),
          ),
          // 列表主体
          Expanded(
            child: ValueListenableBuilder<List<MeituanImageItem>>(
              valueListenable: _collector.items,
              builder: (context, allItems, _) {
                final filtered = _keyword.isEmpty
                    ? allItems
                    : allItems
                        .where((e) =>
                            e.originalUrl.toLowerCase().contains(_keyword) ||
                            e.rawUrl.toLowerCase().contains(_keyword))
                        .toList();

                if (filtered.isEmpty) {
                  return _buildEmptyGuide(theme, allItems.isNotEmpty);
                }

                final savedCount = allItems.where((e) => e.status == MeituanDownloadStatus.saved).length;

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: Row(
                        children: [
                          Text(
                            '共捕获 ${allItems.length} 张原图 · 已存相册 $savedCount 张',
                            style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                          ),
                          const Spacer(),
                          Text(
                            '相册: MeituanOrig',
                            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 0.82,
                        ),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) => _buildCard(filtered[index], theme),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyGuide(ThemeData theme, bool isFiltered) {
    if (isFiltered) {
      return const Center(child: Text('没有匹配当前关键词的图片'));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_library_outlined, size: 54, color: theme.colorScheme.primary.withValues(alpha: 0.65)),
            const SizedBox(height: 14),
            const Text('等待捕获美团装修原图', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(
              '1. 回到首页点击右下角按钮开启本机 VPN 抓包\n'
              '2. 如未开启 HTTPS 抓包，请在「设置 / 侧边栏 -> HTTPS 代理」安装证书\n'
              '3. 打开美团 / 美团外卖 / 大众点评，点进目标店铺页面滑动浏览\n'
              '4. 装修海报、招牌、轮播图会自动去水印/去压缩还原为原图并列在这里',
              style: TextStyle(fontSize: 13, height: 1.6, color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(MeituanImageItem item, ThemeData theme) {
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      elevation: 0.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => _openPreview(item),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.network(
                    item.originalUrl,
                    fit: BoxFit.cover,
                    headers: const {'Referer': 'https://www.meituan.com/'},
                    errorBuilder: (_, __, ___) => Image.network(
                      item.rawUrl,
                      fit: BoxFit.cover,
                      headers: const {'Referer': 'https://www.meituan.com/'},
                      errorBuilder: (_, __, ___) => Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.broken_image_outlined, size: 32),
                      ),
                    ),
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                      );
                    },
                  ),
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        item.source == 'api' ? '接口提取' : '直抓原图',
                        style: const TextStyle(color: Colors.white, fontSize: 10),
                      ),
                    ),
                  ),
                  if (item.status == MeituanDownloadStatus.saved)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          item.byteSize != null ? '已存 ${_formatSize(item.byteSize)}' : '已存相册',
                          style: const TextStyle(color: Colors.white, fontSize: 10),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: item.originalUrl));
                    if (mounted) FlutterToastr.show('已复制原图链接', context);
                  },
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.copy, size: 16),
                  ),
                ),
                const SizedBox(width: 2),
                InkWell(
                  onTap: item.status == MeituanDownloadStatus.downloading
                      ? null
                      : () async {
                          final ok = await _collector.downloadAndSave(item);
                          if (mounted) {
                            FlutterToastr.show(
                              ok ? '原图已保存到相册 MeituanOrig' : '保存失败：${item.errorMessage ?? ''}',
                              context,
                            );
                          }
                        },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: item.status == MeituanDownloadStatus.downloading
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(
                            item.status == MeituanDownloadStatus.saved ? Icons.check_circle : Icons.download_outlined,
                            size: 18,
                            color: item.status == MeituanDownloadStatus.saved ? Colors.green : theme.colorScheme.primary,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openPreview(MeituanImageItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(item.host, style: const TextStyle(fontSize: 15)),
            actions: [
              IconButton(
                tooltip: '复制原图链接',
                icon: const Icon(Icons.copy),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: item.originalUrl));
                  if (context.mounted) FlutterToastr.show('已复制原图链接', context);
                },
              ),
              IconButton(
                tooltip: '保存原图到相册',
                icon: const Icon(Icons.download),
                onPressed: () async {
                  final ok = await _collector.downloadAndSave(item);
                  if (context.mounted) {
                    FlutterToastr.show(
                      ok ? '已保存到相册 Pictures/MeituanOrig' : '保存失败：${item.errorMessage ?? ''}',
                      context,
                    );
                  }
                },
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 5.0,
                  child: Center(
                    child: Image.network(
                      item.originalUrl,
                      headers: const {'Referer': 'https://www.meituan.com/'},
                      errorBuilder: (_, __, ___) => Image.network(
                        item.rawUrl,
                        headers: const {'Referer': 'https://www.meituan.com/'},
                      ),
                    ),
                  ),
                ),
              ),
              Container(
                width: double.infinity,
                color: Colors.grey.shade900,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                child: SelectableText(
                  item.originalUrl,
                  style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
