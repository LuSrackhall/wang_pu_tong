import '../event.dart';
import '../hlc.dart';
import 'projection_support.dart';
import 'stock_unit_projection.dart';

/// 按 productId 聚合的可售商品视图，字段全部来自 [StockUnitRecord]。
///
/// 商品名称/分类/启停状态与可售商品同源，不再有独立商品主档投影。
final class ProductRecord {
  ProductRecord._({
    required this.productId,
    required String name,
    required String category,
    required bool active,
    required String createdEventId,
    required DateTime createdAt,
    required bool hasCreation,
    required Map<String, Hlc> fieldVersions,
    required Hlc? lastHlc,
  }) : _name = name,
       _category = category,
       _active = active,
       _createdEventId = createdEventId,
       _createdAt = createdAt,
       _hasCreation = hasCreation,
       _fieldVersions = Map<String, Hlc>.from(fieldVersions),
       _lastHlc = lastHlc;

  final String productId;
  String _name;
  String _category;
  bool _active;
  String _createdEventId;
  DateTime _createdAt;
  bool _hasCreation;
  final Map<String, Hlc> _fieldVersions;
  Hlc? _lastHlc;

  String get name => _name;
  String get category => _category;
  bool get active => _active;
  String get createdEventId => _createdEventId;
  DateTime get createdAt => _createdAt;
  bool get hasCreation => _hasCreation;
  Hlc? get lastHlc => _lastHlc;
  Map<String, Hlc> get fieldVersions =>
      Map<String, Hlc>.unmodifiable(_fieldVersions);

  /// 从同一商品下的可售商品聚合出唯一视图；成员字段按 HLC 全序取最新值。
  factory ProductRecord.fromStockUnits({
    required String productId,
    required Iterable<StockUnitRecord> units,
  }) {
    final List<StockUnitRecord> members = units
        .where((StockUnitRecord unit) => unit.productId == productId)
        .toList(growable: false);
    if (members.isEmpty) {
      throw ArgumentError('商品不存在: $productId');
    }
    members.sort((a, b) {
      final byHlc = _compareHlc(a.lastHlc, b.lastHlc);
      if (byHlc != 0) {
        return byHlc;
      }
      return a.stockUnitId.compareTo(b.stockUnitId);
    });
    final StockUnitRecord latest = members.last;
    return ProductRecord._(
      productId: productId,
      name: latest.name,
      category: latest.category,
      active: members.any((StockUnitRecord unit) => unit.active),
      createdEventId: latest.createdEventId,
      createdAt: latest.createdAt,
      hasCreation: latest.hasCreation,
      fieldVersions: latest.fieldVersions,
      lastHlc: latest.lastHlc,
    );
  }

  static int _compareHlc(Hlc? a, Hlc? b) {
    if (a == null && b == null) {
      return 0;
    }
    if (a == null) {
      return -1;
    }
    if (b == null) {
      return 1;
    }
    return a.compareTo(b);
  }
}

/// 按 productId 从可售商品投影聚合的商品只读视图（无独立事件或表）。
final class ProductProjection {
  ProductProjection(this.stockUnits);

  final StockUnitProjection stockUnits;

  Map<String, ProductRecord> get products => <String, ProductRecord>{
    for (final String productId in _productIds())
      productId: ProductRecord.fromStockUnits(
        productId: productId,
        units: stockUnits.stockUnits.values,
      ),
  };

  ProductRecord? product(String productId) {
    final units = stockUnits.unitsForProduct(productId);
    if (units.isEmpty) {
      return null;
    }
    return ProductRecord.fromStockUnits(
      productId: productId,
      units: units,
    );
  }

  Set<String> _productIds() => stockUnits.stockUnits.values
      .map((StockUnitRecord unit) => unit.productId)
      .toSet();

  void apply(DomainEvent event) {}
}
