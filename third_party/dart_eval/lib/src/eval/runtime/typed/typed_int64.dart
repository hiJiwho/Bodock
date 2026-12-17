import 'dart:typed_data';

/// True when compiled to JavaScript (dart2js / DDC), where `ByteData.getInt64`,
/// `ByteData.setInt64`, and `Int64List` throw [UnsupportedError].
const bool _kIsJs = identical(0, 0.0);

const int _kTwo32 = 0x100000000;

/// Reads a signed 64-bit little-endian integer from [data] at [offset].
///
/// Uses native [ByteData.getInt64] on VM/AOT and reconstructs from two 32-bit
/// reads (`getUint32` + `getInt32`) on JavaScript (exact for all signed 53-bit
/// JS safe integers and 32-bit unsigned values such as ARGB colors).
int readInt64LE(ByteData data, int offset) {
  if (!_kIsJs) {
    return data.getInt64(offset, Endian.little);
  }
  return readInt64LEWebCompat(data, offset);
}

/// Web-safe implementation exposed for direct unit testing on VM as well.
int readInt64LEWebCompat(ByteData data, int offset) {
  final lo = data.getUint32(offset, Endian.little);
  final hi = data.getInt32(offset + 4, Endian.little);
  return hi * _kTwo32 + lo;
}

/// Writes a signed 64-bit little-endian integer [value] into [data] at [offset].
void writeInt64LE(ByteData data, int offset, int value) {
  if (!_kIsJs) {
    data.setInt64(offset, value, Endian.little);
    return;
  }
  writeInt64LEWebCompat(data, offset, value);
}

/// Web-safe implementation exposed for direct unit testing on VM as well.
void writeInt64LEWebCompat(ByteData data, int offset, int value) {
  final rem = value.remainder(_kTwo32);
  final lo = rem < 0 ? rem + _kTwo32 : rem;
  final hi = ((value - lo) / _kTwo32).round();
  data.setUint32(offset, lo, Endian.little);
  data.setInt32(offset + 4, hi, Endian.little);
}

/// Allocates a fixed-length zero-initialized 64-bit integer buffer.
List<int> allocateInt64Spills(int length) {
  if (!_kIsJs) {
    return Int64List(length);
  }
  return List<int>.filled(length, 0);
}

/// Allocates an unmodifiable integer constant pool.
List<int> freezeInt64Pool(List<int> values) {
  if (!_kIsJs) {
    return Int64List.fromList(values).asUnmodifiableView();
  }
  return List<int>.unmodifiable(values);
}
