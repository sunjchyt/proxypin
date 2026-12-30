import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_toastr/flutter_toastr.dart';
import 'package:proxypin/meituan/meituan_image_collector.dart';
import 'package:proxypin/meituan/meituan_images_page.dart';
import 'package:proxypin/meituan/meituan_product_collector.dart';
import 'package:proxypin/meituan/meituan_products_page.dart';
import 'package:proxypin/native/vpn.dart';
import 'package:proxypin/network/bin/configuration.dart';
import 'package:proxypin/network/bin/listener.dart';
import 'package:proxypin/network/bin/server.dart';
import 'package:proxypin/network/channel/channel.dart';
import 'package:proxypin/network/channel/channel_context.dart';
import 'package:proxypin/network/http/http.dart';
import 'package:proxypin/network/http/websocket.dart';
import 'package:proxypin/ui/component/multi_select_controller.dart';
import 'package:proxypin/ui/configuration.dart';
import 'package:proxypin/ui/mobile/request/list.dart';
import 'package:proxypin/ui/mobile/request/search.dart';
import 'package:proxypin/utils/ip.dart';
import 'package:proxypin/utils/listenable_list.dart';

class MobileApp {
  static final GlobalKey<RequestListState> requestStateKey = GlobalKey<RequestListState>();
  static final GlobalKey<MobileSearchState> searchStateKey = GlobalKey<MobileSearchState>();
  static final container = ListenableList<HttpRequest>();
  static final multiSelectController = MultiSelectController();
}

/// 移动端极简首页（仅保留：门店素材 / 历史记录 / 证书设置）
class MobileHomePage extends StatefulWidget {
  final Configuration configuration;
  final AppConfiguration appConfiguration;

  const MobileHomePage(this.configuration, this.appConfiguration, {super.key});

  @override
  State<StatefulWidget> createState() => MobileHomeState();
}

class MobileHomeState extends State<MobileHomePage> with WidgetsBindingObserver implements EventListener {
  final ValueNotifier<int> _selectIndex = ValueNotifier(0);
  late ProxyServer proxyServer;
  bool _isCapturing = false;
  int _exitTime = 0;

  @override
  void onRequest(Channel channel, HttpRequest request) {
    if (_isCapturing) MeituanImageCollector.instance.inspectRequest(request);
  }

  @override
  void onResponse(ChannelContext channelContext, HttpResponse response) {
    if (!_isCapturing) return;
    final req = response.request ?? channelContext.currentRequest;
    MeituanImageCollector.instance.inspectResponse(req, response);
    MeituanProductCollector.instance.inspectResponse(req, response);
  }

