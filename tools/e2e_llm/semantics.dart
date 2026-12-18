// 语义树归一化：把 ext.flutter.accessibility.getSemanticsTree 的原始 JSON
// 变成带屏幕绝对坐标的节点列表，并生成给 LLM 看的紧凑文本摘要。

/// 一个语义节点的归一化视图（坐标为根坐标系下的逻辑像素）。
class SemanticNodeView {
  SemanticNodeView({
    required this.id,
    required this.label,
    required this.value,
    required this.hint,
    required this.tooltip,
    required this.flags,
    required this.actions,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final int id;
  final String label;
  final String value;
  final String hint;
  final String tooltip;
  final List<String> flags;
  final List<String> actions;
  final double left;
  final double top;
  final double width;
  final double height;

  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  bool get isActionable => actions.isNotEmpty;

  String toPromptLine() {
    final List<String> parts = <String>['#$id'];
    if (label.isNotEmpty) {
      parts.add('label=${_quote(label)}');
    }
    if (value.isNotEmpty) {
      parts.add('value=${_quote(value)}');
    }
    if (hint.isNotEmpty) {
      parts.add('hint=${_quote(hint)}');
    }
    if (tooltip.isNotEmpty) {
      parts.add('tooltip=${_quote(tooltip)}');
    }
    if (flags.isNotEmpty) {
      parts.add('flags=[${flags.join(',')}]');
    }
    if (actions.isNotEmpty) {
      parts.add('actions=[${actions.join(',')}]');
    }
    parts.add(
      'center=(${centerX.round()},${centerY.round()}) '
      'size=${width.round()}x${height.round()}',
    );
    return parts.join(' ');
  }

  static String _quote(String text) {
    final String clipped = text.length > 120
        ? '${text.substring(0, 120)}…'
        : text;
    return '"${clipped.replaceAll('"', '\\"').replaceAll('\n', ' ')}"';
  }
}

/// 归一化语义树（[data] 是 getSemanticsTree 返回的 data 字段）。
///
/// getSemanticsTree 的 rect/transform 是物理像素（根变换带 devicePixelRatio
/// 缩放），而 handlePointerEvent 注入用逻辑像素：按 [devicePixelRatio] 换算。
List<SemanticNodeView> normalizeSemanticsTree(
  Map<String, Object?> data, {
  double devicePixelRatio = 1.0,
}) {
  final double scale = devicePixelRatio > 0 ? devicePixelRatio : 1.0;
  final Map<int, Map<String, Object?>> raw = <int, Map<String, Object?>>{};
  for (final MapEntry<String, Object?> entry in data.entries) {
    final int? id = int.tryParse(entry.key);
    final Object? value = entry.value;
    if (id != null && value is Map<String, Object?>) {
      raw[id] = value;
    }
  }
  if (raw.isEmpty) {
    return <SemanticNodeView>[];
  }

  // childrenInTraversalOrder → 父节点映射；用于把相对的 transform 合成到根坐标。
  final Map<int, int> parentOf = <int, int>{};
  for (final MapEntry<int, Map<String, Object?>> entry in raw.entries) {
    final Object? children = entry.value['childrenInTraversalOrder'];
    if (children is List<Object?>) {
      for (final Object? child in children) {
        if (child is int) {
          parentOf[child] = entry.key;
        }
      }
    }
  }

  final Map<int, List<double>?> absoluteCache = <int, List<double>?>{};
  List<double>? absoluteTransform(int id) {
    if (absoluteCache.containsKey(id)) {
      return absoluteCache[id];
    }
    final Map<String, Object?> node = raw[id]!;
    final List<double>? own = _asMatrix(node['transform']);
    final int? parent = parentOf[id];
    List<double>? result = own;
    if (parent != null && raw.containsKey(parent)) {
      result = _compose(absoluteTransform(parent), own);
    }
    absoluteCache[id] = result;
    return result;
  }

  final List<SemanticNodeView> views = <SemanticNodeView>[];
  for (final MapEntry<int, Map<String, Object?>> entry in raw.entries) {
    final Map<String, Object?> node = entry.value;
    final Map<String, Object?> rect = _asMap(node['rect']);
    final double left = _asDouble(rect['left']);
    final double top = _asDouble(rect['top']);
    final double width = _asDouble(rect['width']);
    final double height = _asDouble(rect['height']);
    final List<double>? matrix = absoluteTransform(entry.key);
    final List<double> topLeft = _applyMatrix(matrix, left, top);
    final List<double> bottomRight = _applyMatrix(
      matrix,
      left + width,
      top + height,
    );
    views.add(
      SemanticNodeView(
        id: entry.key,
        label: _asString(node['label']),
        value: _asString(node['value']),
        hint: _asString(node['hint']),
        tooltip: _asString(node['tooltip']),
        flags: _asStringList(node['flags']),
        actions: _asStringList(node['actions']),
        left: _min(topLeft[0], bottomRight[0]) / scale,
        top: _min(topLeft[1], bottomRight[1]) / scale,
        width: (bottomRight[0] - topLeft[0]).abs() / scale,
        height: (bottomRight[1] - topLeft[1]).abs() / scale,
      ),
    );
  }
  views.sort((SemanticNodeView a, SemanticNodeView b) {
    final int byTop = a.top.compareTo(b.top);
    return byTop != 0 ? byTop : a.left.compareTo(b.left);
  });
  return views;
}

/// 生成给 LLM 的语义树文本摘要。只保留有文本或有动作的节点，按阅读顺序排序。
String summarizeSemantics(
  List<SemanticNodeView> nodes, {
  int maxLines = 120,
  int maxChars = 12000,
}) {
  final List<SemanticNodeView> useful = nodes
      .where(
        (SemanticNodeView n) =>
            n.label.isNotEmpty ||
            n.value.isNotEmpty ||
            n.hint.isNotEmpty ||
            n.tooltip.isNotEmpty ||
            n.actions.isNotEmpty,
      )
      .toList();
  final StringBuffer buffer = StringBuffer();
  int lines = 0;
  for (final SemanticNodeView node in useful) {
    final String line = node.toPromptLine();
    if (lines >= maxLines || buffer.length + line.length + 1 > maxChars) {
      buffer.writeln('…（语义节点过多，已截断）');
      break;
    }
    buffer.writeln(line);
    lines++;
  }
  if (buffer.isEmpty) {
    return '（当前界面没有可读的语义节点）';
  }
  return buffer.toString();
}

List<double>? _asMatrix(Object? value) {
  if (value is! List<Object?>) {
    return null;
  }
  if (value.length != 16) {
    return null;
  }
  final List<double> result = <double>[];
  for (final Object? item in value) {
    if (item is num) {
      result.add(item.toDouble());
    } else {
      return null;
    }
  }
  return result;
}

/// 列主序 Matrix4 合成：out = parent × child（与 wpt-ykvb drive.mjs 相同算法）。
List<double>? _compose(List<double>? parent, List<double>? child) {
  if (parent == null) {
    return child;
  }
  if (child == null) {
    return parent;
  }
  final List<double> out = List<double>.filled(16, 0);
  for (int r = 0; r < 4; r++) {
    for (int c = 0; c < 4; c++) {
      double sum = 0;
      for (int k = 0; k < 4; k++) {
        sum += parent[k * 4 + r] * child[c * 4 + k];
      }
      out[c * 4 + r] = sum;
    }
  }
  return out;
}

List<double> _applyMatrix(List<double>? matrix, double x, double y) {
  if (matrix == null) {
    return <double>[x, y];
  }
  return <double>[
    matrix[0] * x + matrix[4] * y + matrix[12],
    matrix[1] * x + matrix[5] * y + matrix[13],
  ];
}

double _min(double a, double b) => a < b ? a : b;

Map<String, Object?> _asMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  return <String, Object?>{};
}

double _asDouble(Object? value) {
  if (value is num) {
    return value.toDouble();
  }
  return 0;
}

String _asString(Object? value) {
  if (value is String) {
    return value;
  }
  return '';
}

List<String> _asStringList(Object? value) {
  if (value is List<Object?>) {
    return <String>[
      for (final Object? item in value)
        if (item is String) item,
    ];
  }
  return <String>[];
}
