import 'package:mobile_scanner/mobile_scanner.dart';

/// 零售场景支持的条码格式：覆盖六种必测格式与常见零售码制。
const List<BarcodeFormat> kRetailBarcodeFormats = <BarcodeFormat>[
  BarcodeFormat.ean13,
  BarcodeFormat.ean8,
  BarcodeFormat.upcA,
  BarcodeFormat.upcE,
  BarcodeFormat.code128,
  BarcodeFormat.qrCode,
  BarcodeFormat.code39,
  BarcodeFormat.code93,
  BarcodeFormat.itf14,
  BarcodeFormat.codabar,
];

/// [format] 是否属于共享的零售码制列表。
bool isRetailBarcodeFormat(BarcodeFormat format) =>
    kRetailBarcodeFormats.contains(format);
