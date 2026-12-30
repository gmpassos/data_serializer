import 'package:data_serializer/data_serializer.dart';
import 'package:test/test.dart';

void main() {
  group('BytesEmitter with a description', () {
    test('writeAll accepts any Iterable', () {
      var emitter = BytesEmitter()
        ..writeAll(
          [1, 2].map((n) => [n, n]),
          description: 'pairs',
        )
        ..writeAll({
          [3],
        }, description: 'set');

      expect(emitter.output(), equals([1, 1, 2, 2, 3]));
    });

    test('writeAllBytes accepts any Iterable', () {
      var emitter = BytesEmitter()
        ..writeAllBytes(
          [1, 2].map((n) => BytesEmitter(data: [n])),
          description: 'mapped',
        );

      expect(emitter.output(), equals([1, 2]));
    });
  });
}