  @override
  void onMessage(Channel channel, HttpMessage message, WebSocketFrame frame) {}

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    proxyServer = ProxyServer(widget.configuration);
    proxyServer.addListener(this);
    _ready = MeituanImageCollector.instance.init(widget.configuration);
  }

  late Future<void> _ready;
  bool _busy = false;
  bool _vpn = true;
  String _info = '尚未启动';
  int _selfChecks = 0;
  int _peers = 0;
  Timer? _timer;
  bool _polling = false;
  static const int _port = 19099;

  Future<void> _refresh() async {
    if (!mounted || _busy || !_isCapturing || _polling) return;
    _polling = true;
    try {
      final active = proxyServer.isRunning && (!_vpn || await Vpn.isRunning());
      if (!mounted || _busy || !_isCapturing) return;
      final peers = (proxyServer.server?.acceptedCount ?? 0) - _selfChecks;
      if (!active) {
        _timer?.cancel();
        setState(() {
          _isCapturing = false;
          _info = '系统已停止连接，请重新开始。';
        });
        await proxyServer.stop();
      } else if (peers != _peers || _selectIndex.value == 3) {
        setState(() => _peers = peers < 0 ? 0 : peers);
      }
    } catch (_) {
      if (mounted) setState(() => _info = '无法确认运行状态，请停止后重试。');
    } finally {
      _polling = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _selectIndex.dispose();
    super.dispose();
  }

  Future<void> _toggleCapture() async {
    if (_busy) return;
    _busy = true;
    bool started = false;
    try {
      if (_isCapturing) {
        if (!_vpn) {
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('停止前先恢复 Wi-Fi'),
              content: const Text('若已设置手机 Wi-Fi 代理，请先恢复原设置，否则部分应用可能无法联网。'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('继续运行')),
                FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('确认停止')),
              ],
            ),
          );
          if (ok != true || !mounted) return;
        }
        _timer?.cancel();
        if (_vpn) Vpn.stopVpn();
        await proxyServer.stop();
        if (!mounted) return;
        setState(() { _isCapturing = false; _info = '已停止'; });
        await MeituanImageCollector.instance.archiveCurrentSession();
        return;
      }
      setState(() { _info = '正在检查本机端口…'; _peers = 0; });
      await _ready;
      final config = widget.configuration;
      config.port = _port;
      config.enableSsl = true;
      config.enableSocks5 = false;
      config.enableSystemProxy = true;
      MeituanImageCollector.instance.applySslCdnMode(config, true, flush: false);
      final srv = await proxyServer.start();
      if (!srv.isRunning) {
        throw StateError('代理端口未正常启动，已停止');
      }
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, _port, timeout: const Duration(seconds: 3));
      socket.destroy();
      _selfChecks = 1;
      if (_vpn) {
        if (mounted) setState(() => _info = '正在等待 Android VPN 授权…');
        await Vpn.proxyVpnChannel.invokeMethod<bool>('startVpn', {
          'proxyHost':'127.0.0.1', 'proxyPort':_port, 'allowApps':<String>[],
          'disallowApps':<String>[], 'ipProxy':false, 'setSystemProxy':true,
          'proxyPassDomains':config.proxyPassDomains.split(';').where((e)=>e.isNotEmpty).toList(),
        });
        for (var i = 0; i < 80 && !await Vpn.isRunning(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
        if (!await Vpn.isRunning()) throw StateError('未建立 Android VPN，未开启采集');
      }
      if (!mounted) { await proxyServer.stop(); return; }
      started = true;
      setState(() {
        _isCapturing = true;
        _info = _vpn ? 'Android VPN 已确认运行' : 'APK 内部端口自检通过';
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(_refresh()));
      _selectIndex.value = 3;
    } catch (e) {
      _timer?.cancel();
      if (_vpn && !started) { try { Vpn.stopVpn(); } catch (_) {} }
      try { await proxyServer.stop(); } catch (_) {}
      if (mounted) {
        setState(() {
          _isCapturing = false;
          _info = e is SocketException ? '端口 19099 无法启动，请检查冲突' :
            e is StateError ? e.message : '启动失败，请检查系统兼容性或授权';
        });
        _selectIndex.value = 3;
        FlutterToastr.show(_info, context);
      }
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Widget _connection() {
    final collector = MeituanImageCollector.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('连接检查 · 1.4.6')),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value:false,label:Text('本机 Wi-Fi')),
            ButtonSegment(value:true,label:Text('安卓 VPN')),
          ],
          selected: {_vpn},
          onSelectionChanged: (_isCapturing || _busy) ? null : (s) => setState(() {
            _vpn = s.first; _info='尚未启动'; _peers=0;
          }),
        ),
        const SizedBox(height:20),
        Text(_info, style: const TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
        const SizedBox(height:10),
        const SelectableText('127.0.0.1    端口 19099',style:TextStyle(fontSize:19)),
        const SizedBox(height:12),
        Text('外部连接 $_peers 次    可读请求 ${collector.visibleRequests.value} 次    图片响应 ${collector.imageResponses.value} 次'),
        const SizedBox(height:12),
        if (_isCapturing) Text(_peers == 0 ? '还没有应用接入。若鸿蒙无法连接 APK 内部端口，请恢复 Wi-Fi 原设置。' :
          collector.visibleRequests.value == 0 ? '有连接，尚未看到可读的美团素材链接。加密请求直接透传。' :
          '已收到美团相关请求，请到素材页查看分类。', style: const TextStyle(height:1.55)),
        const SizedBox(height:16),
        FilledButton(onPressed:_busy?null:_toggleCapture,child: Text(_isCapturing?'停止':'启动并自检')),
        TextButton(onPressed:()=>_selectIndex.value=0,child:const Text('查看素材')),
        const Divider(height:28),
        Text(_vpn ? '适用于美团和门店素材运行在同一安卓环境的情况。确认系统授权后再打开美团。' :
          '只在本机监听。自检通过后，如手机可以访问此端口，可把当前 Wi-Fi 的手动代理设为上述地址和端口。进入美团后打开目标门店点菜页。结束前先恢复原代理设置。',
          style:const TextStyle(height:1.6)),
        const SizedBox(height:10),
        const Text('无需根证书。仅处理可见的素材地址，不解密 HTTPS。请仅在得到授权的设备和门店使用。图片按还原地址直接下载，失败时不以预览图代替。',style:TextStyle(height:1.55)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      MaterialCaptureTab(
        isCapturing: _isCapturing,
        onToggleCapture: _toggleCapture,
        onGoCertTab: () => _selectIndex.value = 3,
      ),
      MaterialProductsTab(
        isCapturing: _isCapturing,
        onToggleCapture: _toggleCapture,
        onGoCertTab: () => _selectIndex.value = 3,
      ),
      const MaterialHistoryTab(),
      _connection(),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _exitTime > 1500) {
          _exitTime = now;
          FlutterToastr.show('再按一次退出门店素材', context);
          return;
        }
        SystemNavigator.pop();
      },
      child: ValueListenableBuilder<int>(
        valueListenable: _selectIndex,
        builder: (context, index, _) {
          final theme = Theme.of(context);
          return Scaffold(
            body: IndexedStack(index: index, children: pages),
            bottomNavigationBar: Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.45), width: 0.5)),
              ),
              child: SafeArea(
                top: false,
                child: BottomNavigationBar(
                  type: BottomNavigationBarType.fixed,
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  currentIndex: index,
                  selectedFontSize: 11,
                  unselectedFontSize: 11,
                  onTap: (i) => _selectIndex.value = i,
                  items: const [
                    BottomNavigationBarItem(
                      icon: Icon(Icons.photo_library_outlined, size: 22),
                      activeIcon: Icon(Icons.photo_library_rounded, size: 22),
                      label: '素材',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.table_chart_outlined, size: 22),
                      activeIcon: Icon(Icons.table_chart_rounded, size: 22),
                      label: '商品',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.history_rounded, size: 22),
                      label: '历史',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.wifi, size: 22),
                      activeIcon: Icon(Icons.wifi, size: 22),
                      label: '连接',
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
