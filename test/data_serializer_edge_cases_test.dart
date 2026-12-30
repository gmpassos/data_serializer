// No `dart:io` here: this suite also runs under `--platform chrome`. The
// file-backed cases live in `data_serializer_bytes_io_file_edge_cases_test.dart`,
// which is `@TestOn('vm')`.
import 'dart:typed_data';

import 'package:data_serializer/data_serializer.dart';
import 'package:test/test.dart';

/// A [Writable] that does not override [Writable.serializeBufferLength], so the
/// default is what sizes its buffer.
class _DefaultSizedWritable extends Writable {
  final List<int> bytes;

  _DefaultSizedWritable(this.bytes);

  @override
  int writeTo(BytesBuffer out) => out.writeAll(bytes);
}

void main() {
  group('BytesEmitter rejects data it cannot represent', () {
    test('at construction', () {
      expect(
        () => BytesEmitter(data: 'not bytes'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('String'),
          ),
        ),
      );
    });

    test('when added later', () {
      var emitter = BytesEmitter();
      expect(
        () => emitter.add(DateTime.utc(2020)),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('DateTime'),
          ),
        ),
      );
    });

    test('a null addition is a no-op', () {
      var emitter = BytesEmitter()..add(null);
      expect(emitter.length, equals(0));
      expect(emitter.output(), isEmpty);
    });

    test('the shapes it does accept', () {
      // The other side of the same guard, so the rejection above is not
      // mistaken for over-strictness.
      expect(BytesEmitter(data: 7).output(), equals([7]));
      expect(BytesEmitter(data: [1, 2]).output(), equals([1, 2]));
      expect(BytesEmitter(data: BytesEmitter(data: [3])).output(), equals([3]));
      expect(
        BytesEmitter(
          data: <BytesEmitter>[
            BytesEmitter(data: [4]),
            BytesEmitter(data: [5]),
          ],
        ).output(),
        equals([4, 5]),
      );
    });
  });

  group('BytesBufferError', () {
    test('reads usefully', () {
      // A diagnostic that is never exercised is what breaks when it is needed.
      var e = BytesBufferError('something went wrong');
      expect(e.message, equals('something went wrong'));
      expect(e.toString(), contains('BytesBuffer error'));
      expect(e.toString(), contains('something went wrong'));
    });

    test('an EOF is a BytesBufferError', () {
      var buffer = BytesBuffer.from(Uint8List.fromList([1]));
      buffer.seek(1);

      expect(() => buffer.readByte(), throwsA(isA<BytesBufferError>()));
    });
  });

  group('BytesUint8ListIO transfers default to what remains', () {
    test('readTo with no explicit length', () {
      var src = BytesBuffer.from(Uint8List.fromList([1, 2, 3, 4]));
      var dst = BytesBuffer();

      var moved = src.readTo(dst);

      expect(moved, equals(4));
      expect(dst.toBytes(), equals([1, 2, 3, 4]));
      expect(src.remaining, equals(0));
    });

    test('readTo from a partially consumed source', () {
      var src = BytesBuffer.from(Uint8List.fromList([1, 2, 3, 4]));
      src.readByte();

      var dst = BytesBuffer();
      expect(src.readTo(dst), equals(3));
      expect(dst.toBytes(), equals([2, 3, 4]));
    });

    test('writeFrom with no explicit length', () {
      var src = BytesBuffer.from(Uint8List.fromList([9, 8, 7]));
      var dst = BytesBuffer();

      expect(dst.writeFrom(src), equals(3));
      expect(dst.toBytes(), equals([9, 8, 7]));
    });

    test('the IO layer itself defaults the length', () {
      // `BytesBuffer` always resolves the length before delegating, so the
      // default inside `BytesUint8ListIO` is only reached by calling it
      // directly — which is a supported entry point.
      var src = BytesUint8ListIO.from(Uint8List.fromList([1, 2, 3]));
      var dst = BytesUint8ListIO(8)..ensureCapacity(3);

      expect(src.readTo(dst), equals(3));
      expect(dst.toBytes(0, 3), equals([1, 2, 3]));

      var src2 = BytesUint8ListIO.from(Uint8List.fromList([4, 5]));
      var dst2 = BytesUint8ListIO(8)..ensureCapacity(2);

      expect(dst2.writeFrom(src2), equals(2));
      expect(dst2.toBytes(0, 2), equals([4, 5]));
    });
  });

  group('ByteDataExtension length checks', () {
    ByteData sample() =>
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]).asByteData();

    test('a negative length is rejected', () {
      expect(
        () => sample().convertToUint8List(-1),
        throwsA(
          isA<RangeError>().having(
            (e) => e.toString(),
            'toString',
            contains('Negative length'),
          ),
        ),
      );
    });

    test('a length shorter than the buffer is rejected', () {
      // The buffer is 8 bytes, so asking for 4 would drop half of it.
      expect(() => sample().convertToUint8List(4), throwsRangeError);
    });

    test('the chunked message names the element size', () {
      expect(
        () => sample().convertToUint16List(1),
        throwsA(
          isA<RangeError>().having(
            (e) => e.toString(),
            'toString',
            contains('* 2'),
          ),
        ),
      );
    });

    test('an exact length converts', () {
      expect(sample().convertToUint8List(8), hasLength(8));
      expect(sample().convertToUint16List(4), hasLength(4));
      expect(sample().convertToUint32List(2), hasLength(2));
    });
  });

  group('DataSerializerPlatform shifts stay exact past 32 bits', () {
    // `<<` and `>>` are 32-bit operations where an `int` is a JavaScript
    // double, so the platform has to route around them. These cases are the
    // ones that were silently wrong: `shiftLeftInt(127, 28)` returned
    // `4026531840` instead of `34091302912`, any shift of 32 or more returned
    // `0`, and `shiftRightInt` truncated its operand before shifting.
    final platform = DataSerializerPlatform.instance;

    test('shiftLeftInt', () {
      // Bounded to results a JavaScript double still represents exactly.
      // Past that the platforms legitimately diverge — the VM wraps at 64 bits
      // while `BigInt.toInt()` saturates — and neither is what this guards.
      final maxExact = BigInt.from(9007199254740991);

      for (var n in [0, 1, 127, 255, 4294967295]) {
        for (var shift in [0, 1, 7, 14, 28, 31, 32, 35, 45]) {
          var expected = BigInt.from(n) << shift;
          if (expected > maxExact) continue;

          expect(
            platform.shiftLeftInt(n, shift),
            equals(expected.toInt()),
            reason: '$n << $shift',
          );
        }
      }
    });

    test('shiftLeftInt with a negative operand', () {
      for (var shift in [0, 7, 31, 32, 35]) {
        expect(
          platform.shiftLeftInt(-1, shift),
          equals((BigInt.from(-1) << shift).toInt()),
          reason: '-1 << $shift',
        );
      }
    });

    test('shiftRightInt', () {
      for (var n in [
        0,
        1,
        4294967295,
        4294967296,
        35184372088832,
        9007199254740991,
      ]) {
        for (var shift in [0, 1, 7, 14, 28, 32, 45]) {
          expect(
            platform.shiftRightInt(n, shift),
            equals((BigInt.from(n) >> shift).toInt()),
            reason: '$n >> $shift',
          );
        }
      }
    });

    test('shiftRightInt with a negative operand', () {
      for (var n in [-1, -1024, -4294967296]) {
        for (var shift in [0, 7, 32]) {
          expect(
            platform.shiftRightInt(n, shift),
            equals((BigInt.from(n) >> shift).toInt()),
            reason: '$n >> $shift',
          );
        }
      }
    });
  });

  group('DataSerializerPlatform 64-bit reads', () {
    final platform = DataSerializerPlatform.instance;

    test('getUint64 round trips what setUint64 wrote', () {
      var data = Uint8List(8).asByteData();

      // Distinct in every byte that matters, but still inside the range a
      // JavaScript double represents exactly — this suite also runs on Chrome.
      platform.setUint64(data, 0x0001020304050607);
      expect(platform.getUint64(data), equals(0x0001020304050607));

      platform.setUint64(data, 0, 0, Endian.little);
      expect(platform.getUint64(data, 0, Endian.little), equals(0));
    });

    test('getInt64 round trips a negative value', () {
      var data = Uint8List(8).asByteData();

      platform.setInt64(data, -42);
      expect(platform.getInt64(data), equals(-42));

      // 2^40 as a literal: `1 << 40` is `0` on the web, where a shift is a
      // 32-bit operation, and the test wouldn't check a large value there.
      platform.setInt64(data, 1099511627776);
      expect(platform.getInt64(data), equals(1099511627776));
    });
  });

  group('BytesBuffer.from copyBuffer', () {
    test('true: does not share the bytes', () {
      var bytes = Uint8List.fromList([1, 2, 3]);

      BytesBuffer.from(bytes, copyBuffer: true).writeByte(99);
      bytes.toBytesBuffer(copyBuffer: true).writeByte(99);

      expect(bytes, equals([1, 2, 3]));
    });

    test('false (default): shares the bytes', () {
      var bytes = Uint8List.fromList([1, 2, 3]);

      BytesBuffer.from(bytes).writeByte(99);

      expect(bytes, equals([99, 2, 3]));
    });
  });

  group('Uint8List.subView', () {
    test('of a view is relative to the view', () {
      var bytes = Uint8List.fromList([0, 1, 2, 3, 4, 5]);
      var view = bytes.subView(2, 3);
      expect(view, equals([2, 3, 4]));

      expect(view.subView(), equals([2, 3, 4]));
      expect(view.subView(1), equals([3, 4]));
      expect(view.subView(1, 1), equals([3]));
      expect(view.subViewTail(2), equals([3, 4]));

      // It's a view, not a copy:
      view.subView(1)[0] = 99;
      expect(bytes, equals([0, 1, 2, 99, 4, 5]));
    });
  });

  group('BigInt.toHexUnsigned of a negative number', () {
    test('is the two\'s complement for more than one byte', () {
      const expected = {
        -1: 'FF',
        -255: '01',
        -256: 'FF00',
        -257: 'FEFF',
        -258: 'FEFE',
        -65535: '0001',
        -65536: 'FF0000',
        -65537: 'FEFFFF',
      };

      expected.forEach((n, hex) {
        expect(BigInt.from(n).toHexUnsigned(), equals(hex), reason: '$n');
      });
    });

    test('toHex32/toHex64 match the ones of int', () {
      for (var n in [-1, -128, -256, -257, -65537, -16909060, -2147483648]) {
        expect(BigInt.from(n).toHex32(), equals(n.toHex32()), reason: '$n');
        expect(BigInt.from(n).toHex64(), equals(n.toHex64()), reason: '$n');
      }
    });
  });

  group('BitsBuffer', () {
    test('writeBytes returns the bytes written, aligned or not', () {
      var bits = BitsBuffer();
      expect(bits.writeBytes([1, 2, 3]), equals(3));
      expect(bits.writeBytes([]), equals(0));

      bits.writeBit(true);
      expect(bits.writeBytes([0xFF, 0x00]), equals(2));
      bits.writePadding();

      expect(bits.toBytes(), equals([1, 2, 3, 0xFF, 0x80, 0x40]));

      bits.seek(0);
      expect(List.generate(3, (_) => bits.readByte()), equals([1, 2, 3]));
      expect(bits.readBit(), equals(1));
      expect(bits.readByte(), equals(0xFF));
      expect(bits.readByte(), equals(0x00));
      expect(bits.isAtPadding(), isTrue);
      expect(bits.remaining, equals(0));
    });

    test('isAtPadding defaults to the last byte', () {
      var bits = BitsBuffer();
      bits.writeBit(true);
      bits.writeBit(false);
      bits.writePadding();

      bits.seek(0);
      // Called with no argument, so the default padding position applies.
      // It's at the last byte, but there are data bits before the padding:
      expect(bits.isAtPadding(), isFalse);
      expect(bits.position, equals(0));

      expect(bits.readBits(2), equals(2));
      expect(bits.isAtPadding(), isTrue);
    });

    test('toString reports the unflushed state', () {
      var bits = BitsBuffer();
      expect(bits.toString(), contains('unflushedBits'));

      bits.writeBit(true);
      expect(bits.toString(), contains('unflushedBitsLength'));
    });
  });

  group('Writable', () {
    test('uses a default buffer size when none is declared', () {
      var writable = _DefaultSizedWritable([1, 2, 3]);

      expect(writable.serializeBufferLength, equals(512));
      expect(Writable.doSerialize(writable), equals([1, 2, 3]));
    });
  });
}
