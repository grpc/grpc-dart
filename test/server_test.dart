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
@TestOn('vm')
library;

import 'dart:async';

import 'package:grpc/grpc.dart';
import 'package:http2/transport.dart';
import 'package:test/test.dart';

import 'src/server_utils.dart';

void main() {
  const dummyValue = 17;

  late ServerHarness harness;

  setUp(() {
    harness = ServerHarness()..setUp();
  });

  tearDown(() {
    harness.tearDown();
  });

  test('Unary calls work on the server', () async {
    const expectedRequest = 5;
    const expectedResponse = 7;
    Future<int> methodHandler(ServiceCall call, Future<int> request) async {
      expect(await request, expectedRequest);
      return expectedResponse;
    }

    harness
      ..service.unaryHandler = methodHandler
      ..runTest('/Test/Unary', [expectedRequest], [expectedResponse]);
    await harness.fromServer.done;
  });

  test('Client-streaming calls work on the server', () async {
    const expectedRequests = [5, 3, 17];
    const expectedResponse = 12;
    Future<int> methodHandler(ServiceCall call, Stream<int> request) async {
      expect(await request.toList(), expectedRequests);
      return expectedResponse;
    }

    harness
      ..service.clientStreamingHandler = methodHandler
      ..runTest('/Test/ClientStreaming', expectedRequests, [expectedResponse]);
    await harness.fromServer.done;
  });

  test('Server-streaming calls work on the server', () async {
    const expectedRequest = 5;
    const expectedResponses = [7, 9, 1];

    Stream<int> methodHandler(ServiceCall call, Future<int> request) async* {
      expect(await request, expectedRequest);
      for (final value in expectedResponses) {
        yield value;
      }
    }

    harness
      ..service.serverStreamingHandler = methodHandler
      ..runTest('/Test/ServerStreaming', [expectedRequest], expectedResponses);
    await harness.fromServer.done;
  });

  test('Bidirectional calls work on the server', () async {
    const expectedRequests = [3, 1, 7];
    final expectedResponses = expectedRequests.map((v) => v + 5).toList();

    Stream<int> methodHandler(ServiceCall call, Stream<int> request) async* {
      yield* request.map((value) => value + 5);
    }

    harness
      ..service.bidirectionalHandler = methodHandler
      ..runTest('/Test/Bidirectional', expectedRequests, expectedResponses);
    await harness.fromServer.done;
  });

  test('Server returns error on missing call header', () async {
    harness
      ..expectErrorResponse(StatusCode.unimplemented, 'Expected header frame')
      ..sendData(dummyValue);
    await harness.fromServer.done;
  });

  test('Server returns error on invalid path', () async {
    harness
      ..expectErrorResponse(StatusCode.unimplemented, 'Invalid path')
      ..sendRequestHeader('InvalidPath');
    await harness.fromServer.done;
  });

  test('Server returns error on unimplemented path', () async {
    harness
      ..expectErrorResponse(
        StatusCode.unimplemented,
        'Path /Test/NotFound not found',
      )
      ..sendRequestHeader('/Test/NotFound');
    await harness.fromServer.done;
  });

  /// Returns a service method handler that verifies that awaiting the request
  /// throws a specific error.
  Future<int> Function(ServiceCall call, Future<int> request) expectError(
    expectedError,
  ) {
    return expectAsync2((ServiceCall call, Future<int> request) async {
      try {
        final result = await request;
        registerException('Did not throw');
        return result;
      } catch (caughtError) {
        try {
          expect(caughtError, expectedError);
        } catch (failure, stack) {
          registerException(failure, stack);
        }
        rethrow;
      }
    }, count: 1);
  }

  /// Returns a service method handler that verifies that awaiting the request
  /// stream throws a specific error.
  Stream<int> Function(ServiceCall call, Stream<int> request)
  expectErrorStreaming(expectedError) {
    return (ServiceCall call, Stream<int> request) async* {
      try {
        await for (var entry in request) {
          yield entry;
        }
        registerException('Did not throw');
      } catch (caughtError) {
        try {
          expect(caughtError, expectedError);
        } catch (failure, stack) {
          registerException(failure, stack);
        }
        rethrow;
      }
    };
  }

  test('Server returns error on missing request for unary call', () async {
    harness
      ..service.unaryHandler = expectError(
        GrpcError.unimplemented('No request received'),
      )
      ..expectErrorResponse(StatusCode.unimplemented, 'No request received')
      ..sendRequestHeader('/Test/Unary')
      ..toServer.close();
    await harness.fromServer.done;
  });

  test('Server returns encoded error for unary call', () async {
    Future<int> methodHandler(ServiceCall call, Future<int> request) async {
      throw GrpcError.unknown('エラー');
    }

    harness
      ..service.unaryHandler = methodHandler
      ..expectErrorResponse(StatusCode.unknown, '%E3%82%A8%E3%83%A9%E3%83%BC')
      ..sendRequestHeader('/Test/Unary')
      ..sendData(dummyValue)
      ..toServer.close();
    await harness.fromServer.done;
  });

  test(
    'Server returns error if multiple headers are received for unary call',
    () async {
      harness
        ..service.unaryHandler = expectError(
          GrpcError.unimplemented('Expected request'),
        )
        ..expectErrorResponse(StatusCode.unimplemented, 'Expected request')
        ..sendRequestHeader('/Test/Unary')
        ..toServer.add(HeadersStreamMessage([]))
        ..toServer.close();
      await harness.fromServer.done;
    },
  );

  test('Server returns error on too many requests for unary call', () async {
    harness
      ..service.unaryHandler = expectError(
        GrpcError.unimplemented('Too many requests'),
      )
      ..expectErrorResponse(StatusCode.unimplemented, 'Too many requests')
      ..sendRequestHeader('/Test/Unary')
      ..sendData(dummyValue)
      ..sendData(dummyValue)
      ..toServer.close();
    await harness.fromServer.done;
  });

  test('Server returns request deserialization errors', () async {
    harness
      ..service.bidirectionalHandler = expectErrorStreaming(
        GrpcError.internal('Error deserializing request: Failed'),
      )
      ..expectErrorResponse(
        StatusCode.internal,
        'Error deserializing request: Failed',
      )
      ..sendRequestHeader('/Test/RequestError')
      ..sendData(dummyValue)
      ..toServer.close();
    await harness.fromServer.done;
  });

  test('Server returns response serialization errors', () async {
    harness
      ..service.bidirectionalHandler = expectErrorStreaming(
        GrpcError.internal('Error sending response: Failed'),
      )
      ..expectErrorResponse(
        StatusCode.internal,
        'Error sending response: Failed',
      )
      ..sendRequestHeader('/Test/ResponseError')
      ..sendData(dummyValue)
      ..sendData(dummyValue)
      ..toServer.close();
    await harness.fromServer.done;
  });

  test('Header can only be sent once', () async {
    Future<int> methodHandler(ServiceCall call, Future<int> request) async {
      call.sendHeaders();
      call.sendHeaders();
      return await request;
    }

    harness
      ..service.unaryHandler = methodHandler
      ..expectTrailingErrorResponse(StatusCode.internal, 'Headers already sent')
      ..sendRequestHeader('/Test/Unary');
    await harness.fromServer.done;
  });

  test('Server receives cancel', () async {
    final success = Completer<bool>();

    Future<int> methodHandler(ServiceCall call, Future<int> request) async {
      try {
        final result = await request;
        registerException('Did not throw');
        return result;
      } catch (caughtError) {
        try {
          expect(caughtError, GrpcError.cancelled('Cancelled'));
          expect(call.isCanceled, isTrue);
          success.complete(true);
        } catch (failure, stack) {
          registerException(failure, stack);
        }
      } finally {
        if (!success.isCompleted) {
          success.complete(false);
        }
      }
      return dummyValue;
    }

    harness
      ..service.unaryHandler = methodHandler
      ..fromServer.stream.listen(
        expectAsync1((_) {}, count: 0),
        onError: expectAsync1((dynamic error) {
          expect(error, 'TERMINATED');
        }, count: 1),
        onDone: expectAsync0(() {}, count: 1),
      )
      ..sendRequestHeader('/Test/Unary')
      ..toServer.addError('CANCEL');

    expect(await success.future, isTrue);
    await harness.toServer.close();
    await harness.fromServer.done;
  });

  test(
    'Server returns error if request stream is closed before sending anything',
    () async {
      harness
        ..expectErrorResponse(
          StatusCode.unavailable,
          'Request stream closed unexpectedly',
        )
        ..toServer.close();
      await harness.fromServer.done;
    },
  );

  group('Server does not write to a closed outgoing stream', () {
    Future<ServiceCall> startServerStreamingCall(
      StreamController<int> responses,
    ) {
      final handlerCall = Completer<ServiceCall>();
      harness
        ..service.serverStreamingHandler = (call, request) {
          handlerCall.complete(call);
          return responses.stream;
        }
        ..sendRequestHeader('/Test/ServerStreaming')
        ..sendData(dummyValue);
      return handlerCall.future;
    }

    test('when a response is sent before cancellation is observed', () async {
      final responses = StreamController<int>();
      final call = await startServerStreamingCall(responses);

      unawaited(harness.fromServer.close());
      responses.add(dummyValue);
      await pumpEventQueue();

      expect(call.isCanceled, isTrue);
      await responses.close();
    });

    test(
      'when the response stream ends before cancellation is observed',
      () async {
        final responses = StreamController<int>();
        final call = await startServerStreamingCall(responses);

        unawaited(harness.fromServer.close());
        await responses.close();
        await pumpEventQueue();

        expect(call.isCanceled, isTrue);
      },
    );

    test(
      'when the response stream fails before cancellation is observed',
      () async {
        final responses = StreamController<int>();
        final call = await startServerStreamingCall(responses);

        unawaited(harness.fromServer.close());
        responses.addError(GrpcError.internal('Failed'));
        await pumpEventQueue();

        expect(call.isCanceled, isTrue);
        await responses.close();
      },
    );

    group('when the call is canceled during an async interceptor', () {
      late Completer<GrpcError?> interceptorResult;
      late Completer<ServiceCall> interceptedCall;
      var handlerInvoked = false;

      setUp(() {
        interceptorResult = Completer<GrpcError?>();
        interceptedCall = Completer<ServiceCall>();
        handlerInvoked = false;
        harness
          ..interceptor.handler = (call, method) {
            interceptedCall.complete(call);
            return interceptorResult.future;
          }
          ..service.unaryHandler = (call, request) async {
            handlerInvoked = true;
            return dummyValue;
          }
          ..fromServer.stream.listen(
            expectAsync1((_) {}, count: 0),
            onError: expectAsync1((dynamic _) {}, count: 0),
          )
          ..sendRequestHeader('/Test/Unary')
          ..sendData(dummyValue);
      });

      Future<void> cancelDuringInterceptor(GrpcError? result) async {
        final call = await interceptedCall.future;
        await harness.fromServer.close();
        await pumpEventQueue();
        expect(call.isCanceled, isTrue);

        interceptorResult.complete(result);
        await pumpEventQueue();
      }

      test('the handler is not invoked if the interceptor allows', () async {
        await cancelDuringInterceptor(null);
        expect(handlerInvoked, isFalse);
      });

      test('no error is sent if the interceptor rejects', () async {
        await cancelDuringInterceptor(GrpcError.unauthenticated('Rejected'));
        expect(handlerInvoked, isFalse);
      });
    });

    test('request stream is closed when the client finishes after '
        'cancellation', () async {
      final handlerCall = Completer<ServiceCall>();
      final receivedRequests = Completer<List<int>>();
      harness
        ..service.clientStreamingHandler = (call, request) async {
          handlerCall.complete(call);
          receivedRequests.complete(await request.toList());
          return dummyValue;
        }
        ..fromServer.stream.listen(expectAsync1((_) {}, count: 0))
        ..sendRequestHeader('/Test/ClientStreaming')
        ..sendData(dummyValue);

      final call = await handlerCall.future;
      await pumpEventQueue();
      await harness.fromServer.close();
      await pumpEventQueue();
      expect(call.isCanceled, isTrue);

      await harness.toServer.close();
      expect(
        await receivedRequests.future.timeout(const Duration(seconds: 5)),
        [dummyValue],
      );
    });

    test(
      'no error is sent when the request stream closes after cancellation',
      () async {
        harness.fromServer.stream.listen(
          expectAsync1((_) {}, count: 0),
          onError: expectAsync1((dynamic _) {}, count: 0),
        );
        await harness.fromServer.close();
        await pumpEventQueue();

        await harness.toServer.close();
        await pumpEventQueue();
      },
    );

    group('when an incoming request error is reported', () {
      Future<ServiceCall> startCall(String path) {
        final handlerCall = Completer<ServiceCall>();
        harness
          ..service.unaryHandler = (call, request) {
            handlerCall.complete(call);
            return request;
          }
          ..service.bidirectionalHandler = (call, requests) {
            handlerCall.complete(call);
            return requests;
          }
          ..sendRequestHeader(path);
        return handlerCall.future;
      }

      Future<void> expectCanceledAfter(
        ServiceCall call,
        void Function() sendIncoming,
      ) async {
        unawaited(harness.fromServer.close());
        sendIncoming();
        await pumpEventQueue();
        expect(call.isCanceled, isTrue);

        harness.sendData(dummyValue);
        await pumpEventQueue();
      }

      test('for an unexpected header frame', () async {
        final call = await startCall('/Test/Unary');
        await expectCanceledAfter(
          call,
          () => harness.toServer.add(HeadersStreamMessage([])),
        );
      });

      test('for too many requests', () async {
        final call = await startCall('/Test/Unary');
        harness.sendData(dummyValue);
        await pumpEventQueue();
        await expectCanceledAfter(call, () => harness.sendData(dummyValue));
      });

      test('for a request deserialization error', () async {
        final call = await startCall('/Test/RequestError');
        await expectCanceledAfter(call, () => harness.sendData(dummyValue));
      });

      test('for a missing request', () async {
        final call = await startCall('/Test/Unary');
        unawaited(harness.fromServer.close());
        await harness.toServer.close();
        await pumpEventQueue();
        expect(call.isCanceled, isTrue);
      });
    });
  });

  group('Server with interceptor', () {
    group('processes calls if interceptor allows request', () {
      const expectedRequest = 5;
      const expectedResponse = 7;
      Future<int> methodHandler(ServiceCall call, Future<int> request) async {
        expect(await request, expectedRequest);
        return expectedResponse;
      }

      GrpcError? interceptor(call, method) {
        if (method.name == 'Unary') {
          return null;
        }
        return GrpcError.unauthenticated('Request is unauthenticated');
      }

      Future<void> doTest(Interceptor handler) async {
        harness
          ..interceptor.handler = handler
          ..service.unaryHandler = methodHandler
          ..runTest('/Test/Unary', [expectedRequest], [expectedResponse]);

        await harness.fromServer.done;
      }

      test('with sync interceptor', () => doTest(interceptor));
      test(
        'with async interceptor',
        () => doTest((call, method) async => interceptor(call, method)),
      );
    });

    group('returns error if interceptor blocks request', () {
      GrpcError? interceptor(call, method) {
        if (method.name == 'Unary') {
          return GrpcError.unauthenticated('Request is unauthenticated');
        }
        return null;
      }

      Future<void> doTest(Interceptor handler) async {
        harness
          ..interceptor.handler = handler
          ..expectErrorResponse(
            StatusCode.unauthenticated,
            'Request is unauthenticated',
          )
          ..sendRequestHeader('/Test/Unary');

        await harness.fromServer.done;
      }

      test('with sync interceptor', () => doTest(interceptor));
      test(
        'with async interceptor',
        () => doTest((call, method) async => interceptor(call, method)),
      );
    });

    group('returns internal error if interceptor throws exception', () {
      FutureOr<GrpcError?> interceptor(call, method) {
        throw Exception('Reason is unknown');
      }

      Future<void> doTest(Interceptor handler) async {
        harness
          ..interceptor.handler = handler
          ..expectErrorResponse(
            StatusCode.internal,
            'Exception: Reason is unknown',
          )
          ..sendRequestHeader('/Test/Unary');

        await harness.fromServer.done;
      }

      test('with sync interceptor', () => doTest(interceptor));
      test(
        'with async interceptor',
        () => doTest((call, method) async => interceptor(call, method)),
      );
    });

    test("don't fail if interceptor await 2 times", () async {
      FutureOr<GrpcError?> interceptor(call, method) async {
        await Future.value();
        await Future.value();
        throw Exception('Reason is unknown');
      }

      harness
        ..interceptor.handler = interceptor
        ..expectErrorResponse(
          StatusCode.internal,
          'Exception: Reason is unknown',
        )
        ..sendRequestHeader('/Test/Unary')
        ..sendData(1);

      await harness.fromServer.done;
    });
  });

  group('Server with server interceptor', () {
    group('processes calls if interceptor allows request', () {
      const expectedRequest = 5;
      const expectedResponse = 7;
      Future<int> methodHandler(ServiceCall call, Future<int> request) async {
        expect(await request, expectedRequest);
        return expectedResponse;
      }

      Null interceptor(call, method, requests) {
        if (method.name == 'Unary') {
          return null;
        }
        throw GrpcError.unauthenticated('Request is unauthenticated');
      }

      Future<void> doTest(TestServerInterceptorOnStart? handler) async {
        harness
          ..serverInterceptor.onStart = handler
          ..service.unaryHandler = methodHandler
          ..runTest('/Test/Unary', [expectedRequest], [expectedResponse]);

        await harness.fromServer.done;
      }

      test('with sync interceptor', () => doTest(interceptor));
      test(
        'with async interceptor',
        () => doTest(
          (call, method, requests) async => interceptor(call, method, requests),
        ),
      );
    });

    group('returns error if interceptor blocks request', () {
      Null interceptor(call, method, requests) {
        if (method.name == 'Unary') {
          throw GrpcError.unauthenticated('Request is unauthenticated');
        }
        return null;
      }

      Future<void> doTest(TestServerInterceptorOnStart handler) async {
        harness
          ..serverInterceptor.onStart = handler
          ..expectErrorResponse(
            StatusCode.unauthenticated,
            'Request is unauthenticated',
          )
          ..sendRequestHeader('/Test/Unary');

        await harness.fromServer.done;
      }

      test('with sync interceptor', () => doTest(interceptor));
      test(
        'with async interceptor',
        () => doTest(
          (call, method, request) async => interceptor(call, method, request),
        ),
      );
    });

    test("don't fail if interceptor await 2 times", () async {
      Future<Null> interceptor(call, method, requests) async {
        await Future.value();
        await Future.value();
        throw GrpcError.internal('Reason is unknown');
      }

      harness
        ..serverInterceptor.onStart = interceptor
        ..expectErrorResponse(StatusCode.internal, 'Reason is unknown')
        ..sendRequestHeader('/Test/Unary')
        ..sendData(1);

      await harness.fromServer.done;
    });

    group('serviceInterceptors are invoked', () {
      const expectedRequest = 5;
      const expectedResponse = 7;
      Future<int> methodHandler(ServiceCall call, Future<int> request) async {
        expect(await request, expectedRequest);
        return expectedResponse;
      }

      Future<void> doTest(List<TestServerInterceptor> interceptors) async {
        harness
          // ↓ mutation: Server is already built
          ..serverInterceptors.addAll(interceptors)
          ..service.unaryHandler = methodHandler
          ..runTest('/Test/Unary', [expectedRequest], [expectedResponse]);

        await harness.fromServer.done;
      }

      test('single serviceInterceptor is invoked', () async {
        final invocationsOrderRecords = [];

        await doTest([
          TestServerInterceptor(
            onStart: (call, method, requests) {
              invocationsOrderRecords.add('Start');
            },
            onData: (call, method, requests, data) {
              invocationsOrderRecords.add('Data [$data]');
            },
            onFinish: (call, method, requests) {
              invocationsOrderRecords.add('Done');
            },
          ),
        ]);

        expect(invocationsOrderRecords, equals(['Start', 'Data [7]', 'Done']));
      });

      test('multiple serviceInterceptors are invoked', () async {
        final invocationsOrderRecords = [];

        await doTest([
          TestServerInterceptor(
            onStart: (call, method, requests) {
              invocationsOrderRecords.add('Start 1');
            },
            onData: (call, method, requests, data) {
              invocationsOrderRecords.add('Data 1 [$data]');
            },
            onFinish: (call, method, requests) {
              invocationsOrderRecords.add('Done 1');
            },
          ),
          TestServerInterceptor(
            onStart: (call, method, requests) {
              invocationsOrderRecords.add('Start 2');
            },
            onData: (call, method, requests, data) {
              invocationsOrderRecords.add('Data 2 [$data]');
            },
            onFinish: (call, method, requests) {
              invocationsOrderRecords.add('Done 2');
            },
          ),
        ]);

        expect(
          invocationsOrderRecords,
          equals([
            'Start 1',
            'Start 2',
            'Data 2 [7]',
            'Data 1 [7]',
            'Done 2',
            'Done 1',
          ]),
        );
      });
    });

    test('can modify response', () async {
      const expectedRequest = 5;
      const baseResponse = 7;
      const expectedResponse = 14;

      final invocationsOrderRecords = [];

      final interceptors = [
        TestServerInterceptor(
          onStart: (call, method, requests) {
            invocationsOrderRecords.add('Start 1');
          },
          onData: (call, method, requests, data) {
            invocationsOrderRecords.add('Data 1 [$data]');
          },
          onFinish: (call, method, requests) {
            invocationsOrderRecords.add('Done 1');
          },
        ),
        TestServerInterruptingInterceptor(
          transform: <R>(value) {
            if (value is int) {
              return value * 2 as R;
            }

            return value;
          },
        ),
        TestServerInterceptor(
          onStart: (call, method, requests) {
            invocationsOrderRecords.add('Start 2');
          },
          onData: (call, method, requests, data) {
            invocationsOrderRecords.add('Data 2 [$data]');
          },
          onFinish: (call, method, requests) {
            invocationsOrderRecords.add('Done 2');
          },
        ),
      ];

      Future<int> methodHandler(ServiceCall call, Future<int> request) async {
        expect(await request, expectedRequest);
        return baseResponse;
      }

      harness
        // ↓ mutation: Server is already built
        ..serverInterceptors.addAll(interceptors)
        ..service.unaryHandler = methodHandler
        ..runTest('/Test/Unary', [expectedRequest], [expectedResponse]);

      await harness.fromServer.done;

      expect(
        invocationsOrderRecords,
        equals([
          'Start 1',
          'Start 2',
          'Data 2 [7]',
          'Data 1 [14]',
          'Done 2',
          'Done 1',
        ]),
      );
    });
  });
}
