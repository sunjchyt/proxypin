import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_toastr/flutter_toastr.dart';
import 'package:proxypin/meituan/meituan_exporter.dart';
import 'package:proxypin/meituan/meituan_image_collector.dart';
import 'package:proxypin/meituan/meituan_products_page.dart';
import 'package:proxypin/network/bin/server.dart';
import 'package:proxypin/network/util/crts.dart';

/// 极简三页式「门店素材」主界面：素材 / 历史 / 证书
class MaterialCaptureTab extends StatefulWidget {
  final bool isCapturing;
  final VoidCallback onToggleCapture;
  final VoidCallback onGoCertTab;

  const MaterialCaptureTab({
    super.key,
    required this.isCapturing,
    required this.onToggleCapture,
    required this.onGoCertTab,
  });

  @override
  State<MaterialCaptureTab> createState() => _MaterialCaptureTabState();
}

enum _MediaFilter { decorAll, pending, signboard, video, gallery, poster, logo, dish, all }

class _MaterialCaptureTabState extends State<MaterialCaptureTab> {
  final MeituanImageCollector _collector = MeituanImageCollector.instance;

  _MediaFilter _filter = _MediaFilter.decorAll;
  bool _multiSelect = false;
  final Set<String> _selectedIds = {};
  bool _batchSaving = false;
  int _batchDone = 0;
  int _batchTotal = 0;

  List<MeituanImageItem> _applyFilter(List<MeituanImageItem> all) {
    switch (_filter) {
      case _MediaFilter.decorAll:
        return all.where((e) => e.kind.isCoreDecor).toList();
      case _MediaFilter.pending:
        return all.where((e) => e.kind == MeituanMediaKind.decorOther).toList();
      case _MediaFilter.signboard:
        return all.where((e) => e.kind == MeituanMediaKind.signboard).toList();
      case _MediaFilter.video:
        return all.where((e) => e.kind == MeituanMediaKind.video).toList();
      case _MediaFilter.gallery:
        return all.where((e) => e.kind == MeituanMediaKind.gallery).toList();
      case _MediaFilter.poster:
        return all.where((e) => e.kind == MeituanMediaKind.poster).toList();
      case _MediaFilter.logo:
        return all.where((e) => e.kind == MeituanMediaKind.logo).toList();
      case _MediaFilter.dish:
        return all.where((e) => e.kind == MeituanMediaKind.dish).toList();
      case _MediaFilter.all:
        return all;
    }
  }

  Future<void> _saveBatch(List<MeituanImageItem> targets) async {
    if (_batchSaving) return;
    final images = targets.where((e) => !e.isVideo).toList();
    if (images.isEmpty) {
      FlutterToastr.show('视频请单独点击卡片保存', context);
      return;
    }
    final pending = images.where((e) => e.status != MeituanDownloadStatus.saved).toList();
    if (pending.isEmpty) {
      FlutterToastr.show('选中的图片都已保存到相册', context);
      return;
    }

    setState(() {
      _batchSaving = true;
      _batchDone = 0;
      _batchTotal = pending.length;
    });

    final (success, failed) = await _collector.downloadBatch(pending, onProgress: (done, total) {
      if (!mounted) return;
      setState(() {
        _batchDone = done;
        _batchTotal = total;
      });
    });

    if (!mounted) return;
    setState(() {
      _batchSaving = false;
      _multiSelect = false;
      _selectedIds.clear();
    });

    FlutterToastr.show(
      '保存完成：成功 $success 张${failed > 0 ? '，失败 $failed 张' : ''}',
      context,
      duration: FlutterToastr.lengthLong,
    );
  }

