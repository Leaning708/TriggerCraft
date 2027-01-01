import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../models/device_target.dart';
import '../models/macro_script.dart';
import '../state/app_store.dart';

enum PhoneViewportMode { control, pickPoint, pickRect }

class LivePhoneViewport extends StatefulWidget {
  final AppStore store;
  final PhoneViewportMode mode;
  final bool showToolbar;
  final ValueChanged<({int x, int y})>? onPointPicked;
  final ValueChanged<ScreenRect>? onRectSelected;
  final ScreenRect? selectedRect;
  final VoidCallback? onExpand;
  final VoidCallback? onClose;

  const LivePhoneViewport({
    super.key,
    required this.store,
    this.mode = PhoneViewportMode.control,
    this.showToolbar = true,
    this.onPointPicked,
    this.onRectSelected,
    this.selectedRect,
    this.onExpand,
    this.onClose,
  });

  @override
  State<LivePhoneViewport> createState() => _LivePhoneViewportState();
}

class _LivePhoneViewportState extends State<LivePhoneViewport> {
  Timer? _frameTimer;
  ui.Image? _image;
  int _lastSeq = 0;
  bool _decoding = false;
  List<OverlayMarkerModel> _markers = const [];
  Offset? _dragStartPx;
  Offset? _dragCurrentPx;
  Offset? _hoverPx;
  bool _pointerDown = false;

