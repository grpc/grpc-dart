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
import 'dart:convert';
import 'dart:io' show HttpStatus;

import 'package:checks/checks.dart';
import 'package:grpc/grpc.dart';
import 'package:grpc/protos.dart' show BadRequest;
import 'package:grpc/src/client/http2_connection.dart';
import 'package:grpc/src/generated/google/rpc/status.pb.dart';
import 'package:grpc/src/shared/status.dart';
import 'package:http2/transport.dart';
import 'package:mockito/mockito.dart';
import 'package:protobuf/protobuf.dart';
import 'package:test/scaffolding.dart';

import '../src/client_utils.dart';
import '../src/utils.dart';

void main() {
  const dummyValue = 0;

  late ClientHarness harness;

  setUp(() {
    harness = ClientHarness()..setUp();
  });

  tearDown(() {
    harness.tearDown();
  });

  test('Unary calls work on the client', () async {
    const requestValue = 17;
    const responseValue = 19;

    void handleRequest(StreamMessage message) {
      final data = validateDataMessage(message);
      check(mockDecode(data.data)).equals(requestValue);

      harness
        ..sendResponseHeader()
        ..sendResponseValue(responseValue)
        ..sendResponseTrailer();
    }

    await harness.runTest(
      clientCall: harness.client.unary(requestValue),
      expectedResult: responseValue,
      expectedPath: '/Test/Unary',
      serverHandlers: [handleRequest],
    );
  });

  test('Unary call attaches encoding headers', () async {
    const requestValue = 17;
    const responseValue = 19;

    void handleRequest(StreamMessage message) {
      final data = validateDataMessage(message);
      check(mockDecode(data.data)).equals(requestValue);

      harness
        ..sendResponseHeader()
        ..sendResponseValue(responseValue)
        ..sendResponseTrailer();
    }

    await harness.runTest(
      clientCall: harness.client.unary(
        requestValue,
        options: CallOptions(metadata: {'grpc-accept-encoding': 'gzip'}),
      ),
      expectedResult: responseValue,
      expectedCustomHeaders: {'grpc-accept-encoding': 'gzip'},
      expectedPath: '/Test/Unary',
      serverHandlers: [handleRequest],
    );
  });

  test('Client-streaming calls work on the client', () async {
    const requests = [17, 3];
    const response = 12;

    var index = 0;

    void handleRequest(StreamMessage message) {
      final data = validateDataMessage(message);
      check(mockDecode(data.data)).equals(requests[index++]);
    }

    void handleDone() {
      harness
        ..sendResponseHeader()
        ..sendResponseValue(response)
        ..sendResponseTrailer();
    }

    await harness.runTest(
      clientCall: harness.client.clientStreaming(Stream.fromIterable(requests)),
      expectedResult: response,
      expectedPath: '/Test/ClientStreaming',
      serverHandlers: [handleRequest, handleRequest],
      doneHandler: handleDone,
    );
  });

  test('Server-streaming calls work on the client', () async {
    const request = 4;
    const responses = [3, 17, 9];

    void handleRequest(StreamMessage message) {
      final data = validateDataMessage(message);
      check(mockDecode(data.data)).equals(request);

      harness.sendResponseHeader();
      responses.forEach(harness.sendResponseValue);
      harness.sendResponseTrailer();
    }

    await harness.runTest(
      clientCall: harness.client.serverStreaming(request).toList(),
      expectedResult: responses,
      expectedPath: '/Test/ServerStreaming',
      serverHandlers: [handleRequest],
    );
  });

  test('Bidirectional calls work on the client', () async {
    const requests = [1, 15, 7];
    const responses = [3, 17, 9];

    var index = 0;

    void handleRequest(StreamMessage message) {
      final data = validateDataMessage(message);
      check(mockDecode(data.data)).equals(requests[index]);

      if (index == 0) {
        harness.sendResponseHeader();
      }
      harness.sendResponseValue(responses[index]);
      index++;
    }

    void handleDone() {
      harness.sendResponseTrailer();
    }

    await harness.runTest(
      clientCall: harness.client
          .bidirectional(Stream.fromIterable(requests))
          .toList(),
      expectedResult: responses,
      expectedPath: '/Test/Bidirectional',
      serverHandlers: [handleRequest, handleRequest, handleRequest],
      doneHandler: handleDone,
    );
  });

  test('Unary call with no response throws error', () async {
    void handleRequest(_) {
      harness.sendResponseTrailer();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unimplemented('No responses received'),
      serverHandlers: [handleRequest],
    );
  });

  test('Unary call with more than one response throws error', () async {
    void handleRequest(_) {
      harness
        ..sendResponseHeader()
        ..sendResponseValue(dummyValue)
        ..sendResponseValue(dummyValue)
        ..sendResponseTrailer();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unimplemented(
        'More than one response received',
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if nothing is received', () async {
    void handleRequest(_) {
      harness.toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unavailable('Did not receive anything'),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if trailers are missing', () async {
    void handleRequest(_) {
      harness
        ..sendResponseHeader()
        ..sendResponseValue(dummyValue)
        ..toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unavailable('Missing trailers'),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if data is received before headers', () async {
    void handleRequest(_) {
      harness.sendResponseValue(dummyValue);
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unimplemented(
        'Received data before headers',
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if data is received after trailers', () async {
    void handleRequest(_) {
      harness
        ..sendResponseHeader()
        ..sendResponseTrailer(closeStream: false)
        ..sendResponseValue(dummyValue);
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unimplemented(
        'Received data after trailers',
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if multiple trailers are received', () async {
    void handleRequest(_) {
      harness
        ..sendResponseHeader()
        ..sendResponseTrailer(closeStream: false)
        ..sendResponseTrailer();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unimplemented('Received multiple trailers'),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if non-zero status is received', () async {
    const customStatusCode = 17;
    const customStatusMessage = 'Custom message';

    void handleRequest(_) {
      harness.toClient.add(
        HeadersStreamMessage([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc'),
          Header.ascii('grpc-status', '$customStatusCode'),
          Header.ascii('grpc-message', customStatusMessage),
        ], endStream: true),
      );
      harness.toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.custom(
        customStatusCode,
        customStatusMessage,
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if HTTP status indicates an error', () async {
    void handleRequest(_) {
      harness.toClient.add(
        HeadersStreamMessage([
          Header.ascii(':status', HttpStatus.serviceUnavailable.toString()),
          Header.ascii('content-type', 'application/grpc'),
        ]),
      );
      // Send a frame that might be misinterpreted as a length-prefixed proto
      // message and cause OOM.
      harness.toClient.add(
        DataStreamMessage([0, 0xFF, 0xFF, 0xFF, 0xFF], endStream: true),
      );
      harness.toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unavailable(
        'HTTP connection completed with 503 instead of 200',
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if content-type indicates an error', () async {
    void handleRequest(_) {
      harness.toClient.add(
        HeadersStreamMessage([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'text/html'),
        ]),
      );
      // Send a frame that might be misinterpreted as a length-prefixed proto
      // message and cause OOM.
      harness.toClient.add(DataStreamMessage([0, 0xFF, 0xFF, 0xFF, 0xFF]));
      harness.sendResponseTrailer();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unknown(
        'unsupported content-type (text/html)',
      ),
      serverHandlers: [handleRequest],
    );
  });

  for (var contentType in [
    'application/json+protobuf',
    'application/x-protobuf',
  ]) {
    test('$contentType content type is accepted', () async {
      const requestValue = 17;
      const responseValue = 19;

      void handleRequest(StreamMessage message) {
        final data = validateDataMessage(message);
        check(mockDecode(data.data)).equals(requestValue);

        harness
          ..toClient.add(
            HeadersStreamMessage([
              Header.ascii(':status', '200'),
              Header.ascii('content-type', contentType),
            ]),
          )
          ..sendResponseValue(responseValue)
          ..sendResponseTrailer();
      }

      await harness.runTest(
        clientCall: harness.client.unary(requestValue),
        expectedResult: responseValue,
        expectedPath: '/Test/Unary',
        serverHandlers: [handleRequest],
      );
    });
  }

  test('Call throws decoded message', () async {
    const customStatusCode = 17;
    const customStatusMessage = 'エラー';
    const encodedCustomStatusMessage = '%E3%82%A8%E3%83%A9%E3%83%BC';

    void handleRequest(_) {
      harness.toClient.add(
        HeadersStreamMessage([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc'),
          Header.ascii('grpc-status', '$customStatusCode'),
          Header.ascii('grpc-message', encodedCustomStatusMessage),
        ], endStream: true),
      );
      harness.toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.custom(
        customStatusCode,
        customStatusMessage,
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws on response stream errors', () async {
    void handleRequest(_) {
      harness.toClient.addError('Test error');
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.unknown('Test error'),
      serverHandlers: [handleRequest],
    );
  });

  test('Call throws if unable to decode response', () async {
    const responseValue = 19;

    void handleRequest(StreamMessage message) {
      harness
        ..sendResponseHeader()
        ..sendResponseValue(responseValue)
        ..sendResponseTrailer();
    }

    harness.client = TestClient(
      harness.channel,
      decode: (bytes) {
        throw 'error decoding';
      },
    );

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.dataLoss('Error parsing response'),
      serverHandlers: [handleRequest],
    );
  });

  test('Call forwards known response stream errors', () async {
    final expectedException = GrpcError.dataLoss('Oops!');

    void handleRequest(_) {
      harness.toClient.addError(expectedException);
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: expectedException,
      serverHandlers: [handleRequest],
    );
  });

  test('Known request errors are reported', () async {
    final expectedException = GrpcError.deadlineExceeded('Too late!');

    Stream<int> requests() async* {
      throw expectedException;
    }

    await harness.runFailureTest(
      clientCall: harness.client.clientStreaming(requests()),
      expectedException: expectedException,
      expectDone: false,
    );
  });

  test('Custom request errors are reported', () async {
    Stream<int> requests() async* {
      throw 'Error';
    }

    final expectedException = GrpcError.unknown('Error');
    await harness.runFailureTest(
      clientCall: harness.client.clientStreaming(requests()),
      expectedException: expectedException,
      expectDone: false,
    );
  });

  Future<void> makeUnaryCall() async {
    void handleRequest(StreamMessage message) {
      harness
        ..sendResponseHeader()
        ..sendResponseValue(1)
        ..sendResponseTrailer();
    }

    await harness.runTest(
      clientCall: harness.client.unary(1),
      expectedResult: 1,
      expectedPath: '/Test/Unary',
      serverHandlers: [handleRequest],
    );
  }

  test('Connection states are reported', () async {
    final connectionStates = <ConnectionState>[];
    harness.channel.onConnectionStateChanged.listen(
      (state) {
        connectionStates.add(state);
      },
      onDone: () {
        check(connectionStates).deepEquals([
          ConnectionState.connecting,
          ConnectionState.ready,
          ConnectionState.shutdown,
        ]);
      },
    );

    await makeUnaryCall();
  });

  test('Connection errors are reported', () async {
    final connectionStates = <ConnectionState>[];
    harness.connection!.connectionError = 'Connection error';
    harness.channel.onConnectionStateChanged.listen(
      (state) {
        connectionStates.add(state);
      },
      onDone: () {
        check(
          connectionStates,
        ).deepEquals([ConnectionState.connecting, ConnectionState.idle]);
      },
    );

    final expectedException = GrpcError.unavailable(
      'Error connecting: Connection error',
    );

    await harness.expectThrows(
      harness.client.unary(dummyValue),
      expectedException,
    );
  });

  test('Connections time out if idle', () async {
    final done = Completer();
    final connectionStates = <ConnectionState>[];
    harness.channel.onConnectionStateChanged.listen(
      (state) {
        connectionStates.add(state);
        if (state == ConnectionState.idle) done.complete();
      },
      onDone: () async {
        check(
          connectionStates,
        ).deepEquals([ConnectionState.connecting, ConnectionState.ready]);
        await done.future;
        check(connectionStates).deepEquals([
          ConnectionState.connecting,
          ConnectionState.ready,
          ConnectionState.idle,
        ]);
      },
    );

    harness.channelOptions.idleTimeout = const Duration(microseconds: 10);

    await makeUnaryCall();
    harness.signalIdle();
  });

  test('Default reconnect backoff backs off', () {
    var lastBackoff = defaultBackoffStrategy(null);
    check(lastBackoff).equals(const Duration(seconds: 1));
    for (var i = 0; i < 12; i++) {
      final minNext = lastBackoff * (1.6 - 0.2);
      final maxNext = lastBackoff * (1.6 + 0.2);
      lastBackoff = defaultBackoffStrategy(lastBackoff);
      if (lastBackoff != const Duration(minutes: 2)) {
        check(lastBackoff).isGreaterOrEqual(minNext);
        check(lastBackoff).isLessOrEqual(maxNext);
      }
    }
    check(lastBackoff).equals(const Duration(minutes: 2));
    check(
      defaultBackoffStrategy(lastBackoff),
    ).equals(const Duration(minutes: 2));
  });

  test('authority is computed correctly', () {
    final emptyOptions = ChannelOptions();
    check(
      Http2ClientConnection('localhost', 8080, emptyOptions).authority,
    ).equals('localhost:8080');
    check(
      Http2ClientConnection('localhost', 443, emptyOptions).authority,
    ).equals('localhost');
    final channelOptions = ChannelOptions(
      credentials: ChannelCredentials.insecure(authority: 'myauthority.com'),
    );
    check(
      Http2ClientConnection('localhost', 8080, channelOptions).authority,
    ).equals('myauthority.com');
    check(
      Http2ClientConnection('localhost', 443, channelOptions).authority,
    ).equals('myauthority.com');
  });

  test(
    'decodeStatusDetails should decode details into a List<GeneratedMessage> if base64 present',
    () {
      final decodedDetails = decodeStatusDetails(
        'CAMSEGFtb3VudCB0b28gc21hbGwafgopdHlwZS5nb29nbGVhcGlzLmNvbS9nb29nbGUucnBjLkJhZFJlcXVlc3QSUQpPCgZhbW91bnQSRVRoZSByZXF1aXJlZCBjdXJyZW5jeSBjb252ZXJzaW9uIHdvdWxkIHJlc3VsdCBpbiBhIHplcm8gdmFsdWUgcGF5bWVudA',
      );
      check(decodedDetails).isA<List<GeneratedMessage>>();
      check(decodedDetails.length).equals(1);
    },
  );

  test(
    'decodeStatusDetails should decode details into an empty list for an invalid base64 string',
    () {
      final decodedDetails = decodeStatusDetails('xxxxxxxxxxxxxxxxxxxxxx');
      check(decodedDetails).isA<List<GeneratedMessage>>();
      check(decodedDetails.length).equals(0);
    },
  );

  test('parseGeneratedMessage should parse out a valid Any type', () {
    final status = Status.fromBuffer(
      base64Url.decode(
        'CAMSEGFtb3VudCB0b28gc21hbGwafgopdHlwZS5nb29nbGVhcGlzLmNvbS9nb29nbGUucnBjLkJhZFJlcXVlc3QSUQpPCgZhbW91bnQSRVRoZSByZXF1aXJlZCBjdXJyZW5jeSBjb252ZXJzaW9uIHdvdWxkIHJlc3VsdCBpbiBhIHplcm8gdmFsdWUgcGF5bWVudA==',
      ),
    );
    check(status.details).isNotEmpty;

    final detailItem = status.details.first;
    final parsedResult = parseErrorDetailsFromAny(detailItem);
    check(parsedResult).isA<BadRequest>();

    final castedResult = parsedResult as BadRequest;
    check(castedResult.fieldViolations).isNotEmpty;
    check(castedResult.fieldViolations.first.field_1).equals('amount');
    check(castedResult.fieldViolations.first.description).equals(
      'The required currency conversion would result in a zero value payment',
    );
  });

  test('Call should throw details embedded in the headers', () async {
    final code = StatusCode.invalidArgument;
    final message = 'amount too small';
    final details =
        'CAMSEGFtb3VudCB0b28gc21hbGwafgopdHlwZS5nb29nbGVhcGlzLmNvbS9nb29nbGUucnBjLkJhZFJlcXVlc3QSUQpPCgZhbW91bnQSRVRoZSByZXF1aXJlZCBjdXJyZW5jeSBjb252ZXJzaW9uIHdvdWxkIHJlc3VsdCBpbiBhIHplcm8gdmFsdWUgcGF5bWVudA';

    void handleRequest(_) {
      harness.toClient.add(
        HeadersStreamMessage([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc'),
          Header.ascii('grpc-status', code.toString()),
          Header.ascii('grpc-message', message),
          Header.ascii('grpc-status-details-bin', details),
        ], endStream: true),
      );
      harness.toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.custom(
        code,
        message,
        decodeStatusDetails(details),
      ),
      serverHandlers: [handleRequest],
    );
  });

  test('Call should throw with custom trailers', () async {
    final code = StatusCode.invalidArgument;
    final message = 'some custom message';
    final customKey = 'some-custom-key';
    final customVal = 'some custom value';
    final customTrailers = <String, String>{customKey: customVal};
    void handleRequest(_) {
      harness.toClient.add(
        HeadersStreamMessage([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc'),
          Header.ascii('grpc-status', code.toString()),
          Header.ascii('grpc-message', message),
          Header.ascii(customKey, customVal),
        ], endStream: true),
      );
      harness.toClient.close();
    }

    await harness.runFailureTest(
      clientCall: harness.client.unary(dummyValue),
      expectedException: GrpcError.custom(code, message, [], customTrailers),
      expectedCustomTrailers: customTrailers,
      serverHandlers: [handleRequest],
    );
  });

  group('Keepalive pings', () {
    late Completer<void> pinged;

    setUp(() {
      pinged = Completer<void>();
      harness.channelOptions.keepAlive = const ClientKeepAliveOptions(
        pingInterval: Duration(milliseconds: 10),
        timeout: Duration(seconds: 10),
        permitWithoutCalls: true,
      );
      when(
        harness.transport.onFrameReceived,
      ).thenAnswer((_) => const Stream.empty());
      when(harness.transport.terminate()).thenAnswer((_) async {});
    });

    Future<void> pingOnce() async {
      harness.client.unary(dummyValue).ignore();
      await pumpEventQueue();
      final ActiveStateHandler handler = verify(
        harness.transport.onActiveStateChanged = captureAny,
      ).captured.single;
      handler(true);
      await pinged.future;
      // Long enough for a failure the ping left behind to reach the zone.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await harness.channel.terminate();
    }

    test(
      'A ping failing once the transport is terminated raises no error',
      () async {
        when(harness.transport.ping()).thenAnswer((_) {
          if (!pinged.isCompleted) pinged.complete();
          return Future<void>.delayed(
            Duration.zero,
            () => throw TransportConnectionException(
              ErrorCode.NO_ERROR,
              'Connection is being forcefully terminated.',
            ),
          );
        });

        await pingOnce();
      },
    );

    test('A ping throwing while the transport closes raises no error, nor '
        'does the ping it leaves pending', () async {
      when(harness.transport.ping()).thenAnswer((_) {
        if (!pinged.isCompleted) pinged.complete();
        // What http2 does between finish() closing its frame writer and the
        // connection terminating: the ping is registered, writing it throws,
        // and the registered ping fails once the connection terminates.
        unawaited(
          Future<void>.delayed(
            Duration.zero,
            () => throw TransportConnectionException(
              ErrorCode.CONNECT_ERROR,
              'Connection is being forcefully terminated.',
            ),
          ),
        );
        throw StateError('Cannot add event after closing');
      });

      await pingOnce();
    });
  });
}