  Future<void> _exportZip(List<MeituanImageItem> targets) async {
    if (targets.isEmpty) {
      FlutterToastr.show('当前分类暂无素材可打包', context);
      return;
    }
    final stageNotifier = ValueNotifier<String>('正在打包装修原图');
    final progressNotifier = ValueNotifier<(int, int)>((0, targets.length));

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('打包原图 ZIP', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
          content: ValueListenableBuilder<String>(
            valueListenable: stageNotifier,
            builder: (_, stage, __) => ValueListenableBuilder<(int, int)>(
              valueListenable: progressNotifier,
              builder: (_, prog, __) {
                final ratio = prog.$2 > 0 ? (prog.$1 / prog.$2).clamp(0.0, 1.0) : null;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: ratio),
                    const SizedBox(height: 10),
                    Text('$stage (${prog.$1} / ${prog.$2})', style: const TextStyle(fontSize: 13)),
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
      result = await MeituanExporter.exportDecorImagesZip(
        items: targets,
        onProgress: (stage, done, total) {
          stageNotifier.value = stage;
          progressNotifier.value = (done, total);
        },
      );
    } catch (e) {
      err = e;
    } finally {
      stageNotifier.dispose();
      progressNotifier.dispose();
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }

    if (!mounted) return;
    if (err != null || result == null) {
      FlutterToastr.show('打包失败：${err ?? '未知错误'}', context);
      return;
    }
    await showExportReadyDialog(context, result);
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空当前素材', style: TextStyle(fontSize: 16)),
        content: const Text('仅清空当前列表，已保存到相册和历史记录的内容不受影响。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok == true) {
      _collector.clear();
      setState(() {
        _multiSelect = false;
        _selectedIds.clear();
      });
    }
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
              running ? '正在获取素材' : '门店素材 1.4.4',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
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
      body: ValueListenableBuilder<List<MeituanImageItem>>(
        valueListenable: _collector.items,
        builder: (context, allItems, _) {
          if (allItems.isEmpty) {
            return _buildEmptyState(theme, running);
          }

          final filtered = _applyFilter(allItems);
          final decorCount = allItems.where((e) => e.kind.isCoreDecor).length;
          final pendingCount = allItems.where((e) => e.kind == MeituanMediaKind.decorOther).length;
          final signboardCount = allItems.where((e) => e.kind == MeituanMediaKind.signboard).length;
          final videoCount = allItems.where((e) => e.kind == MeituanMediaKind.video).length;
          final galleryCount = allItems.where((e) => e.kind == MeituanMediaKind.gallery).length;
          final posterCount = allItems.where((e) => e.kind == MeituanMediaKind.poster).length;
          final logoCount = allItems.where((e) => e.kind == MeituanMediaKind.logo).length;
          final storefront = allItems.where((e) => e.rawUrl.contains('/business/')).toList();
          final walls = storefront.where((e) => e.rawUrl.contains('/0.441.100/')).length;
          final small = storefront.where((e) => e.rawUrl.contains('/754.0.100/')).length;
          final large = storefront.where((e) => e.rawUrl.contains('/1084.0.100/')).length;
          final pads = storefront.where((e) => DecorRules.paddedHeader(e.rawUrl)).length;
          final cached = allItems.where((e) => e.kind.isCoreDecor && !e.isVideo && e.cachePath != null).length;
          final dishCount = allItems.where((e) => e.kind == MeituanMediaKind.dish).length;

          return Column(
            children: [
              // 极简筛选与批量操作栏
              Container(
                color: theme.colorScheme.surface,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 5, runSpacing: 5,
                        children: [
                          _filterChip('装修 $decorCount', _MediaFilter.decorAll),
                          _filterChip('图片墙 $galleryCount', _MediaFilter.gallery),
                          _filterChip('店招 $signboardCount', _MediaFilter.signboard),
                          _filterChip('海报 $posterCount', _MediaFilter.poster),
                          _filterChip('LOGO $logoCount', _MediaFilter.logo),
                          _filterChip('视频 $videoCount', _MediaFilter.video),
                          _filterChip('待确认 $pendingCount', _MediaFilter.pending),
                          if (dishCount > 0) _filterChip('菜品 $dishCount', _MediaFilter.dish),
                          _filterChip('全部 ${allItems.length}', _MediaFilter.all),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text('路径命中  441 · $walls   754 · $small   1084 · $large   pad · $pads    已缓存 $cached 张',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: ValueListenableBuilder<int>(
                            valueListenable: _collector.imageResponses,
                            builder: (_, count, __) => Text('图片响应 $count 次',
                                style: theme.textTheme.bodySmall, maxLines: 2),
                          ),
                        ),
                        if (!_multiSelect) ...[
                          TextButton(
                            onPressed: _batchSaving ? null : () => _exportZip(filtered),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: const Size(0, 32),
                            ),
                            child: const Text('打包ZIP'),
                          ),
                          TextButton(
                            onPressed: _batchSaving ? null : () => _saveBatch(filtered),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: const Size(0, 32),
                            ),
                            child: Text(_batchSaving ? '$_batchDone/$_batchTotal' : '存相册'),
                          ),
                        ],
                        IconButton(
                          tooltip: '清空',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: _confirmClear,
                        ),
                      ],
                    ),
                    if (_multiSelect)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          children: [
                            Text('已选 ${_selectedIds.length} 项', style: const TextStyle(fontSize: 13)),
                            const Spacer(),
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  if (_selectedIds.length == filtered.length) {
                                    _selectedIds.clear();
                                  } else {
                                    _selectedIds
                                      ..clear()
                                      ..addAll(filtered.map((e) => e.id));
                                  }
                                });
                              },
                              child: Text(_selectedIds.length == filtered.length ? '取消全选' : '全选'),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                                _multiSelect = false;
                                _selectedIds.clear();
                              }),
                              child: const Text('退出'),
                            ),
                            FilledButton(
                              onPressed: _selectedIds.isEmpty || _batchSaving
                                  ? null
                                  : () {
                                      final chosen = filtered.where((e) => _selectedIds.contains(e.id)).toList();
                                      _saveBatch(chosen);
                                    },
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                minimumSize: const Size(0, 32),
                              ),
                              child: Text(_batchSaving ? '$_batchDone/$_batchTotal' : '保存到相册'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              // 图片墙网格
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          pendingCount > 0 && _filter != _MediaFilter.pending
                              ? '这一类还没有识别结果，点「待确认」可查看候选图'
                              : '该分类下暂无素材',
                          style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 14),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.all(8),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 6,
                          mainAxisSpacing: 6,
                          childAspectRatio: 0.92,
                        ),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) => _buildGridTile(filtered[index], theme),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _filterChip(String label, _MediaFilter value) {
    final selected = _filter == value;
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _filter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(16),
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

  Widget _buildGridTile(MeituanImageItem item, ThemeData theme) {
    final selected = _selectedIds.contains(item.id);
    return GestureDetector(
      onTap: () {
        if (_multiSelect) {
          setState(() {
            if (selected) {
              _selectedIds.remove(item.id);
            } else {
              _selectedIds.add(item.id);
            }
          });
        } else {
          _openPreview(item);
        }
      },
      onLongPress: () {
        if (!_multiSelect) {
          setState(() {
            _multiSelect = true;
            _selectedIds.add(item.id);
          });
        }
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item.isVideo)
              Container(
                color: const Color(0xFF1F2937),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 36),
                    SizedBox(height: 4),
                    Text('门店视频', style: TextStyle(color: Colors.white70, fontSize: 11)),
                  ],
                ),
              )
            else
              _MaterialImageThumb(item: item),

            // 装修核心分类标签（店招/海报/图片墙/LOGO/视频）
            if (item.kind.isCoreDecor || item.kind == MeituanMediaKind.decorOther)
              Positioned(
                left: 4,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xCC111827),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    item.kind.label,
                    style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w500),
                  ),
                ),
              ),

            // 已保存角标
            if (item.status == MeituanDownloadStatus.saved)
              Positioned(
                right: 4,
                top: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xDD16A34A),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text('已存', style: TextStyle(color: Colors.white, fontSize: 10)),
                ),
              ),

            // 下载中遮罩
            if (item.status == MeituanDownloadStatus.downloading)
              Container(
                color: Colors.black38,
                child: const Center(
                  child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                ),
              ),

            // 多选勾选框
            if (_multiSelect)
              Positioned(
                left: 4,
                top: 4,
                child: Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? theme.colorScheme.primary : Colors.white,
                  size: 22,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, bool running) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              running ? Icons.radar_rounded : Icons.storefront_outlined,
              size: 52,
              color: running ? const Color(0xFF16A34A) : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 14),
            ValueListenableBuilder<int>(
              valueListenable: _collector.imageResponses,
              builder: (_, count, __) => Text(
                running ? '图片响应 $count 次 · 暂无素材' : '外卖门店高清原图获取',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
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
                '1. 点右上角「开始」，按系统提示确认。\n'
                '2. 进入目标门店的点菜页，滑动图片墙和轮播海报。\n'
                '3. 返回后查看图片响应次数和各类数量。响应为零时，软件暂未收到可识别的图片响应。\n'
                '4. 未能确定类别的门店图收在「待确认」，可单独打包。长按图片可多选。',
                style: TextStyle(fontSize: 13, height: 1.7, color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 16),
            if (!running)
              OutlinedButton.icon(
                onPressed: widget.onGoCertTab,
                icon: const Icon(Icons.verified_user_outlined, size: 18),
                label: const Text('去安装根证书'),
              ),
          ],
        ),
      ),
    );
  }

  void _openPreview(MeituanImageItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _MaterialPreviewPage(
          item: item,
          isCapturing: widget.isCapturing,
        ),
      ),
    );
  }
}

