import 'package:data_serializer/data_serializer.dart';
import 'package:test/test.dart';

void main() {
  group('BytesEmitter with a description', () {
    test('writeAll accepts any Iterable', () {
      var emitter = BytesEmitter()
        ..writeAll([1, 2].map((n) => [n, n]), description: 'pairs')
        ..writeAll({
          [3],
        }, description: 'set');

      expect(emitter.length, equals(5));
      expect(emitter.output(), equals([1, 1, 2, 2, 3]));
      expect(
        emitter.toString(),
        equals(
          '  ## pairs:\n'
          '  [1 1 2 2]\n'
          '  ## set:\n'
          '  [3]\n',
        ),
      );
    });

    test('writeAllBytes accepts any Iterable', () {
      var emitter = BytesEmitter()
        ..writeAllBytes(
          [1, 2].map((n) => BytesEmitter(data: [n])),
          description: 'mapped',
        )
        ..writeAllBytes({
          BytesEmitter(data: [3]),
        }, description: 'set');

      expect(emitter.length, equals(3));
      expect(emitter.output(), equals([1, 2, 3]));
    });

    test('a lazy Iterable is evaluated only once', () {
      // Evaluating it again could produce different bytes, or fail.
      var evaluated = 0;

      var emitter = BytesEmitter()
        ..writeAll(
          [1, 2, 3].map((n) {
            ++evaluated;
            return [n];
          }),
          description: 'chunks',
        );
      expect(evaluated, equals(3));

      emitter.writeAllBytes(
        [4, 5].map((n) {
          ++evaluated;
          return BytesEmitter(data: [n]);
        }),
        description: 'emitters',
      );
      expect(evaluated, equals(5));

      expect(emitter.output(), equals([1, 2, 3, 4, 5]));
      expect(evaluated, equals(5));
    });

    test('the written bytes are independent of the source chunks', () {
      var chunk = [1, 2].toUint8List();
      var emitter = BytesEmitter()..writeAll([chunk], description: 'chunk');

      chunk[0] = 99;

      expect(emitter.output(), equals([1, 2]));
    });

    test('no bytes to write', () {
      for (var chunks in <Iterable<List<int>>>[
        [],
        [[], []],
        <List<int>>[].map((e) => e),
      ]) {
        var emitter = BytesEmitter()..writeAll(chunks, description: 'none');

        expect(emitter.length, equals(0));
        expect(emitter.output(), isEmpty);
        // The description is still shown, and without an empty `[]`:
        expect(emitter.toString(), equals('  ## none:\n'));
      }
    });

    test('values are truncated to a byte, as without a description', () {
      const chunks = [
        [256, 257],
        [-1, 511],
      ];

      var described = BytesEmitter()..writeAll(chunks, description: 'd');
      var plain = BytesEmitter()..writeAll(chunks);

      expect(described.output(), equals([0, 1, 255, 255]));
      expect(described.output(), equals(plain.output()));
    });

    test('many chunks', () {
      var chunks = List.generate(1000, (i) => List.filled(i % 7, i & 0xFF));
      var expected = chunks.expand((e) => e).toList();

      var emitter = BytesEmitter()..writeAll(chunks, description: 'chunks');

      expect(emitter.length, equals(expected.length));
      expect(emitter.output(), equals(expected));
    });
  });

  group('BytesEmitter constructor', () {
    test('accepts any Iterable of chunks', () {
      expect(
        BytesEmitter(data: [1, 2].map((n) => [n, n])).output(),
        equals([1, 1, 2, 2]),
      );
      expect(
        BytesEmitter(
          data: {
            [3],
            [4],
          },
        ).output(),
        equals([3, 4]),
      );
    });

    test('accepts any Iterable of BytesEmitter', () {
      expect(
        BytesEmitter(data: [1, 2].map((n) => BytesEmitter(data: [n]))).output(),
        equals([1, 2]),
      );
    });

    test('still rejects an Iterable of another type', () {
      expect(() => BytesEmitter(data: ['a', 'b']), throwsStateError);
      expect(
        () => BytesEmitter(data: [1, 2].map((n) => '$n')),
        throwsStateError,
      );
    });
  });

  group('BytesEmitter Leb128 blocks', () {
    test('the bytes do not depend on the description', () {
      const chunks = [
        [1, 2],
        [3],
      ];
      var emitters = [
        BytesEmitter(data: [4, 5]),
        BytesEmitter(data: 6),
      ];

      for (var description in [null, 'block']) {
        var emitter = BytesEmitter()
          ..writeLeb128Block(chunks, description: description)
          ..writeBytesLeb128Block(emitters, description: description);

        expect(
          emitter.output(),
          equals([3, 1, 2, 3, 3, 4, 5, 6]),
          reason: 'description: $description',
        );
      }
    });

    test('a block larger than 127 bytes has a multi-byte length', () {
      var emitter = BytesEmitter()
        ..writeLeb128Block([List.filled(200, 7)], description: 'large');

      var buffer = emitter.output().toBytesBuffer();
      expect(buffer.length, equals(2 + 200));
      expect(buffer.readLeb128Block(), equals(List.filled(200, 7)));
      expect(buffer.remaining, equals(0));
    });
  });
}
