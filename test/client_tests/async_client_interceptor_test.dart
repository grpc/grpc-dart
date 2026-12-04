// Copyright (c) 2026, the gRPC project authors. Please see the AUTHORS file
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

import 'package:async/async.dart';
import 'package:grpc/grpc.dart';
import 'package:http2/transport.dart';
import 'package:test/test.dart';

import '../src/client_utils.dart';
import '../src/utils.dart';

class _AsyncTokenInterceptor extends AsyncClientInterceptor {
  final Future<String> Function() _getToken;

  _AsyncTokenInterceptor(this._getToken);

  @override
  Future<ResponseFuture<R>> interceptUnaryAsync<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) async {
    final token = await _getToken();
    return invoker(
      method,
      request,
      options.mergedWith(
        CallOptions(metadata: {'authorization': 'Bearer $token'}),
      ),
    );
  }

  @override
  Future<ResponseStream<R>> interceptStreamingAsync<Q, R>(
    ClientMethod<Q, R> method,
    Stream<Q> requests,
    CallOptions options,
    ClientStreamingInvoker<Q, R> invoker,
  ) async {
    final token = await _getToken();
    return invoker(
      method,
      requests,
      options.mergedWith(
        CallOptions(metadata: {'authorization': 'Bearer $token'}),
      ),
    );
  }
}

class _MixinAsyncInterceptor with AsyncClientInterceptor {
  final Future<String> Function() _getValue;

  _MixinAsyncInterceptor(this._getValue);

  @override
  Future<ResponseFuture<R>> interceptUnaryAsync<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) async {
    final value = await _getValue();
    return invoker(
      method,
      request,
      options.mergedWith(CallOptions(metadata: {'x-mixin': value})),
    );
  }
}

class _DirectAsyncFactoryInterceptor extends ClientInterceptor {
  final Future<String> Function() _getToken;

  _DirectAsyncFactoryInterceptor(this._getToken);

  @override
  ResponseFuture<R> interceptUnary<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) {
    return ResponseFuture.async(() async {
      final token = await _getToken();
      return invoker(
        method,
        request,
        options.mergedWith(CallOptions(metadata: {'x-direct': token})),
      );
    });
  }

  @override
  ResponseStream<R> interceptStreaming<Q, R>(
    ClientMethod<Q, R> method,
    Stream<Q> requests,
    CallOptions options,
    ClientStreamingInvoker<Q, R> invoker,
  ) {
    return ResponseStream.async(() async {
      final token = await _getToken();
      return invoker(
        method,
        requests,
        options.mergedWith(CallOptions(metadata: {'x-direct': token})),
      );
    });
  }
}

class _RecordingSyncInterceptor extends ClientInterceptor {
  final String name;
  final List<String> log;

  _RecordingSyncInterceptor(this.name, this.log);

  @override
  ResponseFuture<R> interceptUnary<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) {
    log.add(name);
    return invoker(
      method,
      request,
      options.mergedWith(CallOptions(metadata: {'x-trace': log.join(',')})),
    );
  }

  @override
  ResponseStream<R> interceptStreaming<Q, R>(
    ClientMethod<Q, R> method,
    Stream<Q> requests,
    CallOptions options,
    ClientStreamingInvoker<Q, R> invoker,
  ) {
    log.add(name);
    return invoker(
      method,
      requests,
      options.mergedWith(CallOptions(metadata: {'x-trace': log.join(',')})),
    );
  }
}

class _RecordingAsyncInterceptor extends AsyncClientInterceptor {
  final String name;
  final List<String> log;

  _RecordingAsyncInterceptor(this.name, this.log);

  @override
  Future<ResponseFuture<R>> interceptUnaryAsync<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    log.add(name);
    return invoker(
      method,
      request,
      options.mergedWith(CallOptions(metadata: {'x-trace': log.join(',')})),
    );
  }

  @override
  Future<ResponseStream<R>> interceptStreamingAsync<Q, R>(
    ClientMethod<Q, R> method,
    Stream<Q> requests,
    CallOptions options,
    ClientStreamingInvoker<Q, R> invoker,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    log.add(name);
    return invoker(
      method,
      requests,
      options.mergedWith(CallOptions(metadata: {'x-trace': log.join(',')})),
    );
  }
}