  @override
  void initState() {
    super.initState();
    _frameTimer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
    _tick();
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  void _tick() {
    if (!mounted) return;
    final store = widget.store;
    if (!store.isAdbTarget) return;

    final nextMarkers = store.bridge.getActiveOverlayMarkers();
    bool needSetState = nextMarkers.length != _markers.length;
    if (!needSetState && nextMarkers.isNotEmpty) {
      needSetState = true;
    }
    _markers = nextMarkers;

    if (!_decoding) {
      final frame = store.bridge.copyLatestPhoneFrame(_lastSeq);
      if (frame != null) {
        _lastSeq = frame.seq;
        _decoding = true;
        ui.decodeImageFromPixels(
          frame.rgba,
          frame.width,
          frame.height,
          ui.PixelFormat.rgba8888,
          (img) {
            if (!mounted) {
              img.dispose();
              return;
            }
            final old = _image;
            setState(() {
              _image = img;
              _decoding = false;
            });
            old?.dispose();
          },
        );
        return;
      }
    }

    if (needSetState) {
      setState(() {});
    }
  }

  Rect _fitRect(Size box, int imgW, int imgH) {
    if (imgW <= 0 || imgH <= 0 || box.width <= 0 || box.height <= 0) {
      return Rect.fromLTWH(0, 0, box.width, box.height);
    }
    final scale = (box.width / imgW) < (box.height / imgH)
        ? (box.width / imgW)
        : (box.height / imgH);
    final w = imgW * scale;
    final h = imgH * scale;
    return Rect.fromLTWH((box.width - w) * 0.5, (box.height - h) * 0.5, w, h);
  }

  ({int x, int y}) _deviceSize() {
    if (_image != null) {
      return (x: _image!.width, y: _image!.height);
    }
    final st = widget.store.deviceStatus;
    return (
      x: st.videoWidth > 0 ? st.videoWidth : 1080,
      y: st.videoHeight > 0 ? st.videoHeight : 2400,
    );
  }

  Offset? _localToDevice(Offset local, Rect drawRect, int devW, int devH) {
    if (drawRect.width <= 0 || drawRect.height <= 0) return null;
    final nx = ((local.dx - drawRect.left) / drawRect.width).clamp(0.0, 1.0);
    final ny = ((local.dy - drawRect.top) / drawRect.height).clamp(0.0, 1.0);
    return Offset(nx * (devW - 1), ny * (devH - 1));
  }

  ScreenRect? _currentDragRect() {
    if (_dragStartPx == null || _dragCurrentPx == null) return widget.selectedRect;
    final x0 = _dragStartPx!.dx < _dragCurrentPx!.dx ? _dragStartPx!.dx : _dragCurrentPx!.dx;
    final y0 = _dragStartPx!.dy < _dragCurrentPx!.dy ? _dragStartPx!.dy : _dragCurrentPx!.dy;
    final x1 = _dragStartPx!.dx > _dragCurrentPx!.dx ? _dragStartPx!.dx : _dragCurrentPx!.dx;
    final y1 = _dragStartPx!.dy > _dragCurrentPx!.dy ? _dragStartPx!.dy : _dragCurrentPx!.dy;
    final w = (x1 - x0).round();
    final h = (y1 - y0).round();
    if (w < 4 || h < 4) return null;
    return ScreenRect(x: x0.round(), y: y0.round(), width: w, height: h);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = widget.store.deviceStatus;
    final dev = _deviceSize();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showToolbar)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(bottom: BorderSide(color: theme.dividerColor)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.phone_android_rounded,
                  size: 14,
                  color: status.connected ? AppTheme.statusRunning : AppTheme.statusRecording,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    status.shortLabel,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  status.resolutionLabel,
                  style: monoStyle(fontSize: 10.5, color: theme.hintColor),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: status.screenOff ? '亮屏' : '息屏挂机（防烧屏）',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  onPressed: () => widget.store.setPhoneDisplayPower(status.screenOff),
                  icon: Icon(
                    status.screenOff ? Icons.brightness_high_rounded : Icons.bedtime_outlined,
                    size: 15,
                    color: status.screenOff ? AppTheme.statusWarning : null,
                  ),
                ),
                if (widget.onExpand != null)
                  IconButton(
                    tooltip: '大屏放大查看',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                    onPressed: widget.onExpand,
                    icon: const Icon(Icons.open_in_full_rounded, size: 14),
                  ),
                IconButton(
                  tooltip: widget.onClose != null ? '关闭放大视图' : '收起投屏栏',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  onPressed: widget.onClose ?? widget.store.togglePhonePane,
                  icon: const Icon(Icons.close_rounded, size: 15),
                ),
              ],
            ),
          ),
        Expanded(
          child: Container(
            color: const Color(0xFF0A0D14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final drawRect = _fitRect(constraints.biggest, dev.x, dev.y);
                final dragRect = widget.mode == PhoneViewportMode.pickRect ? _currentDragRect() : null;

                return MouseRegion(
                  onHover: (e) {
                    if (widget.mode != PhoneViewportMode.control) {
                      final pt = _localToDevice(e.localPosition, drawRect, dev.x, dev.y);
                      if (pt != null) setState(() => _hoverPx = pt);
                    }
                  },
                  onExit: (_) {
                    if (_hoverPx != null) setState(() => _hoverPx = null);
                  },
                  child: Listener(
                  onPointerDown: (e) {
                    final pt = _localToDevice(e.localPosition, drawRect, dev.x, dev.y);
                    if (pt == null) return;
                    if (widget.mode == PhoneViewportMode.control) {
                      _pointerDown = true;
                      widget.store.sendPhoneTouch(0, pt.dx.round(), pt.dy.round());
                    } else if (widget.mode == PhoneViewportMode.pickPoint) {
                      widget.onPointPicked?.call((x: pt.dx.round(), y: pt.dy.round()));
                    } else if (widget.mode == PhoneViewportMode.pickRect) {
                      setState(() {
                        _dragStartPx = pt;
                        _dragCurrentPx = pt;
                      });
                    }
                  },
                  onPointerMove: (e) {
                    final pt = _localToDevice(e.localPosition, drawRect, dev.x, dev.y);
                    if (pt == null) return;
                    if (widget.mode == PhoneViewportMode.control && _pointerDown) {
                      widget.store.sendPhoneTouch(2, pt.dx.round(), pt.dy.round());
                    } else if (widget.mode == PhoneViewportMode.pickRect && _dragStartPx != null) {
                      setState(() => _dragCurrentPx = pt);
                    }
                  },
                  onPointerUp: (e) {
                    final pt = _localToDevice(e.localPosition, drawRect, dev.x, dev.y);
                    if (widget.mode == PhoneViewportMode.control && _pointerDown) {
                      _pointerDown = false;
                      if (pt != null) {
                        widget.store.sendPhoneTouch(1, pt.dx.round(), pt.dy.round());
                      }
                    } else if (widget.mode == PhoneViewportMode.pickRect && _dragStartPx != null) {
                      if (pt != null) _dragCurrentPx = pt;
                      final rect = _currentDragRect();
                      setState(() {});
                      if (rect != null) {
                        widget.onRectSelected?.call(rect);
                      }
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_image != null)
                        Positioned.fromRect(
                          rect: drawRect,
                          child: RawImage(image: _image, fit: BoxFit.fill),
                        )
                      else
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.smartphone_rounded,
                                size: 36,
                                color: Color(0xFF475569),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                status.connected ? '等待设备首帧画面...' : '设备画面已断开',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                              ),
                              if (status.lastError != null && status.lastError!.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  child: Text(
                                    status.lastError!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.statusRecording,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      Positioned.fromRect(
                        rect: drawRect,
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _PhoneOverlayPainter(
                              devWidth: dev.x,
                              devHeight: dev.y,
                              markers: _markers,
                              selectionRect: dragRect,
                            ),
                          ),
                        ),
                      ),
                      if (widget.mode != PhoneViewportMode.control && _hoverPx != null)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '(${_hoverPx!.dx.round()}, ${_hoverPx!.dy.round()})',
                                style: monoStyle(fontSize: 11, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                );
              },
            ),
          ),
        ),
        if (widget.showToolbar)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(top: BorderSide(color: theme.dividerColor)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  tooltip: '返回 (Back)',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => widget.store.sendAndroidKey('back'),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 15),
                ),
                IconButton(
                  tooltip: '主页 (Home)',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => widget.store.sendAndroidKey('home'),
                  icon: const Icon(Icons.circle_outlined, size: 15),
                ),
                IconButton(
                  tooltip: '多任务 (Recent)',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => widget.store.sendAndroidKey('app_switch'),
                  icon: const Icon(Icons.crop_square_rounded, size: 15),
                ),
                IconButton(
                  tooltip: '电源键',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => widget.store.sendAndroidKey('power'),
                  icon: const Icon(Icons.power_settings_new_rounded, size: 15),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PhoneOverlayPainter extends CustomPainter {
  final int devWidth;
  final int devHeight;
  final List<OverlayMarkerModel> markers;
  final ScreenRect? selectionRect;

  _PhoneOverlayPainter({
    required this.devWidth,
    required this.devHeight,
    required this.markers,
    required this.selectionRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (devWidth <= 0 || devHeight <= 0) return;
    final sx = size.width / devWidth;
    final sy = size.height / devHeight;

    for (final m in markers) {
      switch (m.kind) {
        case OverlayMarkerKind.searchRoi:
          final r = m.rect;
          if (r == null) continue;
          final rect = Rect.fromLTWH(r.x * sx, r.y * sy, r.width * sx, r.height * sy);
          final paint = Paint()
            ..color = const Color(0xFF38BDF8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5;
          canvas.drawRect(rect, paint);
        case OverlayMarkerKind.matchBox:
          final r = m.rect;
          if (r == null) continue;
          final rect = Rect.fromLTWH(r.x * sx, r.y * sy, r.width * sx, r.height * sy);
          canvas.drawRect(
            rect,
            Paint()
              ..color = const Color(0xFF22D3EE).withValues(alpha: 0.16)
              ..style = PaintingStyle.fill,
          );
          canvas.drawRect(
            rect,
            Paint()
              ..color = const Color(0xFF22D3EE)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
        case OverlayMarkerKind.clickZone:
          final center = Offset(m.cx * sx, m.cy * sy);
          final oval = Rect.fromCenter(
            center: center,
            width: (m.rx * 2 * sx).clamp(6.0, size.width),
            height: (m.ry * 2 * sy).clamp(6.0, size.height),
          );
          canvas.drawOval(
            oval,
            Paint()
              ..color = const Color(0xFF22C55E).withValues(alpha: 0.22)
              ..style = PaintingStyle.fill,
          );
          canvas.drawOval(
            oval,
            Paint()
              ..color = const Color(0xFF22C55E)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.8,
          );
        case OverlayMarkerKind.clickPoint:
          final c = Offset(m.x * sx, m.y * sy);
          final p = Paint()
            ..color = const Color(0xFFFB923C)
            ..strokeWidth = 1.8;
          canvas.drawLine(Offset(c.dx - 7, c.dy), Offset(c.dx + 7, c.dy), p);
          canvas.drawLine(Offset(c.dx, c.dy - 7), Offset(c.dx, c.dy + 7), p);
          canvas.drawCircle(c, 3, p);
      }
    }

    if (selectionRect != null) {
      final sr = selectionRect!;
      final rect = Rect.fromLTWH(sr.x * sx, sr.y * sy, sr.width * sx, sr.height * sy);
      canvas.drawRect(
        rect,
        Paint()
          ..color = AppTheme.seedColor.withValues(alpha: 0.22)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRect(
        rect,
        Paint()
          ..color = AppTheme.seedColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PhoneOverlayPainter old) => true;
}

Future<void> showDeviceManagerDialog(BuildContext context, AppStore store) async {
  unawaited(store.refreshAdbDevices());
  final ipCtrl = TextEditingController(text: store.settings.lastAdbAddr ?? '');
  final pairAddrCtrl = TextEditingController();
  final pairCodeCtrl = TextEditingController();
  var showPairing = false;
  var pairing = false;
  String? pairNotice;
  var maxSize = store.settings.adbMaxSize;
  var maxFps = store.settings.adbMaxFps;
  var turnScreenOff = store.settings.adbTurnScreenOff;

  await showDialog<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(
      listenable: store,
      builder: (ctx, _) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final isAdb = store.isAdbTarget;
          final st = store.deviceStatus;
          return AlertDialog(
            title: const Text('目标设备管理（本机 / ADB scrcpy 真机）'),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: !isAdb ? AppTheme.seedColor : Theme.of(ctx).dividerColor,
                        ),
                      ),
                      leading: const Icon(Icons.desktop_windows_rounded),
                      title: const Text('本机 (Windows)'),
                      subtitle: const Text('直接操控当前电脑鼠标、键盘与屏幕识别'),
                      trailing: !isAdb
                          ? const Icon(Icons.check_circle_rounded, color: AppTheme.statusRunning)
                          : TextButton(
                              onPressed: store.connectingDevice
                                  ? null
                                  : () async {
                                      await store.selectLocalDevice();
                                      if (ctx.mounted) Navigator.pop(ctx);
                                    },
                              child: const Text('切换'),
                            ),
                    ),
                    if (store.hasPairingKey) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: AppTheme.statusRunning.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: AppTheme.statusRunning.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.verified_user_rounded,
                              size: 15,
                              color: AppTheme.statusRunning,
                            ),
                            const SizedBox(width: 7),
                            const Expanded(
                              child: Text(
                                '本机已保存配对密钥，已配对设备无需重复配对！点刷新自动发现，或点「固定 5555」免输动态端口。',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'ADB 真机列表（scrcpy v3.1 实时流）',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                        if (!isAdb &&
                            ((store.settings.lastAdbAddr?.isNotEmpty ?? false) ||
                                (store.settings.lastAdbSerial?.isNotEmpty ?? false)))
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: store.connectingDevice
                                ? null
                                : () async {
                                    final ok = await store.quickReconnectLastAdb();
                                    if (ok && ctx.mounted) Navigator.pop(ctx);
                                  },
                            icon: const Icon(Icons.replay_rounded, size: 15),
                            label: const Text('一键重连上次', style: TextStyle(fontSize: 12)),
                          ),
                        IconButton(
                          tooltip: '刷新设备列表（自动 mDNS 发现已配对设备）',
                          visualDensity: VisualDensity.compact,
                          onPressed: store.connectingDevice ? null : store.refreshAdbDevices,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ipCtrl,
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: '无线 ADB 地址，如 192.168.1.50:5555',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: store.connectingDevice
                              ? null
                              : () => store.connectAdbTcp(ipCtrl.text),
                          child: const Text('无线连接'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        ),
                        onPressed: () => setLocal(() {
                          showPairing = !showPairing;
                          if (showPairing && pairAddrCtrl.text.isEmpty) {
                            final cur = ipCtrl.text.trim();
                            final colon = cur.lastIndexOf(':');
                            if (colon > 0) {
                              pairAddrCtrl.text = '${cur.substring(0, colon)}:';
                            }
                          }
                        }),
                        icon: Icon(
                          showPairing ? Icons.expand_less_rounded : Icons.phonelink_lock_rounded,
                          size: 16,
                        ),
                        label: const Text(
                          'Android 11+ 首次配对（配对码）',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    if (showPairing) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Theme.of(ctx).scaffoldBackgroundColor,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Theme.of(ctx).dividerColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '① 打开手机「无线调试 → 使用配对码配对设备」，填入配对端口和 6 位配对码点「执行配对」；'
                              '② 返回「无线调试」主界面，用顶部显示的连接端口点上方「无线连接」。',
                              style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).hintColor),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: TextField(
                                    controller: pairAddrCtrl,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      labelText: '配对 IP:端口',
                                      hintText: '192.168.1.181:xxxxx',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextField(
                                    controller: pairCodeCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      labelText: '6 位配对码',
                                      hintText: '123456',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: (pairing || store.connectingDevice)
                                      ? null
                                      : () async {
                                          setLocal(() {
                                            pairing = true;
                                            pairNotice = null;
                                          });
                                          final ok = await store.pairAdbTcp(
                                            pairAddrCtrl.text,
                                            pairCodeCtrl.text,
                                          );
                                          if (ctx.mounted) {
                                            setLocal(() {
                                              pairing = false;
                                              if (ok) {
                                                pairNotice = '配对成功！请填入无线调试主界面的连接端口，再点「无线连接」。';
                                              }
                                            });
                                          }
                                        },
                                  child: pairing
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Text('执行配对'),
                                ),
                              ],
                            ),
                            if (pairNotice != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                pairNotice!,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.statusRunning,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('清晰度:', style: TextStyle(fontSize: 12)),
                        for (final opt in [(0, '原画'), (1080, '1080p'), (720, '720p')])
                          ChoiceChip(
                            label: Text(opt.$2, style: const TextStyle(fontSize: 11.5)),
                            visualDensity: VisualDensity.compact,
                            selected: maxSize == opt.$1,
                            onSelected: (_) => setLocal(() => maxSize = opt.$1),
                          ),
                        const SizedBox(width: 6),
                        const Text('帧率:', style: TextStyle(fontSize: 12)),
                        for (final fps in [30, 60])
                          ChoiceChip(
                            label: Text('${fps}fps', style: const TextStyle(fontSize: 11.5)),
                            visualDensity: VisualDensity.compact,
                            selected: maxFps == fps,
                            onSelected: (_) => setLocal(() => maxFps = fps),
                          ),
                      ],
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('连接后自动息屏挂机（防烧屏、降温）', style: TextStyle(fontSize: 12.5)),
                      value: turnScreenOff,
                      onChanged: (v) => setLocal(() => turnScreenOff = v == true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('启动软件时自动重连上次设备（静默发现）', style: TextStyle(fontSize: 12.5)),
                      value: store.settings.adbAutoReconnect,
                      onChanged: (v) => store.updateSettings(
                        store.settings.copyWith(adbAutoReconnect: v == true),
                      ),
                    ),
                    if (store.deviceError != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.statusRecording.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          store.deviceError!,
                          style: const TextStyle(fontSize: 12, color: AppTheme.statusRecording),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    if (store.adbDevices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          '暂未检测到在线 ADB 设备。\n请确认设备已开启「无线调试」且与电脑在同一 Wi-Fi，或通过 USB 连接。',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
                        ),
                      )
                    else
                      for (final d in store.adbDevices) ...[
                        ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: (isAdb && st.serial == d.serial)
                                  ? AppTheme.seedColor
                                  : Theme.of(ctx).dividerColor,
                            ),
                          ),
                          leading: Icon(
                            Icons.phone_android_rounded,
                            color: d.isReady ? AppTheme.statusRunning : AppTheme.statusWarning,
                          ),
                          title: Text(d.model, style: const TextStyle(fontSize: 13)),
                          subtitle: Text(
                            '${d.serial} · ${d.stateLabel}',
                            style: monoStyle(fontSize: 11),
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (d.isReady && !d.serial.endsWith(':5555'))
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  ),
                                  onPressed: (store.pinningTcpip || store.connectingDevice)
                                      ? null
                                      : () async {
                                          final ok = await store.pinDeviceTcpip5555(d.serial);
                                          if (ok && ctx.mounted) Navigator.pop(ctx);
                                        },
                                  child: store.pinningTcpip
                                      ? const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Text('固定 5555', style: TextStyle(fontSize: 11.5)),
                                ),
                              if (isAdb && st.serial == d.serial)
                                const Icon(Icons.check_circle_rounded,
                                    color: AppTheme.statusRunning)
                              else
                                FilledButton(
                                  onPressed: (!d.isReady || store.connectingDevice)
                                      ? null
                                      : () async {
                                          final ok = await store.selectAdbDevice(
                                            d.serial,
                                            maxSize: maxSize,
                                            maxFps: maxFps,
                                            turnScreenOff: turnScreenOff,
                                          );
                                          if (ok && ctx.mounted) Navigator.pop(ctx);
                                        },
                                  child: store.connectingDevice
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : const Text('连接'),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                    Builder(
                      builder: (_) {
                        final onlineSerials = store.adbDevices.map((e) => e.serial).toSet();
                        final offlineSaved = store.settings.savedAdbDevices
                            .where((s) => !onlineSerials.contains(s.addr))
                            .toList();
                        if (offlineSaved.isEmpty) return const SizedBox.shrink();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 10),
                            Text(
                              '已记住的无线设备',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                                color: Theme.of(ctx).hintColor,
                              ),
                            ),
                            const SizedBox(height: 6),
                            for (final saved in offlineSaved) ...[
                              ListTile(
                                dense: true,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: BorderSide(color: Theme.of(ctx).dividerColor),
                                ),
                                leading: Icon(
                                  Icons.history_rounded,
                                  color: Theme.of(ctx).hintColor,
                                  size: 20,
                                ),
                                title: Text(saved.displayName,
                                    style: const TextStyle(fontSize: 12.5)),
                                subtitle: Text(saved.addr, style: monoStyle(fontSize: 11)),
                                trailing: Wrap(
                                  spacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    FilledButton.tonal(
                                      onPressed: store.connectingDevice
                                          ? null
                                          : () async {
                                              ipCtrl.text = saved.addr;
                                              final ok = await store.connectAdbTcp(saved.addr);
                                              if (ok) {
                                                final selOk = await store.selectAdbDevice(
                                                  saved.addr,
                                                  maxSize: maxSize,
                                                  maxFps: maxFps,
                                                  turnScreenOff: turnScreenOff,
                                                );
                                                if (selOk && ctx.mounted) Navigator.pop(ctx);
                                              }
                                            },
                                      child: const Text('重连', style: TextStyle(fontSize: 12)),
                                    ),
                                    IconButton(
                                      tooltip: '移除记录',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => store.removeSavedAdbDevice(saved.addr),
                                      icon: const Icon(Icons.close_rounded, size: 16),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
            ],
          );
        },
      ),
    ),
  );
}

Future<void> showExpandedPhoneDialog(BuildContext context, AppStore store) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final sz = MediaQuery.sizeOf(ctx);
      return Dialog(
        insetPadding: const EdgeInsets.all(20),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: (sz.width * 0.90).clamp(520.0, 1500.0),
          height: (sz.height * 0.88).clamp(460.0, 960.0),
          child: LivePhoneViewport(
            store: store,
            showToolbar: true,
            onClose: () => Navigator.pop(ctx),
          ),
        ),
      );
    },
  );
}

