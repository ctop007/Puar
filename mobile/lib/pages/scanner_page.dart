import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/transfer_models.dart';
import '../services/native_bridge.dart';

/// 返回空结果代表取消，返回空二维码代表改用手动输入地址。
typedef ScanResult = ({QrPairPayload? payload});

class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;
  bool _leftApp = false;
  Future<void>? _stopping;
  String? _hintMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_handled) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _leftApp = true;
    }
    final camera = _controller.value;
    if (state == AppLifecycleState.resumed) {
      final retry = _leftApp || camera.hasCameraPermission;
      _leftApp = false;
      if (retry) _resumeCamera();
    } else if (state == AppLifecycleState.inactive && camera.isRunning) {
      _stopping = _stopCamera();
    }
  }

  Future<void> _stopCamera() async {
    try {
      await _controller.stop();
    } catch (_) {
      // 部分设备锁屏时系统已先释放相机，回到前台后再尝试打开。
    }
  }

  Future<void> _resumeCamera() async {
    await _stopping;
    if (!mounted ||
        _handled ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        _controller.value.isRunning ||
        _controller.value.isStarting) {
      return;
    }
    try {
      await _controller.start();
    } catch (_) {
      if (mounted && !_handled) setState(() => _hintMessage = '相机暂时不可用，请重试');
    }
  }

  Future<void> _openSettings() async {
    final opened = await NativeBridge.instance.openAppSettings();
    if (opened || !mounted || _handled) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请从系统设置中打开快传的相机权限')));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  void _finish(QrPairPayload? payload) {
    if (_handled || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _handled = true;
    Navigator.of(context).pop<ScanResult>((payload: payload));
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled || !mounted) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw.isEmpty) continue;
      final payload = QrPairPayload.tryParse(raw);
      if (payload != null) {
        _finish(payload);
        return;
      }
      if (_hintMessage == null) setState(() => _hintMessage = '请扫描 Mac 上「局域网快传」的二维码');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('扫码连接电脑', style: TextStyle(color: Colors.white)),
        actions: [
          ValueListenableBuilder(
            valueListenable: _controller,
            builder: (context, state, _) {
              if (!state.isRunning || state.torchState == TorchState.unavailable) {
                return const SizedBox.shrink();
              }
              final on = state.torchState == TorchState.on;
              return IconButton(
                tooltip: on ? '关闭闪光灯' : '打开闪光灯',
                icon: Icon(on ? Icons.flash_on : Icons.flash_off),
                onPressed: () async {
                  try {
                    await _controller.toggleTorch();
                  } catch (_) {
                    if (mounted) setState(() => _hintMessage = '闪光灯暂时不可用');
                  }
                },
              );
            },
          ),
        ],
      ),
      body: MobileScanner(
        controller: _controller,
        onDetect: _onDetect,
        errorBuilder: (context, error) {
          final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.no_photography_outlined, size: 36, color: Colors.white70),
                  const SizedBox(height: 16),
                  Text(
                    denied ? '请在系统设置中允许快传使用相机' : '相机暂时不可用',
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: denied ? _openSettings : _resumeCamera,
                    child: Text(denied ? '前往设置' : '重试相机'),
                  ),
                  TextButton(
                    onPressed: () => _finish(null),
                    child: const Text('输入电脑地址', style: TextStyle(color: Colors.white)),
                  ),
                ],
              ),
            ),
          );
        },
        overlayBuilder: (context, bounds) {
          final size = math.min(252.0, math.min(bounds.maxWidth * 0.72, bounds.maxHeight * 0.56));
          return SafeArea(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Center(
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white, width: 2.5),
                      ),
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.fromLTRB(22, 4, 22, 22),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    _hintMessage ?? '对准电脑上的快传二维码',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.45),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