class _SpyResponseFuture<R> extends DelegatingFuture<R>
    implements ResponseFuture<R> {
  final Completer<R> _completer;
  final Completer<Map<String, String>> _headersCompleter = Completer();
  final Completer<Map<String, String>> _trailersCompleter = Completer();
  bool cancelled = false;
  int cancelCount = 0;

  _SpyResponseFuture._(this._completer) : super(_completer.future);

  factory _SpyResponseFuture() => _SpyResponseFuture._(Completer<R>());

  void completeValue(
    R value, {
    Map<String, String> headers = const {},
    Map<String, String> trailers = const {},
  }) {
    if (!_headersCompleter.isCompleted) _headersCompleter.complete(headers);
    if (!_trailersCompleter.isCompleted) _trailersCompleter.complete(trailers);
    if (!_completer.isCompleted) _completer.complete(value);
  }

  @override
  Future<Map<String, String>> get headers => _headersCompleter.future;

  @override
  Future<Map<String, String>> get trailers => _trailersCompleter.future;

  @override
  Future<void> cancel() async {
    cancelled = true;
    cancelCount++;
    if (!_headersCompleter.isCompleted) _headersCompleter.complete(const {});
    if (!_trailersCompleter.isCompleted) _trailersCompleter.complete(const {});
    if (!_completer.isCompleted) {
      _completer.completeError(GrpcError.cancelled('Cancelled by client.'));
    }
  }
}

class _SpyResponseStream<R> extends StreamView<R> implements ResponseStream<R> {
  final StreamController<R> _controller;
  final Completer<Map<String, String>> _headersCompleter = Completer();
  final Completer<Map<String, String>> _trailersCompleter = Completer();
  bool cancelled = false;
  int cancelCount = 0;
  bool paused = false;

  _SpyResponseStream._(this._controller) : super(_controller.stream) {
    _controller.onPause = () => paused = true;
    _controller.onResume = () => paused = false;
  }

  factory _SpyResponseStream() => _SpyResponseStream._(StreamController<R>());

  void add(R value) => _controller.add(value);
  void addError(Object error, [StackTrace? stackTrace]) =>
      _controller.addError(error, stackTrace);
  void completeHeaders(Map<String, String> headers) {
    if (!_headersCompleter.isCompleted) _headersCompleter.complete(headers);
  }

  void completeTrailers(Map<String, String> trailers) {
    if (!_trailersCompleter.isCompleted) _trailersCompleter.complete(trailers);
  }

  Future<void> close() => _controller.close();

  @override
  ResponseFuture<R> get single {
    final spy = _SpyResponseFuture<R>();
    _controller.stream.single.then(
      (value) async {
        spy.completeValue(
          value,
          headers: _headersCompleter.isCompleted
              ? await _headersCompleter.future
              : const {},
          trailers: _trailersCompleter.isCompleted
              ? await _trailersCompleter.future
              : const {},
        );
      },
      onError: (Object e, StackTrace st) {
        if (!spy._headersCompleter.isCompleted) {
          spy._headersCompleter.complete(const {});
        }
        if (!spy._trailersCompleter.isCompleted) {
          spy._trailersCompleter.complete(const {});
        }
        if (!spy._completer.isCompleted) {
          spy._completer.completeError(e, st);
        }
      },
    );
    return _DelegatingSingleResponseFuture(spy, cancel);
  }

  @override
  Future<Map<String, String>> get headers => _headersCompleter.future;

  @override
  Future<Map<String, String>> get trailers => _trailersCompleter.future;

  @override
  Future<void> cancel() async {
    cancelled = true;
    cancelCount++;
    if (!_headersCompleter.isCompleted) _headersCompleter.complete(const {});
    if (!_trailersCompleter.isCompleted) _trailersCompleter.complete(const {});
    if (!_controller.isClosed) {
      _controller.addError(GrpcError.cancelled('Cancelled by client.'));
      unawaited(_controller.close());
    }
  }
}

class _DelegatingSingleResponseFuture<R> extends DelegatingFuture<R>
    implements ResponseFuture<R> {
  final _SpyResponseFuture<R> _inner;
  final Future<void> Function() _onCancel;

  _DelegatingSingleResponseFuture(this._inner, this._onCancel) : super(_inner);

  @override
  Future<Map<String, String>> get headers => _inner.headers;

  @override
  Future<Map<String, String>> get trailers => _inner.trailers;

  @override
  Future<void> cancel() async {
    await _onCancel();
    await _inner.cancel();
  }
}

class _UnaryOnlyAsyncInterceptor extends AsyncClientInterceptor {
  @override
  Future<ResponseFuture<R>> interceptUnaryAsync<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) async => invoker(method, request, options);
}

