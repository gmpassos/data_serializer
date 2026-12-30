import "dart:convert";
import 'dart:typed_data';

import 'package:data_serializer/data_serializer.dart';

final DataSerializerPlatform _platform = DataSerializerPlatform.instance;

/// Optimized buffer of [Uint8List].
class BytesBuffer {
  final BytesIO bytesIO;

  IntCodec get _bytesData => bytesIO.bytesData;

  BytesBuffer.fromIO(this.bytesIO);

  BytesBuffer([int initialCapacity = 32])
    : bytesIO = BytesUint8ListIO(initialCapacity);

  BytesBuffer.from(
    Uint8List bytes, {
    int offset = 0,
    int? length,
    int? bufferLength,
    bool copyBuffer = false,
  }) : bytesIO = BytesUint8ListIO.from(
         bytes,
         offset: offset,
         length: length,
         bufferLength: bufferLength,
         copyBuffer: copyBuffer,
       );

  /// Returns the size of the internal bytes buffer ([Uint8List]).
  int get capacity => bytesIO.capacity;

  /// The length of bytes in this buffer.
  int get length => bytesIO.length;

  /// Returns `true` if `this` instance is empty.
  bool get isEmpty => bytesIO.isEmpty;

  /// Returns `true` if `this` instance is NOT empty.
  bool get isNotEmpty => bytesIO.isNotEmpty;

  /// The current read/write cursor position in the bytes buffer.
  int get position => bytesIO.position;

  /// The remaining bytes to read from [position] to the end of the buffer.
  int get remaining => bytesIO.remaining;

  /// Changes the read/write cursor [position].
  int seek(int position) => bytesIO.seek(position);

  /// Flushes [bytesIO] data.
  void flush() => bytesIO.flush();

  /// Returns `true` if [bytesIO] is closed.
  /// - See [close].
  bool get isClosed => bytesIO.isClosed;

  /// Closes [bytesIO].
  void close() => bytesIO.close();

  /// Writes 1 byte. Increments [position] by 1.
  int writeByte(int b) => bytesIO.writeByte(b);

  /// Reads 1 byte. Increments [position] by 1.
  int readByte() => bytesIO.readByte();

  /// Writes 1 boolean byte. Increments [position] by 1.
  int writeBoolean(bool b) => writeByte(b ? 1 : 0);

  /// Reads 1 boolean byte. Increments [position] by 1.
  bool readBoolean() => readByte() != 0;

  /// Writes an enum [e] index. Increments [position] by 1.
  ///
  /// - It won't allow `enum`s with more than 255 values.
  int writeEnum<E extends Enum>(E e) {
    var index = e.index;
    if (index > 255) {
      throw StateError("Can't write an enum of index > 255: $index");
    }
    writeByte(index);
    return 1;
  }

  /// Reads an enum index, and returns a value from [enumValues].
  /// Increments [position] by 1.
  E readEnum<E extends Enum>(List<E> enumValues) {
    var idx = readByte();
    return enumValues[idx];
  }

  /// Writes a nullable object to the buffer using the provided [writer].
  ///
  /// A leading boolean flag is written first:
  /// - `false` when [object] is `null`
  /// - `true` when [object] is non-null, followed by the serialized object data
  ///
  /// Returns `true` if a non-null object was written, otherwise `false`.
  ///
  /// Example:
  /// ```dart
  /// buffer.writeNullable<String>('abc', (b, s) => b.writeLeb128String(s));
  /// ```
  bool writeNullable<O extends Object>(
    O? object,
    void Function(BytesBuffer, O) writer,
  ) {
    if (object == null) {
      writeBoolean(false);
      return false;
    }

    writeBoolean(true);
    writer(this, object);
    return true;
  }

  /// Reads a nullable object previously written by [writeNullable].
  ///
  /// This first reads the leading presence boolean:
  /// - `false` returns `null`
  /// - `true` invokes [reader] to deserialize and return the object
  ///
  /// Example:
  /// ```dart
  /// var value = buffer.readNullable<String>((b) => b.readLeb128String());
  /// ```
  O? readNullable<O extends Object>(O Function(BytesBuffer) reader) {
    var b = readBoolean();
    if (!b) return null;

    return reader(this);
  }

  /// Matches each UTF-16 code unit that `LATIN-1` can't represent.
  static final _regexpNonLatin1 = RegExp(r'[^\x00-\xFF]');

