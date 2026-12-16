/// 商品档案包 CSV 的自实现 RFC 4180 编解码。
library;

/// CSV 语法不合法（文件级错误，由 parser 包装为 `ProductPackageFileError`）。
class ProductPackageCsvFormatException implements Exception {
  const ProductPackageCsvFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// RFC 4180 CSV 编解码器。
class ProductPackageCsvCodec {
  const ProductPackageCsvCodec._();

  /// 把 CSV 文本解析为记录列表（每条记录是字段字符串列表）。
  ///
  /// 支持 `"..."` 内的逗号与换行、`""` 引号转义、CRLF / LF / CR 行结束符。
  /// 引号转义不合法或引号未闭合时抛出 [ProductPackageCsvFormatException]。
  static List<List<String>> decode(String source) {
    final List<List<String>> records = <List<String>>[];
    List<String> record = <String>[];
    final StringBuffer field = StringBuffer();
    bool inQuotes = false;
    bool afterQuote = false;
    bool fieldStarted = false;
    int physicalLine = 1;
    int index = 0;
    final int length = source.length;

    void pushField() {
      record.add(field.toString());
      field.clear();
      afterQuote = false;
      fieldStarted = false;
    }

    void pushRecord() {
      records.add(record);
      record = <String>[];
    }

    void consumeNewline() {
      if (source.codeUnitAt(index) == 0x0D) {
        index++;
        if (index < length && source.codeUnitAt(index) == 0x0A) {
          index++;
        }
      } else {
        index++;
      }
      physicalLine++;
    }

    while (index < length) {
      final int code = source.codeUnitAt(index);

      if (inQuotes) {
        if (code == 0x22) {
          if (index + 1 < length && source.codeUnitAt(index + 1) == 0x22) {
            field.write('"');
            index += 2;
            continue;
          }
          inQuotes = false;
          afterQuote = true;
          index++;
          continue;
        }
        if (code == 0x0D || code == 0x0A) {
          final int start = index;
          consumeNewline();
          field.write(source.substring(start, index));
          continue;
        }
        field.writeCharCode(code);
        index++;
        continue;
      }

      if (afterQuote) {
        if (code == 0x2C) {
          pushField();
          index++;
          continue;
        }
        if (code == 0x0D || code == 0x0A) {
          pushField();
          pushRecord();
          consumeNewline();
          continue;
        }
        throw ProductPackageCsvFormatException('CSV 第 $physicalLine 行：引号转义不合法');
      }

      if (code == 0x22) {
        if (fieldStarted) {
          throw ProductPackageCsvFormatException(
            'CSV 第 $physicalLine 行：引号转义不合法',
          );
        }
        inQuotes = true;
        fieldStarted = true;
        index++;
        continue;
      }

      if (code == 0x2C) {
        pushField();
        index++;
        continue;
      }

      if (code == 0x0D || code == 0x0A) {
        if (record.isEmpty && field.isEmpty && !fieldStarted) {
          consumeNewline();
          continue;
        }
        pushField();
        pushRecord();
        consumeNewline();
        continue;
      }

      field.writeCharCode(code);
      fieldStarted = true;
      index++;
    }

    if (inQuotes) {
      throw ProductPackageCsvFormatException('CSV 第 $physicalLine 行：引号未闭合');
    }
    if (afterQuote || fieldStarted || field.isNotEmpty || record.isNotEmpty) {
      pushField();
      pushRecord();
    }
    return records;
  }

  /// 把记录列表编码为 RFC 4180 CSV 文本（CRLF 行结束）。
  static String encode(List<List<String>> records) {
    return records
        .map((List<String> record) => record.map(_encodeField).join(','))
        .join('\r\n');
  }

  static String _encodeField(String value) {
    final bool needsQuoting =
        value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuoting) {
      return value;
    }
    return '"${value.replaceAll('"', '""')}"';
  }
}
