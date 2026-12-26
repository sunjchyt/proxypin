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
    MeituanImageCollector.instance.inspectRequest(request);
  }

  @override
  void onResponse(ChannelContext channelContext, HttpResponse response) {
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
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await MeituanImageCollector.instance.init(widget.configuration);
    await proxyServer.start();
    final running = await Vpn.isRunning();
    Vpn.isVpnStarted = running;
    if (mounted) {
      setState(() => _isCapturing = running);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      Vpn.isRunning().then((running) {
        Vpn.isVpnStarted = running;
        if (mounted && _isCapturing != running) {
          setState(() => _isCapturing = running);
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _selectIndex.dispose();
    super.dispose();
  }

  Future<void> _toggleCapture() async {
    if (_isCapturing) {
      Vpn.stopVpn();
      setState(() => _isCapturing = false);
      final archived = await MeituanImageCollector.instance.archiveCurrentSession();
      if (mounted && archived != null) {
        FlutterToastr.show('已停止，本次 ${archived.items.length} 条素材已存入历史', context);
      }
      return;
    }

    if (!proxyServer.isRunning) {
      await proxyServer.start();
    }
    if (!proxyServer.enableSsl) {
      proxyServer.enableSsl = true;
      await proxyServer.configuration.flushConfig();
    }

    final host = Platform.isAndroid ? await localIp(readCache: false) : '127.0.0.1';
    Vpn.startVpn(host, proxyServer.port, proxyServer.configuration);
    if (mounted) {
      setState(() => _isCapturing = true);
      FlutterToastr.show('已开始获取，请打开美团进入门店页面滑动', context);
    }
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
      MaterialCertTab(proxyServer: proxyServer),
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
                      icon: Icon(Icons.verified_user_outlined, size: 22),
                      activeIcon: Icon(Icons.verified_user_rounded, size: 22),
                      label: '证书',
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
