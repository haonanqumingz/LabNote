import 'dart:io';
import 'dart:typed_data';

// Read only JPEG metadata. Never fall back to the file's copy or edit time.
Future<DateTime?> photoTime(File file) async {
  if (!RegExp(r'\.jpe?g$', caseSensitive: false).hasMatch(file.path)) {
    return null;
  }
  try {
    final input = await file.open();
    try {
      return jpegOriginalTime(await input.read(256 * 1024));
    } finally {
      await input.close();
    }
  } on FileSystemException {
    return null;
  }
}

DateTime? jpegOriginalTime(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) return null;
  int pos = 2;
  while (pos < bytes.length && bytes[pos] == 0xff) {
    while (pos < bytes.length && bytes[pos] == 0xff) {
      pos++;
    }
    if (pos + 3 > bytes.length) break;
    final marker = bytes[pos++];
    if (marker == 0xda || marker == 0xd9) break;
    final size = (bytes[pos] << 8) | bytes[pos + 1];
    if (size < 2 || pos + size > bytes.length) break;
    if (marker == 0xe1 &&
        size >= 16 &&
        String.fromCharCodes(bytes, pos + 2, pos + 8) == 'Exif\u0000\u0000') {
      // TIFF offsets are relative to this APP1 segment, never the whole file.
      return _readExif(ByteData.sublistView(bytes, pos + 8, pos + size));
    }
    pos += size;
  }
  return null;
}

DateTime? _readExif(ByteData data) {
  final endian = switch (data.getUint16(0)) {
    0x4949 => Endian.little,
    0x4d4d => Endian.big,
    _ => null,
  };
  if (endian == null) return null;
  int short(int offset) => data.getUint16(offset, endian);
  int word(int offset) => data.getUint32(offset, endian);
  if (short(2) != 42) return null;

  int? tag(int directory, int id) {
    if (directory < 8 || directory + 2 > data.lengthInBytes) return null;
    final end = directory + 2 + short(directory) * 12;
    if (end > data.lengthInBytes) return null;
    for (var i = directory + 2; i < end; i += 12) {
      if (short(i) == id) return i;
    }
    return null;
  }

  final pointer = tag(word(4), 0x8769);
  if (pointer == null || short(pointer + 2) != 4 || word(pointer + 4) != 1) {
    return null;
  }
  final directory = word(pointer + 8);
  String? ascii(int field, int count) {
    if (short(field + 2) != 2 || word(field + 4) != count) return null;
    final start = word(field + 8);
    if (start < 8 ||
        start + count > data.lengthInBytes ||
        data.getUint8(start + count - 1) != 0)
      return null;
    return String.fromCharCodes(
      Uint8List.sublistView(data, start, start + count - 1),
    );
  }

  final original = tag(directory, 0x9003);
  if (original == null) return null;
  final time = ascii(original, 20);
  if (time == null ||
      !RegExp(r'^\d{4}:\d\d:\d\d \d\d:\d\d:\d\d$').hasMatch(time))
    return null;
  final parts = time.split(RegExp('[: ]')).map(int.parse).toList();
  final [year, month, day, hour, minute, second] = parts;
  if (year < 1900 || hour > 23 || minute > 59 || second > 59) return null;
  final utc = DateTime.utc(year, month, day, hour, minute, second);
  if (utc.year != year || utc.month != month || utc.day != day) return null;
  final offset = tag(directory, 0x9011);
  if (offset == null) {
    final local = DateTime(year, month, day, hour, minute, second);
    return local.hour == hour && local.minute == minute ? local : null;
  }
  final zone = ascii(offset, 7);
  if (zone == null || !RegExp(r'^[+-]\d\d:[0-5]\d$').hasMatch(zone))
    return null;
  final minutes =
      int.parse(zone.substring(1, 3)) * 60 + int.parse(zone.substring(4));
  if (minutes > 14 * 60) return null;
  return utc
      .subtract(Duration(minutes: zone[0] == '-' ? -minutes : minutes))
      .toLocal();
}
