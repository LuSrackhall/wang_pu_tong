import '../event.dart';
import '../money.dart';

/// 从事件 payload 读取必填字符串字段。
String projectionString(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! String) {
    throw FormatException('payload field "$key" must be a string');
  }
  return value;
}

/// 从事件 payload 读取必填数值字段。
num projectionNumber(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! num) {
    throw FormatException('payload field "$key" must be a number');
  }
  return value;
}

/// 从事件 payload 读取必填整数字段。
int projectionInt(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! int) {
    throw FormatException('payload field "$key" must be an integer');
  }
  return value;
}

/// 从事件 payload 读取必填金额字段。
///
/// 新事件以 `*_cents` 整数分字段为准；旧事件没有该字段时，按原有元
/// 数值换算到分（仅边界兼容）。
Money projectionMoney(Map<String, Object?> payload, String key) {
  final cents = payload['${key}_cents'];
  if (cents is int) {
    return Money.cents(cents);
  }
  return Money.fromYuan(projectionNumber(payload, key));
}

/// 从事件 payload 读取可选金额字段（缺省返回 null）。
Money? projectionOptionalMoney(Map<String, Object?> payload, String key) {
  if (payload.containsKey('${key}_cents')) {
    final cents = payload['${key}_cents'];
    if (cents is int) {
      return Money.cents(cents);
    }
  }
  if (payload[key] == null) {
    return null;
  }
  return projectionMoney(payload, key);
}

/// 从事件 payload 读取必填映射字段。
Map<String, Object?> projectionMap(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! Map) {
    throw FormatException('payload field "$key" must be a map');
  }
  return Map<String, Object?>.from(value);
}

/// 从事件 payload 读取必填列表字段。
List<Object?> projectionList(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! List) {
    throw FormatException('payload field "$key" must be a list');
  }
  return List<Object?>.from(value);
}

/// 从事件 payload 读取对象列表字段。
List<Map<String, Object?>> projectionMapList(
  Map<String, Object?> payload,
  String key,
) {
  return projectionList(payload, key)
      .map((element) {
        if (element is! Map) {
          throw FormatException('payload field "$key" elements must be maps');
        }
        return Map<String, Object?>.from(element);
      })
      .toList(growable: false);
}

/// 事件的确定性全序：先按 HLC，再按 event_id 决胜。
int compareDomainEvents(DomainEvent left, DomainEvent right) {
  final hlcOrder = left.hlc.compareTo(right.hlc);
  if (hlcOrder != 0) {
    return hlcOrder;
  }
  return left.eventId.compareTo(right.eventId);
}

/// 将 JSON 值规范化为按键名排序的输出，便于计算稳定内容哈希。
Object? canonicalProjectionJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return <String, Object?>{
      for (final key in keys) key: canonicalProjectionJson(value[key]),
    };
  }
  if (value is List) {
    return value.map(canonicalProjectionJson).toList(growable: false);
  }
  return value;
}