Future<ScreenRect?> showPhoneRegionPickerDialog(
  BuildContext context,
  AppStore store, {
  String title = '在手机画面上拖拽框选区域',
}) async {
  ScreenRect? picked;
  return showDialog<ScreenRect>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final sz = MediaQuery.sizeOf(ctx);
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: (sz.width * 0.82).clamp(480.0, 1280.0),
            height: (sz.height * 0.78).clamp(440.0, 860.0),
            child: Column(
              children: [
                Expanded(
                  child: LivePhoneViewport(
                    store: store,
                    mode: PhoneViewportMode.pickRect,
                    showToolbar: false,
                    selectedRect: picked,
                    onRectSelected: (r) => setLocal(() => picked = r),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  picked == null
                      ? '按住鼠标左键在画面上拖拽框选'
                      : '已选区域：X=${picked!.x}, Y=${picked!.y}, ${picked!.width}×${picked!.height}',
                  style: monoStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: picked == null ? null : () => Navigator.pop(ctx, picked),
              child: const Text('确认'),
            ),
          ],
        );
      },
    ),
  );
}

Future<({int x, int y})?> showPhonePointPickerDialog(
  BuildContext context,
  AppStore store, {
  String title = '在手机画面上点击选取坐标',
}) async {
  ({int x, int y})? picked;
  return showDialog<({int x, int y})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final sz = MediaQuery.sizeOf(ctx);
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: (sz.width * 0.82).clamp(480.0, 1280.0),
            height: (sz.height * 0.78).clamp(440.0, 860.0),
            child: Column(
              children: [
                Expanded(
                  child: LivePhoneViewport(
                    store: store,
                    mode: PhoneViewportMode.pickPoint,
                    showToolbar: false,
                    onPointPicked: (p) => setLocal(() => picked = p),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  picked == null ? '单击手机画面上的任意位置' : '已选坐标：(${picked!.x}, ${picked!.y})',
                  style: monoStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: picked == null ? null : () => Navigator.pop(ctx, picked),
              child: const Text('确认'),
            ),
          ],
        );
      },
    ),
  );
}