class _StreamingOnlyAsyncInterceptor extends AsyncClientInterceptor {
  @override
  Future<ResponseStream<R>> interceptStreamingAsync<Q, R>(
    ClientMethod<Q, R> method,
    Stream<Q> requests,
    CallOptions options,
    ClientStreamingInvoker<Q, R> invoker,
  ) async => invoker(method, requests, options);
}

class _RetryingAuthInterceptor extends AsyncClientInterceptor {
  String _token = 'expired-token';
  int refreshCount = 0;

  @override
  Future<ResponseFuture<R>> interceptUnaryAsync<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) async {
    final first = invoker(
      method,
      request,
      options.mergedWith(
        CallOptions(metadata: {'authorization': 'Bearer $_token'}),
      ),
    );
    try {
      await first;
    } on GrpcError catch (e) {
      if (e.code != StatusCode.unauthenticated) rethrow;
      refreshCount++;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      _token = 'fresh-token';
      return invoker(
        method,
        request,
        options.mergedWith(
          CallOptions(metadata: {'authorization': 'Bearer $_token'}),
        ),
      );
    }
    return first;
  }
}

Future<void> _expectNoUnhandledErrors(Future<void> Function() body) async {
  final unhandled = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() {
    body().then(
      (_) {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!done.isCompleted) done.completeError(error, stackTrace);
      },
    );
  }, (error, _) => unhandled.add(error));
  await done.future;
  await Future<void>.delayed(const Duration(milliseconds: 20));
  expect(unhandled, isEmpty);
}