class _MaterialImageThumb extends StatelessWidget {
  final MeituanImageItem item;
  const _MaterialImageThumb({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (item.cachePath != null && File(item.cachePath!).existsSync()) {
      return Image.file(
        File(item.cachePath!),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _networkImg(theme),
      );
    }
    return _networkImg(theme);
  }

  Widget _networkImg(ThemeData theme) {
    return Image.network(
      item.originalUrl,
      fit: BoxFit.cover,
      headers: const {'Referer': 'https://www.meituan.com/'},
      errorBuilder: (_, __, ___) => Image.network(
        item.rawUrl,
        fit: BoxFit.cover,
        headers: const {'Referer': 'https://www.meituan.com/'},
        errorBuilder: (_, __, ___) => Container(
          color: theme.colorScheme.surfaceContainerHighest,
          child: const Icon(Icons.broken_image_outlined, size: 28),
        ),
      ),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Container(color: theme.colorScheme.surfaceContainerHighest);
      },
    );
  }
}

class _MaterialPreviewPage extends StatefulWidget {
  final MeituanImageItem item;
  final bool isCapturing;

  const _MaterialPreviewPage({required this.item, required this.isCapturing});

  @override
  State<_MaterialPreviewPage> createState() => _MaterialPreviewPageState();
}

class _MaterialPreviewPageState extends State<_MaterialPreviewPage> {
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    if (widget.item.isVideo && widget.isCapturing) {
      FlutterToastr.show('请先在素材页点「停止」，再保存视频', context, duration: FlutterToastr.lengthLong);
      return;
    }
    setState(() => _saving = true);
    final ok = await MeituanImageCollector.instance.downloadAndSave(widget.item);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      final msg = widget.item.isVideo
          ? '视频已保存到相册（Movies/门店素材）'
          : widget.item.usedCacheFallback
              ? '已保存（原图拉取失败，存的是抓包缓存）'
              : '高清原图已保存到相册（Pictures/门店素材）';
      FlutterToastr.show(msg, context, duration: FlutterToastr.lengthLong);
    } else {
      FlutterToastr.show(widget.item.errorMessage ?? '保存失败，请重试', context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(item.isVideo ? '门店视频' : '原图预览 · ${item.kind.label}', style: const TextStyle(fontSize: 16)),
        actions: [
          if (!item.isVideo)
            PopupMenuButton<MeituanMediaKind>(
              tooltip: '调整分类',
              onSelected: (kind) async {
                await MeituanImageCollector.instance.setImageKind(item, kind);
                if (mounted) setState(() {});
              },
              itemBuilder: (_) => [
                for (final kind in const [MeituanMediaKind.gallery, MeituanMediaKind.signboard,
                    MeituanMediaKind.poster, MeituanMediaKind.logo, MeituanMediaKind.decorOther])
                  PopupMenuItem(value: kind, child: Text(kind.label)),
              ],
              child: const Padding(padding: EdgeInsets.all(14), child: Text('调整分类')),
            ),
        ],
      ),
      body: Center(
        child: item.isVideo
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.videocam_rounded, color: Colors.white70, size: 64),
                    const SizedBox(height: 12),
                    const Text('已捕获门店视频链接', style: TextStyle(color: Colors.white, fontSize: 15)),
                    const SizedBox(height: 8),
                    Text(
                      item.originalUrl,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              )
            : InteractiveViewer(
                minScale: 0.8,
                maxScale: 5.0,
                child: Image.network(
                  item.originalUrl,
                  headers: const {'Referer': 'https://www.meituan.com/'},
                  errorBuilder: (_, __, ___) {
                    if (item.cachePath != null && File(item.cachePath!).existsSync()) {
                      return Image.file(File(item.cachePath!));
                    }
                    return Image.network(item.rawUrl, headers: const {'Referer': 'https://www.meituan.com/'});
                  },
                ),
              ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: Colors.black87,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: item.originalUrl));
                    if (context.mounted) FlutterToastr.show('原图链接已复制', context);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white38),
                  ),
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('复制链接'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.download_rounded, size: 18),
                  label: Text(item.isVideo ? '保存视频到相册' : '保存原图到相册'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 历史记录页：每次点「停止」自动保存，支持备注店铺名、查看与批量保存
class MaterialHistoryTab extends StatelessWidget {
  const MaterialHistoryTab({super.key});

  String _formatTime(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.month}-${dt.day} ${two(dt.hour)}:${two(dt.minute)}';
  }

  Future<void> _editNote(BuildContext context, MaterialHistorySession session) async {
    final controller = TextEditingController(text: session.note);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑备注', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: controller,
          maxLength: 20,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入门店名称，便于区分记录'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('保存')),
        ],
      ),
    );
    if (res != null) {
      await MeituanImageCollector.instance.updateHistoryNote(session.id, res);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final collector = MeituanImageCollector.instance;

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        elevation: 0,
        title: const Text('历史记录', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        actions: [
          ValueListenableBuilder<List<MaterialHistorySession>>(
            valueListenable: collector.histories,
            builder: (context, list, _) {
              if (list.isEmpty) return const SizedBox.shrink();
              return TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('清空历史记录', style: TextStyle(fontSize: 16)),
                      content: const Text('删除后无法恢复，已保存到相册的图片不受影响。'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
                        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
                      ],
                    ),
                  );
                  if (ok == true) await collector.clearHistory();
                },
                child: const Text('清空'),
              );
            },
          ),
        ],
      ),
      body: ValueListenableBuilder<List<MaterialHistorySession>>(
        valueListenable: collector.histories,
        builder: (context, sessions, _) {
          if (sessions.isEmpty) {
            return Center(
              child: Text(
                '点「开始」获取素材再点「停止」，这里就会自动留一条记录',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13.5),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: sessions.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final s = sessions[index];
              final previews = s.items.where((e) => !e.isVideo).take(4).toList();
              return Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.45)),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => _HistoryDetailPage(session: s)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.note.isNotEmpty ? s.note : '未备注门店 · ${_formatTime(s.createdAt)}',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: '编辑备注',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () => _editNote(context, s),
                            ),
                            IconButton(
                              tooltip: '删除',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () => collector.deleteHistory(s.id),
                            ),
                          ],
                        ),
                        Text(
                          '${_formatTime(s.createdAt)} · 共 ${s.items.length} 条素材',
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                        ),
                        if (previews.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 68,
                            child: Row(
                              children: previews
                                  .map(
                                    (item) => Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.only(right: 6),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(6),
                                          child: _MaterialImageThumb(item: item),
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _HistoryDetailPage extends StatefulWidget {
  final MaterialHistorySession session;
  const _HistoryDetailPage({required this.session});

  @override
  State<_HistoryDetailPage> createState() => _HistoryDetailPageState();
}

class _HistoryDetailPageState extends State<_HistoryDetailPage> {
  bool _saving = false;
  int _done = 0;
  int _total = 0;

  Future<void> _saveAll() async {
    if (_saving) return;
    final imgs = widget.session.items.where((e) => !e.isVideo).toList();
    if (imgs.isEmpty) return;
    setState(() {
      _saving = true;
      _done = 0;
      _total = imgs.length;
    });
    final (ok, fail) = await MeituanImageCollector.instance.downloadBatch(imgs, onProgress: (d, t) {
      if (!mounted) return;
      setState(() {
        _done = d;
        _total = t;
      });
    });
    if (!mounted) return;
    setState(() => _saving = false);
    FlutterToastr.show('已保存 $ok 张${fail > 0 ? '，失败 $fail 张' : ''}', context);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.session.items;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.session.note.isNotEmpty ? widget.session.note : '历史素材 (${items.length})',
            style: const TextStyle(fontSize: 16)),
        actions: [
          TextButton(
            onPressed: _saving ? null : _saveAll,
            child: Text(_saving ? '$_done/$_total' : '全部保存'),
          ),
        ],
      ),
      body: GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
          childAspectRatio: 0.92,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => _MaterialPreviewPage(item: item, isCapturing: false)),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: item.isVideo
                  ? Container(
                      color: const Color(0xFF1F2937),
                      child: const Center(child: Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 32)),
                    )
                  : _MaterialImageThumb(item: item),
            ),
          );
        },
      ),
    );
  }
}