  /// Encodes [j] as a JSON string and writes it using [writeLeb128String].
  ///
  /// Returns the number of bytes of the encoded JSON, not including its length
  /// prefix.
  ///
  /// Supported values are those accepted by `dart:convert` JSON encoding,
  /// such as [Map], [List], [String], [num], [bool], and `null`.
  int writeJSON(Object? j) {
    // [writeLeb128String] uses `LATIN-1`, which throws for any other character.
    // In JSON those can only be inside a string, where `\uXXXX` is equivalent.
    // This keeps the format unchanged, readable by any version of [readJSON].
    var jsonEncoded = json.encode(j).replaceAllMapped(_regexpNonLatin1, (m) {
      var codeUnit = m[0]!.codeUnitAt(0);
      return '\\u${codeUnit.toRadixString(16).padLeft(4, '0')}';
    });
    return writeLeb128String(jsonEncoded);
  }

  /// Reads a JSON string written by [writeJSON] and decodes it.
  ///
  /// The returned value is dynamic and may be:
  /// - `Map<String, dynamic>`
  /// - `List<dynamic>`
  /// - `String`
  /// - `num`
  /// - `bool`
  /// - `null`
  dynamic readJSON() {
    var jsonEncoded = readLeb128String();
    return json.decode(jsonEncoded);
  }

  /// Writes all the `int` at [list] as bytes.
  int writeAll(List<int> list) => bytesIO.writeAll(list);

  /// Writes the `int` at [list] as bytes, respecting [offset] and [length] parameters.
  int write(List<int> list, [int offset = 0, int? length]) =>
      bytesIO.write(list, offset, length);

  /// Writes all the [bytes] into this buffer.
  int writeAllBytes(Uint8List bytes) => bytesIO.writeAllBytes(bytes);

  /// Writes the [bytes] into this buffer, respecting [offset] and [length] parameters.
  int writeBytes(Uint8List bs, [int offset = 0, int? length]) =>
      bytesIO.writeBytes(bs, offset, length);

  /// Reads an [Uint8List] of [length].
  Uint8List readBytes(int length) => bytesIO.readBytes(length);

  /// Reads the remaining bytes.
  /// See [remaining] and [readBytes].
  Uint8List readRemainingBytes() => readBytes(remaining);

  /// Writes a blocks of data using a 32-bit integer as length prefix.
  int writeBlock32(Uint8List bs, [int offset = 0, int? length]) {
    length ??= bs.length - offset;

    final pos = position;
    bytesIO.ensureCapacity(pos + 4 + length);

    var sz = writeUint32(length);
    writeBytes(bs, offset, length);

    return sz + length;
  }

  /// Reads a blocks of data that uses a 32-bit integer as length prefix.
  Uint8List readBlock32() {
    bytesIO.checkCanRead(4);
    var sz = _bytesData.getUint32(position, Endian.big);
    bytesIO.incrementPosition(4);
    return readBytes(sz);
  }

  /// Writes a blocks of data using a 16-bit integer as length prefix.
  int writeBlock16(Uint8List bs, [int offset = 0, int? length]) {
    length ??= bs.length - offset;

    final pos = position;
    bytesIO.ensureCapacity(pos + 2 + length);

    var sz = writeUint16(length);
    bytesIO.writeBytes(bs, offset, length);

    return sz + length;
  }

  /// Reads a blocks of data that uses a 16-bit integer as length prefix.
  Uint8List readBlock16() {
    bytesIO.checkCanRead(2);
    var sz = _bytesData.getUint16(position, Endian.big);
    bytesIO.incrementPosition(2);
    return readBytes(sz);
  }

  /// Writes a lists of bytes blocks. Uses [writeBlock32].
  int writeBlocks(Iterable<Uint8List> blocks) {
    var blocksSz = blocks.isEmpty
        ? 0
        : blocks
              .map((e) => e.length)
              .reduce((value, element) => value + 4 + element);

    final writeSz = 4 + 4 + blocksSz;
    bytesIO.ensureCapacity(bytesIO.position + writeSz);

    writeInt32(blocks.length);
    var sz = 4;

    for (var block in blocks) {
      sz += writeBlock32(block);
    }

    return sz;
  }

  /// Reads a lists of bytes blocks. Uses [readBlock32].
  List<Uint8List> readBlocks() {
    var sz = readInt32();
    var blocks = List.generate(sz, (i) => readBlock32());
    return blocks;
  }

  /// Writes a [list] of [Writable].
  /// - If [leb128] is `true` will use [writeLeb128UnsignedInt] to write the size of the [list].
  int writeWritables(Iterable<Writable> list, {bool leb128 = false}) {
    var length = list.length;

    bytesIO.ensureCapacity(position + 4 + (length * 8));

    int sz;
    if (leb128) {
      sz = writeLeb128UnsignedInt(length);
    } else {
      sz = writeUint32(length);
    }

    for (var e in list) {
      sz += e.writeTo(this);
    }

    return sz;
  }

