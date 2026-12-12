import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform/hardware_providers.dart';
import '../../platform/hardware_settings.dart';
import '../../platform/pos_hardware.dart';

/// Windows 外设设置：扫码枪、小票打印机、钱箱与客显。
class HardwarePage extends ConsumerStatefulWidget {
  const HardwarePage({super.key});

  @override
  ConsumerState<HardwarePage> createState() => _HardwarePageState();
}

class _HardwarePageState extends ConsumerState<HardwarePage> {
  static const List<int> _baudRates = <int>[4800, 9600, 19200, 115200];

  late ScannerMode _scannerMode;
  late CustomerDisplayMode _customerDisplayMode;
  late PaperWidth _paperWidth;
  late bool _autoPrintReceipt;
  late bool _openCashDrawerOnCash;
  late int _cashDrawerConnector;
  late int _scannerBaudRate;
  late int _customerDisplayBaudRate;
  late final TextEditingController _printerNameController;
  late final TextEditingController _scannerPortController;
  late final TextEditingController _customerDisplayPortController;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final HardwareSettings settings = ref.read(hardwareSettingsProvider);
    _scannerMode = settings.scannerMode;
    _customerDisplayMode = settings.customerDisplayMode;
    _paperWidth = settings.paperWidth;
    _autoPrintReceipt = settings.autoPrintReceipt;
    _openCashDrawerOnCash = settings.openCashDrawerOnCash;
    _cashDrawerConnector = settings.cashDrawerConnector;
    _scannerBaudRate = settings.scannerBaudRate;
    _customerDisplayBaudRate = settings.customerDisplayBaudRate;
    _printerNameController = TextEditingController(text: settings.printerName);
    _scannerPortController = TextEditingController(
      text: settings.scannerSerialPort,
    );
    _customerDisplayPortController = TextEditingController(
      text: settings.customerDisplayPort,
    );
  }

  @override
  void dispose() {
    _printerNameController.dispose();
    _scannerPortController.dispose();
    _customerDisplayPortController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isWindows = Platform.isWindows;
    return Scaffold(
      appBar: AppBar(title: const Text('Windows 外设')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          if (!isWindows)
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  '当前平台不是 Windows。配置会保存，部署到 Windows 后生效；'
                  '打印、钱箱与客显测试按钮仅在 Windows 可用。',
                ),
              ),
            ),
          _SectionCard(
            icon: Icons.qr_code_scanner,
            title: '扫码枪',
            children: <Widget>[
              DropdownButtonFormField<ScannerMode>(
                key: const ValueKey<String>('hardware-scanner-mode'),
                initialValue: _scannerMode,
                decoration: const InputDecoration(
                  labelText: '接入方式',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: <DropdownMenuItem<ScannerMode>>[
                  for (final ScannerMode mode in ScannerMode.values)
                    DropdownMenuItem<ScannerMode>(
                      value: mode,
                      child: Text(mode.label),
                    ),
                ],
                onChanged: (ScannerMode? value) {
                  if (value != null) {
                    setState(() => _scannerMode = value);
                  }
                },
              ),
              if (_scannerMode == ScannerMode.serial) ...<Widget>[
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey<String>('hardware-scanner-port'),
                  controller: _scannerPortController,
                  decoration: const InputDecoration(
                    labelText: '串口（如 COM3）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                _BaudRateField(
                  key: const ValueKey<String>('hardware-scanner-baud'),
                  value: _scannerBaudRate,
                  onChanged: (int value) =>
                      setState(() => _scannerBaudRate = value),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'HID 键盘楔入会全局监听扫码输入；条码输入框聚焦时由输入框直接接收，'
                '两者不会重复加购。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          _SectionCard(
            icon: Icons.print_outlined,
            title: '小票打印机（ESC/POS）',
            children: <Widget>[
              TextField(
                key: const ValueKey<String>('hardware-printer-name'),
                controller: _printerNameController,
                decoration: const InputDecoration(
                  labelText: 'Windows 打印机名称',
                  helperText: '控制面板 → 设备和打印机 中的名称，需安装小票打印机驱动',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<PaperWidth>(
                key: const ValueKey<String>('hardware-paper-width'),
                initialValue: _paperWidth,
                decoration: const InputDecoration(
                  labelText: '纸宽',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: <DropdownMenuItem<PaperWidth>>[
                  for (final PaperWidth width in PaperWidth.values)
                    DropdownMenuItem<PaperWidth>(
                      value: width,
                      child: Text(width.label),
                    ),
                ],
                onChanged: (PaperWidth? value) {
                  if (value != null) {
                    setState(() => _paperWidth = value);
                  }
                },
              ),
              SwitchListTile(
                key: const ValueKey<String>('hardware-auto-print'),
                contentPadding: EdgeInsets.zero,
                title: const Text('结账后自动打印小票'),
                value: _autoPrintReceipt,
                onChanged: (bool value) =>
                    setState(() => _autoPrintReceipt = value),
              ),
            ],
          ),
          _SectionCard(
            icon: Icons.point_of_sale_outlined,
            title: '钱箱',
            children: <Widget>[
              SwitchListTile(
                key: const ValueKey<String>('hardware-drawer-on-cash'),
                contentPadding: EdgeInsets.zero,
                title: const Text('现金支付后自动开钱箱'),
                subtitle: const Text('通过小票打印机钱箱接口发送 ESC/POS 脉冲'),
                value: _openCashDrawerOnCash,
                onChanged: (bool value) =>
                    setState(() => _openCashDrawerOnCash = value),
              ),
              DropdownButtonFormField<int>(
                key: const ValueKey<String>('hardware-drawer-connector'),
                initialValue: _cashDrawerConnector,
                decoration: const InputDecoration(
                  labelText: '钱箱接口引脚',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const <DropdownMenuItem<int>>[
                  DropdownMenuItem<int>(value: 0, child: Text('引脚 2（默认）')),
                  DropdownMenuItem<int>(value: 1, child: Text('引脚 5')),
                ],
                onChanged: (int? value) {
                  if (value != null) {
                    setState(() => _cashDrawerConnector = value);
                  }
                },
              ),
            ],
          ),
          _SectionCard(
            icon: Icons.monitor_outlined,
            title: '客显',
            children: <Widget>[
              DropdownButtonFormField<CustomerDisplayMode>(
                key: const ValueKey<String>('hardware-display-mode'),
                initialValue: _customerDisplayMode,
                decoration: const InputDecoration(
                  labelText: '接入方式',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: <DropdownMenuItem<CustomerDisplayMode>>[
                  for (final CustomerDisplayMode mode
                      in CustomerDisplayMode.values)
                    DropdownMenuItem<CustomerDisplayMode>(
                      value: mode,
                      child: Text(mode.label),
                    ),
                ],
                onChanged: (CustomerDisplayMode? value) {
                  if (value != null) {
                    setState(() => _customerDisplayMode = value);
                  }
                },
              ),
              if (_customerDisplayMode ==
                  CustomerDisplayMode.serial) ...<Widget>[
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey<String>('hardware-display-port'),
                  controller: _customerDisplayPortController,
                  decoration: const InputDecoration(
                    labelText: '串口（如 COM2）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                _BaudRateField(
                  key: const ValueKey<String>('hardware-display-baud'),
                  value: _customerDisplayBaudRate,
                  onChanged: (int value) =>
                      setState(() => _customerDisplayBaudRate = value),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '第一版客显采用串口 VFD；多窗口/第二屏方案评估见 '
                'docs/hardware/windows-pos.md。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '测试按钮使用已保存的配置；修改后请先保存再测试。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              FilledButton.icon(
                key: const ValueKey<String>('hardware-save'),
                onPressed: _saving ? null : () => _save(),
                icon: const Icon(Icons.save_outlined),
                label: const Text('保存配置'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey<String>('hardware-test-print'),
                onPressed: isWindows ? _testPrint : null,
                icon: const Icon(Icons.print),
                label: const Text('打印测试页'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey<String>('hardware-test-drawer'),
                onPressed: isWindows ? _testDrawer : null,
                icon: const Icon(Icons.money_outlined),
                label: const Text('打开钱箱'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey<String>('hardware-test-display'),
                onPressed: isWindows ? _testDisplay : null,
                icon: const Icon(Icons.monitor),
                label: const Text('测试客显'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final HardwareSettings settings = HardwareSettings(
        scannerMode: _scannerMode,
        scannerSerialPort: _scannerPortController.text.trim(),
        scannerBaudRate: _scannerBaudRate,
        printerName: _printerNameController.text.trim(),
        paperWidth: _paperWidth,
        autoPrintReceipt: _autoPrintReceipt,
        openCashDrawerOnCash: _openCashDrawerOnCash,
        cashDrawerConnector: _cashDrawerConnector,
        customerDisplayMode: _customerDisplayMode,
        customerDisplayPort: _customerDisplayPortController.text.trim(),
        customerDisplayBaudRate: _customerDisplayBaudRate,
      );
      await ref.read(hardwareSettingsProvider.notifier).save(settings);
      if (mounted) {
        _showMessage('外设配置已保存');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('保存失败：$error', error: true);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _testPrint() async {
    await _runTest(
      () => ref.read(posHardwareProvider).printer.printTestPage(),
      successMessage: '测试页已发送到打印机',
    );
  }

  Future<void> _testDrawer() async {
    await _runTest(
      () => ref.read(posHardwareProvider).cashDrawer.open(),
      successMessage: '开箱指令已发送',
    );
  }

  Future<void> _testDisplay() async {
    await _runTest(
      () => ref.read(posHardwareProvider).customerDisplay.showLines(<String>[
        '旺铺通',
        '客显测试',
      ]),
      successMessage: '客显测试内容已发送',
    );
  }

  Future<void> _runTest(
    Future<void> Function() action, {
    required String successMessage,
  }) async {
    try {
      await action();
      if (mounted) {
        _showMessage(successMessage);
      }
    } on HardwareException catch (error) {
      if (mounted) {
        _showMessage(error.message, error: true);
      }
    } catch (error) {
      if (mounted) {
        _showMessage('测试失败：$error', error: true);
      }
    }
  }

  void _showMessage(String message, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: error ? Theme.of(context).colorScheme.error : null,
        ),
      );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Text(title, style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _BaudRateField extends StatelessWidget {
  const _BaudRateField({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int>(
      initialValue: value,
      decoration: const InputDecoration(
        labelText: '波特率',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: <DropdownMenuItem<int>>[
        for (final int rate in _HardwarePageState._baudRates)
          DropdownMenuItem<int>(value: rate, child: Text('$rate')),
      ],
      onChanged: (int? selected) {
        if (selected != null) {
          onChanged(selected);
        }
      },
    );
  }
}