void main() {
  group('AsyncClientInterceptor with ClientHarness', () {
    test(
      'unary async interceptor injects metadata and forwards headers/trailers',
      () async {
        final harness = ClientHarness()
          ..interceptors = [
            _AsyncTokenInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              return 'secret-token';
            }),
          ]
          ..setUp();

        const requestValue = 17;
        const responseValue = 19;

        void handleRequest(StreamMessage message) {
          final data = validateDataMessage(message);
          expect(mockDecode(data.data), requestValue);

          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii(':status', '200'),
              Header.ascii('content-type', 'application/grpc'),
              Header.ascii('x-server-header', 'hello'),
            ]),
          );
          harness.headersWereSent = true;
          harness.sendResponseValue(responseValue);
          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii('grpc-status', '0'),
              Header.ascii('x-server-trailer', 'bye'),
            ], endStream: true),
          );
          harness.toClient.close();
        }

        final call = harness.client.unary(requestValue);
        final headersFuture = call.headers;
        final trailersFuture = call.trailers;

        await harness.runTest(
          clientCall: call,
          expectedResult: responseValue,
          expectedPath: '/Test/Unary',
          expectedCustomHeaders: {'authorization': 'Bearer secret-token'},
          serverHandlers: [handleRequest],
        );

        expect(await headersFuture, containsPair('x-server-header', 'hello'));
        expect(await trailersFuture, containsPair('x-server-trailer', 'bye'));

        harness.tearDown();
      },
    );

    test('unary interceptor works with AsyncClientInterceptor mixin', () async {
      final harness = ClientHarness()
        ..interceptors = [
          _MixinAsyncInterceptor(() async {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            return 'mixed-in';
          }),
        ]
        ..setUp();

      void handleRequest(StreamMessage message) {
        final data = validateDataMessage(message);
        expect(mockDecode(data.data), 42);
        harness
          ..sendResponseHeader()
          ..sendResponseValue(84)
          ..sendResponseTrailer();
      }

      await harness.runTest(
        clientCall: harness.client.unary(42),
        expectedResult: 84,
        expectedPath: '/Test/Unary',
        expectedCustomHeaders: {'x-mixin': 'mixed-in'},
        serverHandlers: [handleRequest],
      );

      harness.tearDown();
    });

    test(
      'direct ResponseFuture.async and ResponseStream.async in ClientInterceptor',
      () async {
        final harness = ClientHarness()
          ..interceptors = [
            _DirectAsyncFactoryInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return 'direct-token';
            }),
          ]
          ..setUp();

        void handleRequest(StreamMessage message) {
          final data = validateDataMessage(message);
          expect(mockDecode(data.data), 5);
          harness
            ..sendResponseHeader()
            ..sendResponseValue(10)
            ..sendResponseTrailer();
        }

        await harness.runTest(
          clientCall: harness.client.unary(5),
          expectedResult: 10,
          expectedPath: '/Test/Unary',
          expectedCustomHeaders: {'x-direct': 'direct-token'},
          serverHandlers: [handleRequest],
        );

        harness.tearDown();
      },
    );

    test(
      'streaming async interceptor injects metadata and forwards headers/trailers',
      () async {
        final harness = ClientHarness()
          ..interceptors = [
            _AsyncTokenInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              return 'stream-token';
            }),
          ]
          ..setUp();

        const requests = [1, 15, 7];
        const responses = [3, 17, 9];
        var index = 0;

        void handleRequest(StreamMessage message) {
          final data = validateDataMessage(message);
          expect(mockDecode(data.data), requests[index]);
          if (index == 0) {
            harness.toClient.add(
              HeadersStreamMessage([
                Header.ascii(':status', '200'),
                Header.ascii('content-type', 'application/grpc'),
                Header.ascii('x-stream-header', 'h1'),
              ]),
            );
            harness.headersWereSent = true;
          }
          harness.sendResponseValue(responses[index]);
          index++;
        }

        void handleDone() {
          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii('grpc-status', '0'),
              Header.ascii('x-stream-trailer', 't1'),
            ], endStream: true),
          );
          harness.toClient.close();
        }

        final stream = harness.client.bidirectional(
          Stream.fromIterable(requests),
        );
        final headersFuture = stream.headers;
        final trailersFuture = stream.trailers;

        await harness.runTest(
          clientCall: stream.toList(),
          expectedResult: responses,
          expectedPath: '/Test/Bidirectional',
          expectedCustomHeaders: {'authorization': 'Bearer stream-token'},
          serverHandlers: [handleRequest, handleRequest, handleRequest],
          doneHandler: handleDone,
        );

        expect(await headersFuture, containsPair('x-stream-header', 'h1'));
        expect(await trailersFuture, containsPair('x-stream-trailer', 't1'));

        harness.tearDown();
      },
    );

    test(
      'client-streaming (ResponseStream.single) works with async interceptor',
      () async {
        final harness = ClientHarness()
          ..interceptors = [
            _AsyncTokenInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              return 'client-stream-token';
            }),
          ]
          ..setUp();

        const requests = [2, 4, 6];
        var sum = 0;

        void handleRequest(StreamMessage message) {
          final data = validateDataMessage(message);
          sum += mockDecode(data.data);
        }

        void handleDone() {
          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii(':status', '200'),
              Header.ascii('content-type', 'application/grpc'),
              Header.ascii('x-cs-header', 'ok'),
            ]),
          );
          harness.headersWereSent = true;
          harness.sendResponseValue(sum);
          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii('grpc-status', '0'),
              Header.ascii('x-cs-trailer', 'done'),
            ], endStream: true),
          );
          harness.toClient.close();
        }

        final call = harness.client.clientStreaming(
          Stream.fromIterable(requests),
        );
        final headersFuture = call.headers;
        final trailersFuture = call.trailers;

        await harness.runTest(
          clientCall: call,
          expectedResult: 12,
          expectedPath: '/Test/ClientStreaming',
          expectedCustomHeaders: {
            'authorization': 'Bearer client-stream-token',
          },
          serverHandlers: [handleRequest, handleRequest, handleRequest],
          doneHandler: handleDone,
        );

        expect(await headersFuture, containsPair('x-cs-header', 'ok'));
        expect(await trailersFuture, containsPair('x-cs-trailer', 'done'));

        harness.tearDown();
      },
    );

    test(
      'chained sync and async interceptors preserve order (unary)',
      () async {
        final log = <String>[];
        final harness = ClientHarness()
          ..interceptors = [
            _RecordingSyncInterceptor('sync1', log),
            _RecordingAsyncInterceptor('async1', log),
            _RecordingSyncInterceptor('sync2', log),
            _RecordingAsyncInterceptor('async2', log),
          ]
          ..setUp();

        void handleRequest(StreamMessage message) {
          final data = validateDataMessage(message);
          expect(mockDecode(data.data), 7);
          harness
            ..sendResponseHeader()
            ..sendResponseValue(14)
            ..sendResponseTrailer();
        }

        await harness.runTest(
          clientCall: harness.client.unary(7),
          expectedResult: 14,
          expectedPath: '/Test/Unary',
          expectedCustomHeaders: {'x-trace': 'sync1,async1,sync2,async2'},
          serverHandlers: [handleRequest],
        );

        expect(log, ['sync1', 'async1', 'sync2', 'async2']);
        harness.tearDown();
      },
    );

    test(
      'chained sync and async interceptors preserve order (streaming)',
      () async {
        final log = <String>[];
        final harness = ClientHarness()
          ..interceptors = [
            _RecordingSyncInterceptor('sync1', log),
            _RecordingAsyncInterceptor('async1', log),
            _RecordingSyncInterceptor('sync2', log),
            _RecordingAsyncInterceptor('async2', log),
          ]
          ..setUp();

        void handleRequest(StreamMessage message) {
          final data = validateDataMessage(message);
          expect(mockDecode(data.data), 9);
          harness
            ..sendResponseHeader()
            ..sendResponseValue(18);
        }

        void handleDone() {
          harness.sendResponseTrailer();
        }

        await harness.runTest(
          clientCall: harness.client.serverStreaming(9).toList(),
          expectedResult: [18],
          expectedPath: '/Test/ServerStreaming',
          expectedCustomHeaders: {'x-trace': 'sync1,async1,sync2,async2'},
          serverHandlers: [handleRequest],
          doneHandler: handleDone,
        );

        expect(log, ['sync1', 'async1', 'sync2', 'async2']);
        harness.tearDown();
      },
    );

    test('async error before invoker prevents RPC from being sent', () async {
      await _expectNoUnhandledErrors(() async {
        final expectedError = const GrpcError.unauthenticated('token expired');
        final harness = ClientHarness()
          ..interceptors = [
            _AsyncTokenInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              throw expectedError;
            }),
          ]
          ..setUp();

        await expectLater(harness.client.unary(1), throwsA(expectedError));
        await expectLater(
          harness.client.serverStreaming(1).toList(),
          throwsA(expectedError),
        );

        harness.tearDown();
      });
    });

    test(
      'propagates error from invoker through async unary interceptor',
      () async {
        final harness = ClientHarness()
          ..interceptors = [
            _AsyncTokenInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return 'tok';
            }),
          ]
          ..setUp();

        void handleRequest(StreamMessage message) {
          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii(':status', '200'),
              Header.ascii('content-type', 'application/grpc'),
              Header.ascii('grpc-status', '${StatusCode.permissionDenied}'),
              Header.ascii('grpc-message', 'denied'),
            ], endStream: true),
          );
          harness.toClient.close();
        }

        await harness.runFailureTest(
          clientCall: harness.client.unary(1),
          expectedException: const GrpcError.permissionDenied('denied'),
          expectedPath: '/Test/Unary',
          expectedCustomHeaders: {'authorization': 'Bearer tok'},
          serverHandlers: [handleRequest],
        );

        harness.tearDown();
      },
    );

    test(
      'propagates error from invoker through async streaming interceptor',
      () async {
        final harness = ClientHarness()
          ..interceptors = [
            _AsyncTokenInterceptor(() async {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return 'tok';
            }),
          ]
          ..setUp();

        void handleRequest(StreamMessage message) {
          harness.toClient.add(
            HeadersStreamMessage([
              Header.ascii(':status', '200'),
              Header.ascii('content-type', 'application/grpc'),
              Header.ascii('grpc-status', '${StatusCode.internal}'),
              Header.ascii('grpc-message', 'boom'),
            ], endStream: true),
          );
          harness.toClient.close();
        }

        await harness.runFailureTest(
          clientCall: harness.client.serverStreaming(1).toList(),
          expectedException: const GrpcError.internal('boom'),
          expectedPath: '/Test/ServerStreaming',
          expectedCustomHeaders: {'authorization': 'Bearer tok'},
          serverHandlers: [handleRequest],
          expectDone: false,
        );

        harness.tearDown();
      },
    );

    test(
      'cancelling unary call after outer future resolves cancels inner ClientCall',
      () async {
        final tokenCompleter = Completer<String>();
        final harness = ClientHarness()
          ..interceptors = [_AsyncTokenInterceptor(() => tokenCompleter.future)]
          ..setUp();

        final call = harness.client.unary(1);
        tokenCompleter.complete('tok');
        // Wait for inner ClientCall to be created.
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final headersFuture = call.headers;
        final trailersFuture = call.trailers;
        final callFailure = expectLater(
          call,
          throwsA(
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.cancelled,
            ),
          ),
        );

        await call.cancel();

        expect(await headersFuture, isEmpty);
        expect(await trailersFuture, isEmpty);
        await callFailure;

        harness.tearDown();
      },
    );

    test(
      'cancelling streaming call after outer future resolves cancels inner ClientCall',
      () async {
        final tokenCompleter = Completer<String>();
        final harness = ClientHarness()
          ..interceptors = [_AsyncTokenInterceptor(() => tokenCompleter.future)]
          ..setUp();

        final stream = harness.client.serverStreaming(1);
        tokenCompleter.complete('tok');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final headersFuture = stream.headers;
        final trailersFuture = stream.trailers;
        final errors = <Object>[];
        final done = Completer<void>();
        final sub = stream.listen(
          (_) {},
          onError: errors.add,
          onDone: done.complete,
        );

        await stream.cancel();
        await done.future;
        await sub.cancel();

        expect(await headersFuture, isEmpty);
        expect(await trailersFuture, isEmpty);
        expect(
          errors,
          contains(
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.cancelled,
            ),
          ),
        );

        harness.tearDown();
      },
    );
  });

  group('ResponseFuture.async', () {
    test('forwards value, headers, and trailers', () async {
      final outer = Completer<ResponseFuture<int>>();
      final wrapped = ResponseFuture.async(() => outer.future);

      final headersBefore = wrapped.headers;
      final trailersBefore = wrapped.trailers;

      final inner = _SpyResponseFuture<int>();
      outer.complete(inner);
      inner.completeValue(99, headers: {'h': '1'}, trailers: {'t': '2'});

      expect(await wrapped, 99);
      expect(await headersBefore, {'h': '1'});
      expect(await trailersBefore, {'t': '2'});
      expect(await wrapped.headers, {'h': '1'});
      expect(await wrapped.trailers, {'t': '2'});
    });

    test('returns inner ResponseFuture directly when synchronous', () {
      final inner = _SpyResponseFuture<int>();
      final wrapped = ResponseFuture.async(() => inner);
      expect(identical(wrapped, inner), isTrue);
      inner.completeValue(1);
    });

    test('captures synchronous throw without unhandled errors', () async {
      await _expectNoUnhandledErrors(() async {
        final expectedError = const GrpcError.unauthenticated('sync failure');
        final wrapped = ResponseFuture<int>.async(() => throw expectedError);
        await expectLater(wrapped, throwsA(expectedError));
        await expectLater(wrapped.headers, throwsA(expectedError));
        await expectLater(wrapped.trailers, throwsA(expectedError));
      });
    });

    test(
      'propagates outer future error without unhandled errors when headers/trailers are not accessed',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseFuture<int>>();
          final wrapped = ResponseFuture.async(() => outer.future);

          final expectedError = const GrpcError.unauthenticated('no token');
          outer.completeError(expectedError, StackTrace.current);

          await expectLater(wrapped, throwsA(expectedError));
        });
      },
    );

    test(
      'propagates outer future error to headers and trailers when accessed before or after failure',
      () async {
        final outer = Completer<ResponseFuture<int>>();
        final wrapped = ResponseFuture.async(() => outer.future);

        final headersBefore = wrapped.headers;
        final expectedError = StateError('token fetch failed');
        final headersFailure = expectLater(
          headersBefore,
          throwsA(expectedError),
        );
        outer.completeError(expectedError, StackTrace.current);

        await expectLater(wrapped, throwsA(expectedError));
        await headersFailure;
        // Accessing trailers after outer error should also report the error.
        await expectLater(wrapped.trailers, throwsA(expectedError));
      },
    );

    test(
      'cancel before outer future resolves completes with cancelled and cancels inner upon resolution',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseFuture<int>>();
          final wrapped = ResponseFuture.async(() => outer.future);

          final headersFuture = wrapped.headers;
          final trailersFuture = wrapped.trailers;
          final wrappedFailure = expectLater(
            wrapped,
            throwsA(
              isA<GrpcError>().having(
                (e) => e.code,
                'code',
                StatusCode.cancelled,
              ),
            ),
          );

          await wrapped.cancel();

          expect(await headersFuture, isEmpty);
          expect(await trailersFuture, isEmpty);
          await wrappedFailure;

          // Outer future resolves later: inner must be cancelled immediately
          // without leaking an unhandled cancellation error.
          final inner = _SpyResponseFuture<int>();
          outer.complete(inner);
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(inner.cancelled, isTrue);
          expect(inner.cancelCount, 1);
        });
      },
    );

    test(
      'outer future error after cancel does not leak unhandled errors',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseFuture<int>>();
          final wrapped = ResponseFuture.async(() => outer.future);

          final wrappedFailure = expectLater(
            wrapped,
            throwsA(
              isA<GrpcError>().having(
                (e) => e.code,
                'code',
                StatusCode.cancelled,
              ),
            ),
          );
          await wrapped.cancel();
          await wrappedFailure;

          outer.completeError(StateError('late failure'));
        });
      },
    );

    test('supports async retry on error (issue #745 pattern)', () async {
      final interceptor = _RetryingAuthInterceptor();
      final method = ClientMethod<int, int>(
        '/Test/Retry',
        mockEncode,
        mockDecode,
      );
      var callCount = 0;
      final seenAuth = <String?>[];

      ResponseFuture<int> fakeInvoker(
        ClientMethod<int, int> m,
        int request,
        CallOptions options,
      ) {
        callCount++;
        seenAuth.add(options.metadata['authorization']);
        final spy = _SpyResponseFuture<int>();
        if (callCount == 1) {
          Future<void>.microtask(() {
            spy._headersCompleter.complete(const {});
            spy._trailersCompleter.complete(const {});
            spy._completer.completeError(
              const GrpcError.unauthenticated('expired'),
            );
          });
        } else {
          Future<void>.microtask(() {
            spy.completeValue(
              request * 2,
              headers: {'x-attempt': '2'},
              trailers: {'x-ok': 'true'},
            );
          });
        }
        return spy;
      }

      final response = interceptor.interceptUnary<int, int>(
        method,
        21,
        CallOptions(),
        fakeInvoker,
      );

      expect(await response, 42);
      expect(await response.headers, {'x-attempt': '2'});
      expect(await response.trailers, {'x-ok': 'true'});
      expect(interceptor.refreshCount, 1);
      expect(seenAuth, ['Bearer expired-token', 'Bearer fresh-token']);
    });

    test('cancel propagates through nested ResponseFuture.async', () async {
      final outer1 = Completer<ResponseFuture<int>>();
      final outer2 = Completer<ResponseFuture<int>>();
      final wrapped2 = ResponseFuture.async(() => outer2.future);
      final wrapped1 = ResponseFuture.async(() => outer1.future);

      await wrapped1.cancel();
      await expectLater(
        wrapped1,
        throwsA(
          isA<GrpcError>().having((e) => e.code, 'code', StatusCode.cancelled),
        ),
      );

      final inner = _SpyResponseFuture<int>();
      outer1.complete(wrapped2);
      outer2.complete(inner);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(inner.cancelled, isTrue);
    });
  });

  group('ResponseStream.async', () {
    test('forwards data, headers, and trailers', () async {
      final outer = Completer<ResponseStream<int>>();
      final wrapped = ResponseStream.async(() => outer.future);

      final headersBefore = wrapped.headers;
      final trailersBefore = wrapped.trailers;
      final itemsFuture = wrapped.toList();

      final inner = _SpyResponseStream<int>();
      outer.complete(inner);
      await Future<void>.delayed(Duration.zero);

      inner
        ..completeHeaders({'h': 'stream-h'})
        ..add(1)
        ..add(2)
        ..add(3)
        ..completeTrailers({'t': 'stream-t'});
      await inner.close();

      expect(await itemsFuture, [1, 2, 3]);
      expect(await headersBefore, {'h': 'stream-h'});
      expect(await trailersBefore, {'t': 'stream-t'});
    });

    test('returns inner ResponseStream directly when synchronous', () {
      final inner = _SpyResponseStream<int>();
      final wrapped = ResponseStream.async(() => inner);
      expect(identical(wrapped, inner), isTrue);
      unawaited(inner.close());
    });

    test('captures synchronous throw without unhandled errors', () async {
      await _expectNoUnhandledErrors(() async {
        final expectedError = const GrpcError.unauthenticated('sync failure');
        final wrapped = ResponseStream<int>.async(() => throw expectedError);
        await expectLater(wrapped.toList(), throwsA(expectedError));
        await expectLater(wrapped.headers, throwsA(expectedError));
        await expectLater(wrapped.trailers, throwsA(expectedError));
      });
    });

    test(
      'propagates outer future error without unhandled errors when headers/trailers are not accessed',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseStream<int>>();
          final wrapped = ResponseStream.async(() => outer.future);

          final expectedError = const GrpcError.unauthenticated('no token');
          outer.completeError(expectedError, StackTrace.current);

          await expectLater(wrapped.toList(), throwsA(expectedError));
        });
      },
    );

    test(
      'propagates outer future error to headers and trailers when accessed',
      () async {
        final outer = Completer<ResponseStream<int>>();
        final wrapped = ResponseStream.async(() => outer.future);

        final headersBefore = wrapped.headers;
        final expectedError = StateError('stream setup failed');
        final headersFailure = expectLater(
          headersBefore,
          throwsA(expectedError),
        );
        outer.completeError(expectedError, StackTrace.current);

        await expectLater(wrapped.toList(), throwsA(expectedError));
        await headersFailure;
        await expectLater(wrapped.trailers, throwsA(expectedError));
      },
    );

    test(
      'explicit cancel before outer future resolves emits cancelled and cancels inner upon resolution',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseStream<int>>();
          final wrapped = ResponseStream.async(() => outer.future);

          final headersFuture = wrapped.headers;
          final trailersFuture = wrapped.trailers;
          final listFailure = expectLater(
            wrapped.toList(),
            throwsA(
              isA<GrpcError>().having(
                (e) => e.code,
                'code',
                StatusCode.cancelled,
              ),
            ),
          );

          await wrapped.cancel();

          expect(await headersFuture, isEmpty);
          expect(await trailersFuture, isEmpty);
          await listFailure;

          final inner = _SpyResponseStream<int>();
          outer.complete(inner);
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(inner.cancelled, isTrue);
        });
      },
    );

    test(
      'subscription cancel before outer future resolves cancels inner upon resolution',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseStream<int>>();
          final wrapped = ResponseStream.async(() => outer.future);

          final headersFuture = wrapped.headers;
          final trailersFuture = wrapped.trailers;
          final sub = wrapped.listen((_) {});

          await sub.cancel();

          expect(await headersFuture, isEmpty);
          expect(await trailersFuture, isEmpty);

          final inner = _SpyResponseStream<int>();
          outer.complete(inner);
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(inner.cancelled, isTrue);
        });
      },
    );

    test(
      'pause before outer future resolves is forwarded to inner stream',
      () async {
        final outer = Completer<ResponseStream<int>>();
        final wrapped = ResponseStream.async(() => outer.future);

        final received = <int>[];
        final done = Completer<void>();
        final sub = wrapped.listen(received.add, onDone: done.complete);
        sub.pause();

        final inner = _SpyResponseStream<int>();
        outer.complete(inner);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(inner.paused, isTrue);
        inner.add(1);
        inner.add(2);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(received, isEmpty);

        sub.resume();
        await inner.close();
        await done.future;

        expect(received, [1, 2]);
        await sub.cancel();
      },
    );

    test(
      'ResponseStream.single cancels inner when cancelled before outer future resolves',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseStream<int>>();
          final wrapped = ResponseStream.async(() => outer.future);
          final singleFuture = wrapped.single;

          final singleFailure = expectLater(
            singleFuture,
            throwsA(
              isA<GrpcError>().having(
                (e) => e.code,
                'code',
                StatusCode.cancelled,
              ),
            ),
          );
          await singleFuture.cancel();
          await singleFailure;

          final inner = _SpyResponseStream<int>();
          outer.complete(inner);
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(inner.cancelled, isTrue);
        });
      },
    );

    test(
      'ResponseStream.single propagates outer future error without unhandled errors',
      () async {
        await _expectNoUnhandledErrors(() async {
          final outer = Completer<ResponseStream<int>>();
          final wrapped = ResponseStream.async(() => outer.future);
          final singleFuture = wrapped.single;

          final expectedError = const GrpcError.unauthenticated('denied');
          outer.completeError(expectedError, StackTrace.current);

          await expectLater(singleFuture, throwsA(expectedError));
        });
      },
    );
  });

  group('AsyncClientInterceptor default pass-through', () {
    test(
      'unoverridden interceptStreaming returns inner ResponseStream directly',
      () {
        final interceptor = _UnaryOnlyAsyncInterceptor();
        final method = ClientMethod<int, int>(
          '/Test/S',
          mockEncode,
          mockDecode,
        );
        final inner = _SpyResponseStream<int>();

        final result = interceptor.interceptStreaming<int, int>(
          method,
          const Stream.empty(),
          CallOptions(),
          (_, _, _) => inner,
        );

        expect(identical(result, inner), isTrue);
        unawaited(inner.close());
      },
    );

    test(
      'unoverridden interceptUnary returns inner ResponseFuture directly',
      () {
        final interceptor = _StreamingOnlyAsyncInterceptor();
        final method = ClientMethod<int, int>(
          '/Test/U',
          mockEncode,
          mockDecode,
        );
        final inner = _SpyResponseFuture<int>();

        final result = interceptor.interceptUnary<int, int>(
          method,
          1,
          CallOptions(),
          (_, _, _) => inner,
        );

        expect(identical(result, inner), isTrue);
        inner.completeValue(1);
      },
    );
  });
}