  /// Reads a list of [Writable] using the [reader] function to instantiate the [W] elements.
  /// - If [leb128] is `true` will use [readLeb128UnsignedInt] to read the size of the list.
  List<W> readWritables<W extends Writable>(
    W Function(BytesBuffer input) reader, {
    bool leb128 = false,
  }) {
    int sz;
    if (leb128) {
      sz = readLeb128UnsignedInt();
    } else {
      sz = readInt32();
    }

    var list = List.generate(sz, (i) => reader(this));
    return list;
  }

  /// Writes a [writable]. See [Writable].
  int writeWritable(Writable writable) => writable.writeTo(this);

  /// Reads a [Writable] using the [reader] function to instantiate the [W] instance.
  W readWritable<W extends Writable>(W Function(BytesBuffer input) reader) =>
      reader(this);

  /// Writes a [String] using `UTF-8` encoding.
  int writeString(String s) {
    var bs = s.encodeUTF8Bytes();
    var length = bs.length;
    writeInt32(length);
    writeAll(bs);
    return 4 + length;
  }

  /// Reads a [String] using `UTF-8` decoding.
  String readString() {
    var bs = readBlock32();
    var s = utf8.decode(bs);
    return s;
  }

  /// Writes an [Int16].
  int writeInt16(int n, [Endian endian = Endian.big]) {
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + 2);
    _bytesData.setInt16(pos, n, endian);
    bytesIO.incrementPosition(2);
    return 2;
  }

  /// Reads an [Int16].
  int readInt16([Endian endian = Endian.big]) {
    bytesIO.checkCanRead(2);
    final pos = bytesIO.position;
    var n = _bytesData.getInt16(pos, endian);
    bytesIO.incrementPosition(2);
    return n;
  }

  /// Writes an [Uint16].
  int writeUint16(int n, [Endian endian = Endian.big]) {
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + 2);
    _bytesData.setUint16(pos, n, endian);
    bytesIO.incrementPosition(2);
    return 2;
  }

  /// Reads an [Uint16].
  int readUint16([Endian endian = Endian.big]) {
    bytesIO.checkCanRead(2);
    final pos = bytesIO.position;
    var n = _bytesData.getUint16(pos, endian);
    bytesIO.incrementPosition(2);
    return n;
  }

  /// Writes an [Int32].
  int writeInt32(int n, [Endian endian = Endian.big]) {
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + 4);
    _bytesData.setInt32(pos, n, endian);
    bytesIO.incrementPosition(4);
    return 4;
  }

  /// Reads an [Int32].
  int readInt32([Endian endian = Endian.big]) {
    bytesIO.checkCanRead(4);
    final pos = bytesIO.position;
    var n = _bytesData.getInt32(pos, endian);
    bytesIO.incrementPosition(4);
    return n;
  }

  /// Writes an [Uint32].
  int writeUint32(int n, [Endian endian = Endian.big]) {
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + 4);
    _bytesData.setUint32(pos, n, endian);
    bytesIO.incrementPosition(4);
    return 4;
  }

  /// Reads an [Uint32].
  int readUint32([Endian endian = Endian.big]) {
    bytesIO.checkCanRead(4);
    final pos = bytesIO.position;
    var n = _bytesData.getUint32(pos, endian);
    bytesIO.incrementPosition(4);
    return n;
  }

  /// Writes an [Int64].
  int writeInt64(int n, [Endian endian = Endian.big]) {
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + 8);
    _platform.setDataTypeHandlerInt64(_bytesData, n, pos);
    bytesIO.incrementPosition(8);
    return 8;
  }

  /// Reads an [Int64].
  int readInt64([Endian endian = Endian.big]) {
    bytesIO.checkCanRead(8);
    final pos = bytesIO.position;
    var n = _platform.getDataTypeHandlerInt64(_bytesData, pos);
    bytesIO.incrementPosition(8);
    return n;
  }

  /// Writes an [Uint64].
  int writeUint64(int n, [Endian endian = Endian.big]) {
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + 8);
    _platform.setDataTypeHandlerUint64(_bytesData, n, pos);
    bytesIO.incrementPosition(8);
    return 8;
  }

  /// Reads an [Uint64].
  int readUint64([Endian endian = Endian.big]) {
    bytesIO.checkCanRead(8);
    final pos = bytesIO.position;
    var n = _platform.getDataTypeHandlerUint64(_bytesData, pos);
    bytesIO.incrementPosition(8);
    return n;
  }

  /// Writes a [BigInt]. See [BigIntExtension.toBytes] for encoding description.
  int writeBigInt(BigInt n) {
    return n.writeTo(this);
  }

  /// Reads a [BigInt]. See [BigIntExtension.toBytes] for encoding description.
  BigInt readBigInt() {
    bytesIO.checkCanRead(5);

    try {
      final pos0 = bytesIO.position;

      final b0 = readByte();
      if (b0 == 0) {
        var n = readInt32();
        var bigInt = BigInt.from(n);
        return bigInt;
      } else {
        seek(pos0);
        var sz = -readInt32();
        var bs = readBytes(sz);
        var s = latin1.decode(bs);
        var bigInt = BigInt.parse(s);
        return bigInt;
      }
    } catch (_) {
      throw BytesBufferEOF();
    }
  }

  /// Writes a [double] 64 bits.
  int writeFloat64(double n) {
    var byteData = ByteData(8);
    return _writeFloat64(n, byteData);
  }

  /// Writes all [ns] as [double] 64 bits.
  int writeAllFloat64(List<double> ns) {
    final length = ns.length;
    var byteData = ByteData(8);
    var sz = 0;
    for (var i = 0; i < length; ++i) {
      sz += _writeFloat64(ns[i], byteData);
    }
    return sz;
  }

  int _writeFloat64(double n, ByteData byteData) {
    byteData.setFloat64(0, n);
    var bs = byteData.buffer.asUint8List();
    return writeBytes(bs, 0, 8);
  }

  /// Reads a [double] 64 bits.
  double readFloat64() {
    var bs = readBytes(8);
    var byteData = ByteData.sublistView(bs);
    return byteData.getFloat64(0);
  }

  /// Reads a List of 64-bit [double] values with a specified [length].
  List<double> readAllFloat64(int length) {
    var bs = readBytes(length * 8);
    var byteData = ByteData.sublistView(bs);
    return List.generate(length, (i) => byteData.getFloat64(i * 8));
  }

  /// Writes a [double] 32 bits.
  int writeFloat32(double n) {
    var byteData = ByteData(4);
    return _writeFloat32(n, byteData);
  }

  /// Writes all [ns] as [double] 32 bits.
  int writeAllFloat32(List<double> ns) {
    final length = ns.length;
    var byteData = ByteData(4);
    var sz = 0;
    for (var i = 0; i < length; ++i) {
      sz += _writeFloat32(ns[i], byteData);
    }
    return sz;
  }

  int _writeFloat32(double n, ByteData byteData) {
    byteData.setFloat32(0, n);
    var bs = byteData.buffer.asUint8List();
    return writeBytes(bs, 0, 4);
  }

  /// Reads a [double] 32 bits.
  double readFloat32() {
    var bs = readBytes(4);
    var byteData = ByteData.sublistView(bs);
    return byteData.getFloat32(0);
  }

  /// Reads a List of 32-bit [double] values with a specified [length].
  List<double> readAllFloat32(int length) {
    var bs = readBytes(length * 4);
    var byteData = ByteData.sublistView(bs);
    return List.generate(length, (i) => byteData.getFloat32(i * 4));
  }

  /// Writes a [DateTime].
  int writeDateTime(DateTime dateTime) => dateTime.writeTo(this);

  /// Reads a [DateTime].
  DateTime readDateTime() {
    var t = readInt64();
    return DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
  }

  /// Reads [length] bytes into [dst].
  int readTo(BytesBuffer dst, [int? length]) {
    length ??= remaining;
    final bytesIO2 = dst.bytesIO;
    final pos = bytesIO2.position;
    bytesIO2.ensureCapacity(pos + length);
    return bytesIO.readTo(bytesIO2, length);
  }

  /// Writes [length] bytes from [src].
  int writeFrom(BytesBuffer src, [int? length]) {
    length ??= src.remaining;
    final pos = bytesIO.position;
    bytesIO.ensureCapacity(pos + length);
    return bytesIO.writeFrom(src.bytesIO, length);
  }

  /// Sets the [length] of this buffer. Increases internal bytes buffer [capacity] if needed.
  void setLength(int length) => bytesIO.setLength(length);

  /// Resets this buffer. Sets the [length] and [position] to `0`.
  void reset() => bytesIO.reset();

  /// Compact the internal bytes [capacity] to [length].
  bool compact() => bytesIO.compact();

  /// Returns `this` instance as a [Uint8List]. Returns the internal `bytes`
  /// buffer if the [length] and [capacity] is the same, otherwise creates a
  /// copy with the exact [length].
  Uint8List asUint8List([int offset = 0, int? length]) =>
      bytesIO.asUint8List(offset, length);

  /// Returns a copy of the internal bytes ([Uint8List]) of `this` instance.
  Uint8List toBytes([int offset = 0, int? length]) =>
      bytesIO.toBytes(offset, length);

  /// Calls the function [output] with the internal bytes of this instance.
  R bytesTo<R>(
    R Function(Uint8List bytes, int offset, int length) output, [
    int offset = 0,
    int? length,
  ]) => bytesIO.bytesTo(output, offset, length);

  /// Returns the index of [byte] inf [offset] and [length] range.
  int indexOf(int byte, [int offset = 0, int? length]) =>
      bytesIO.indexOf(byte, offset, length);

  @override
  String toString() {
    return 'BytesBuffer@$bytesIO';
  }
}