/// 证书与极简设置页：只留真正有用的证书安装、HTTPS 开关、防报错模式与缓存清理
class MaterialCertTab extends StatefulWidget {
  final ProxyServer proxyServer;
  const MaterialCertTab({super.key, required this.proxyServer});

  @override
  State<MaterialCertTab> createState() => _MaterialCertTabState();
}

class _MaterialCertTabState extends State<MaterialCertTab> {
  int _cacheBytes = 0;

  @override
  void initState() {
    super.initState();
    _refreshCacheSize();
  }

  Future<void> _refreshCacheSize() async {
    final bytes = await MeituanImageCollector.instance.getCacheSizeBytes();
    if (mounted) setState(() => _cacheBytes = bytes);
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }

  Future<void> _exportCert() async {
    try {
      final file = await CertificateManager.certificateFile();
      final bytes = await file.readAsBytes();
      final path = await FilePicker.saveFile(
        fileName: 'ProxyPinCA.crt',
        bytes: bytes,
      );
      if (!mounted) return;
      if (path != null) {
        FlutterToastr.show('ProxyPinCA.crt 已保存，请去系统设置安装 CA 证书', context, duration: FlutterToastr.lengthLong);
      }
    } catch (e) {
      if (mounted) FlutterToastr.show('导出失败：$e', context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final collector = MeituanImageCollector.instance;

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        elevation: 0,
        title: const Text('证书与设置', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // 1. 证书安装卡片
          Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.45)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('安装根证书（首次使用装一次即可）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Text(
                    '第 1 步：点击下方按钮保存根证书（ProxyPinCA.crt）\n'
                    '第 2 步：打开手机「设置 -> 安全 -> 加密和凭据 -> 安装证书 -> CA 证书」，选择刚保存的文件安装。\n'
                    '提示：与 ProxyPin / 门店素材通用同一张根证书，装过一次无需重复安装。',
                    style: TextStyle(fontSize: 13, height: 1.6, color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _exportCert,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('保存根证书（ProxyPinCA.crt）'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // 2. 核心开关卡片
          Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: theme.dividerColor.withValues(alpha: 0.45)),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('启用 HTTPS 解码', style: TextStyle(fontSize: 14.5)),
                  subtitle: const Text('关闭后无法获取装修原图', style: TextStyle(fontSize: 12)),
                  value: widget.proxyServer.enableSsl,
                  onChanged: (val) {
                    widget.proxyServer.enableSsl = val;
                    CertificateManager.cleanCache();
                    widget.proxyServer.configuration.flushConfig();
                    setState(() {});
                  },
                ),
                const Divider(height: 1),
                ValueListenableBuilder<bool>(
                  valueListenable: collector.onlyMediaCdnSsl,
                  builder: (context, cdnOnly, _) => SwitchListTile(
                    title: const Text('防报错模式（素材 + 外卖菜单白名单）', style: TextStyle(fontSize: 14.5)),
                    subtitle: const Text('推荐开启：解密图片/视频 CDN 与美团外卖商品接口，登录风控接口透传防报错', style: TextStyle(fontSize: 12)),
                    value: cdnOnly,
                    onChanged: (val) {
                      collector.applySslCdnMode(widget.proxyServer.configuration, val);
                      FlutterToastr.show(val ? '已开启防报错模式' : '已切换全域名解码模式', context);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('清理本地缓存', style: TextStyle(fontSize: 14.5)),
                  subtitle: Text('当前占用 ${_formatBytes(_cacheBytes)}（不影响相册已存图片）', style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await collector.clearCacheFiles();
                    await _refreshCacheSize();
                    if (context.mounted) FlutterToastr.show('缓存已清理', context);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
