import 'dart:io';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'application/pairing_controller.dart';

/// 扫码/粘贴配对码页面。
class PairingScanPage extends ConsumerStatefulWidget {
  const PairingScanPage({super.key, this.scannerBuilder});

  /// 测试可注入扫码控件；默认在 Android 上启用摄像头。
  final Widget Function(BuildContext context, ValueChanged<String> onCode)?
  scannerBuilder;

  @override
  ConsumerState<PairingScanPage> createState() => _PairingScanPageState();
}

class _PairingScanPageState extends ConsumerState<PairingScanPage> {
  final TextEditingController _manualController = TextEditingController();
  String _status = '将对方的配对二维码放入取景框，或在下方粘贴配对码。';
  String? _lastCode;
  bool _handling = false;

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _handleCode(String raw) async {
    final String code = raw.trim();
    if (code.isEmpty || _handling) {
      return;
    }
    if (code == _lastCode) {
      return;
    }
    _lastCode = code;
    setState(() {
      _handling = true;
      _status = '正在配对…';
    });
    try {
      await ref.read(pairingControllerProvider.future);
      final PairedDevice device = await ref
          .read(pairingControllerProvider.notifier)
          .pairWithCode(code);
      if (!mounted) {
        return;
      }
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      messenger.showSnackBar(
        SnackBar(content: Text('已与 ${device.displayName} 配对')),
      );
    } on PairingException catch (error) {
      if (mounted) {
        setState(() {
          _handling = false;
          _status = error.message;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _handling = false;
          _status = '配对失败：$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(pairingControllerProvider);
    final Widget scanner =
        widget.scannerBuilder?.call(context, _handleCode) ??
        _buildDefaultScanner(context);
    return Scaffold(
      appBar: AppBar(title: const Text('扫码配对')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          scanner,
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey<String>('pairing-manual-code'),
            controller: _manualController,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '粘贴配对码（摄像头不可用时的兜底）',
              border: OutlineInputBorder(),
            ),
            onSubmitted: _handleCode,
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey<String>('pairing-manual-submit'),
                  icon: const Icon(Icons.link),
                  label: const Text('使用粘贴的配对码'),
                  onPressed: _handling
                      ? null
                      : () => _handleCode(_manualController.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_status),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDefaultScanner(BuildContext context) {
    final bool cameraSupported = !kIsWeb && Platform.isAndroid;
    if (!cameraSupported) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: <Widget>[
              const Icon(Icons.no_photography_outlined, size: 48),
              const SizedBox(height: 12),
              Text(
                '当前平台未启用摄像头扫码，请使用下方粘贴配对码。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: MobileScanner(
          onDetect: (BarcodeCapture capture) {
            for (final Barcode barcode in capture.barcodes) {
              final String? rawValue = barcode.rawValue;
              if (rawValue != null && rawValue.isNotEmpty) {
                _handleCode(rawValue);
                break;
              }
            }
          },
        ),
      ),
    );
  }
}
