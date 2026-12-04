// Copyright (c) 2024, the gRPC project authors. Please see the AUTHORS file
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
import 'dart:typed_data';

import 'package:grpc/src/client/transport/web_streams.dart';
import 'package:grpc/src/shared/message.dart';
import 'package:grpc/src/shared/status.dart';
import 'package:test/test.dart';

void main() {
  test('decoding an empty repeated', () async {
    final data =
        await GrpcWebDecoder()
                .bind(
                  Stream.fromIterable([
                    Uint8List.fromList([0, 0, 0, 0, 0]).buffer,
                  ]),
                )
                .first
            as GrpcData;
    expect(data.data, []);
  });

  test('enforces maxReceiveMessageLength on data frames', () async {
    final ok =
        await GrpcWebDecoder(maxReceiveMessageLength: 4)
                .bind(
                  Stream.value(Uint8List.fromList(frame([1, 2, 3, 4])).buffer),
                )
                .first
            as GrpcData;
    expect(ok.data, [1, 2, 3, 4]);

    await expectLater(
      GrpcWebDecoder(maxReceiveMessageLength: 4)
          .bind(Stream.value(Uint8List.fromList(frame([1, 2, 3, 4, 5])).buffer))
          .toList(),
      throwsA(
        isA<GrpcError>()
            .having((e) => e.code, 'code', StatusCode.resourceExhausted)
            .having((e) => e.message, 'message', contains('5 vs. 4')),
      ),
    );
  });

  test('rejects huge length prefix without allocating payload', () async {
    await expectLater(
      GrpcWebDecoder(maxReceiveMessageLength: 1024)
          .bind(
            Stream.value(
              Uint8List.fromList([0, 0xFF, 0xFF, 0xFF, 0xFF]).buffer,
            ),
          )
          .toList(),
      throwsA(
        isA<GrpcError>()
            .having((e) => e.code, 'code', StatusCode.resourceExhausted)
            .having(
              (e) => e.message,
              'message',
              contains('4294967295 vs. 1024'),
            ),
      ),
    );
  });

  test('does not apply maxReceiveMessageLength to trailers frames', () async {
    final trailersPayload = 'grpc-status:0\r\ngrpc-message:ok'.codeUnits;
    final trailersFrame = Uint8List.fromList(frame(trailersPayload));
    trailersFrame[0] = 0x80;

    final message =
        await GrpcWebDecoder(
              maxReceiveMessageLength: 4,
            ).bind(Stream.value(trailersFrame.buffer)).single
            as GrpcMetadata;
    expect(message.metadata, {'grpc-status': '0', 'grpc-message': 'ok'});
  });
}
