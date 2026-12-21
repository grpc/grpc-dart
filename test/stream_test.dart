// Copyright (c) 2017, the gRPC project authors. Please see the AUTHORS file
// for details. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:async';

import 'package:checks/checks.dart';
import 'package:grpc/grpc.dart' hide GrpcHttpDecoder, GrpcHttpEncoder;
import 'package:grpc/src/shared/streams.dart';
import 'package:http2/transport.dart';
import 'package:test/scaffolding.dart';

void main() {
  group('GrpcHttpDecoder', () {
    late StreamController<StreamMessage> input;
    late Stream<GrpcMessage> output;

    setUp(() {
      input = StreamController();
      output = input.stream.transform(GrpcHttpDecoder(forResponse: false));
    });

    test('converts chunked data correctly', () async {
      final result = output.toList();
      input
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage([0, 0]))
        ..add(DataStreamMessage([0, 0, 10, 48, 49]))
        ..add(DataStreamMessage([50, 51, 52, 53]))
        ..add(DataStreamMessage([54, 55, 56, 57, 0, 0, 0]))
        ..add(
          DataStreamMessage([
            0,
            4,
            97,
            98,
            99,
            100,
            0,
            0,
            0,
            0,
            1,
            65,
            0,
            0,
            0,
            0,
          ]),
        )
        ..add(DataStreamMessage([4, 48, 49, 50, 51, 1, 0, 0, 1, 0]))
        ..add(DataStreamMessage(List.filled(256, 90)));
      input.close();
      final converted = await result;
      check(converted.length).equals(6);

      void verify(GrpcData message, List<int> expected) {
        check(message.data).deepEquals(expected);
      }

      check(converted[0]).isA<GrpcMetadata>();
      verify(converted[1] as GrpcData, [
        48,
        49,
        50,
        51,
        52,
        53,
        54,
        55,
        56,
        57,
      ]);
      verify(converted[2] as GrpcData, [97, 98, 99, 100]);
      verify(converted[3] as GrpcData, [65]);
      verify(converted[4] as GrpcData, [48, 49, 50, 51]);
      verify(converted[5] as GrpcData, List.filled(256, 90));
    });

    test(
      'throws error if input is closed while receiving data header',
      () async {
        final result = output.toList();
        input
          ..add(HeadersStreamMessage([]))
          ..add(DataStreamMessage([0, 0, 0]))
          ..close();
        await check(result).throws<GrpcError>(
          .it()
            ..has('code', (e) => e.code).equals(StatusCode.unavailable)
            ..has(
              'message',
              (e) => e.message,
            ).equals('Closed in non-idle state'),
        );
      },
    );

    test('throws error if input is closed while receiving data', () async {
      final result = output.toList();
      input
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage([0, 0, 0, 0, 2, 1]))
        ..close();
      await check(result).throws<GrpcError>(
        .it()
          ..has('code', (e) => e.code).equals(StatusCode.unavailable)
          ..has('message', (e) => e.message).equals('Closed in non-idle state'),
      );
    });

    test(
      'throws error if receiving metadata while reading data header',
      () async {
        final result = output.toList();
        input
          ..add(HeadersStreamMessage([]))
          ..add(DataStreamMessage([0, 0, 0, 0]))
          ..add(HeadersStreamMessage([]))
          ..close();
        await check(result).throws<GrpcError>(
          .it()
            ..has('code', (e) => e.code).equals(StatusCode.unimplemented)
            ..has(
              'message',
              (e) => e.message,
            ).equals('Received header while reading data'),
        );
      },
    );

    test('throws error if receiving metadata while reading data', () async {
      final result = output.toList();
      input
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage([0, 0, 0, 0, 2, 1]))
        ..add(HeadersStreamMessage([]))
        ..close();
      await check(result).throws<GrpcError>(
        .it()
          ..has('code', (e) => e.code).equals(StatusCode.unimplemented)
          ..has(
            'message',
            (e) => e.message,
          ).equals('Received header while reading data'),
      );
    });

    test('discards empty data frames, but not empty gRPC frames', () async {
      final result = output.toList();
      input
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage([]))
        ..add(DataStreamMessage([0, 0, 0, 0, 2, 0, 1]))
        ..add(DataStreamMessage([0, 0, 0, 0, 0]))
        ..close();
      final converted = await result;
      check(converted.length).equals(3);
      check(converted[0]).isA<GrpcMetadata>();
      check(converted[1]).isA<GrpcData>();
      var data = converted[1] as GrpcData;
      check(data.data.length).equals(2);
      check(converted[2]).isA<GrpcData>();
      data = converted[2] as GrpcData;
      check(data.data.length).equals(0);
    });
  });
}
