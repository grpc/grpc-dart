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

@TestOn('vm')
library;

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:grpc/grpc.dart';
import 'package:grpc/src/client/call.dart'
    show WebCallOptions, copyCallOptionsForAttempt;
import 'package:grpc/src/client/channel.dart' as base;
import 'package:grpc/src/client/connection.dart';
import 'package:grpc/src/client/retry.dart';
import 'package:grpc/src/client/transport/transport.dart';
import 'package:test/test.dart';

/// Deterministic [Random] returning a fixed sequence of [nextDouble] values.
class _FixedRandom implements Random {
  final List<double> _values;
  var _index = 0;

  _FixedRandom(this._values);

  @override
  double nextDouble() {
    final value = _values[_index % _values.length];
    _index++;
    return value;
  }

  @override
  bool nextBool() => nextDouble() >= 0.5;

  @override
  int nextInt(int max) => (nextDouble() * max).floor().clamp(0, max - 1);
}

/// In-memory transport stream for deterministic `fakeAsync` tests.
class _FakeTransportStream implements GrpcTransportStream {
  final StreamController<GrpcMessage> incoming = StreamController();
  final StreamController<List<int>> outgoing = StreamController();
  final List<List<int>> receivedPayloads = [];
  bool terminated = false;

  _FakeTransportStream() {
    outgoing.stream.listen(receivedPayloads.add);
  }

  @override
  Stream<GrpcMessage> get incomingMessages => incoming.stream;

  @override
  StreamSink<List<int>> get outgoingMessages => outgoing.sink;

  @override
  Future<void> terminate() async {
    terminated = true;
    unawaited(incoming.close());
    unawaited(outgoing.close());
  }
}

class _RecordedRequest {
  final String path;
  final Duration? timeout;
  final Map<String, String> metadata;
  final CallOptions? callOptions;
  final _FakeTransportStream stream;

  _RecordedRequest({
    required this.path,
    required this.timeout,
    required this.metadata,
    required this.callOptions,
    required this.stream,
  });
}

class _FakeConnection implements ClientConnection {
  final void Function(_RecordedRequest request, int attemptIndex) onRequest;
  final List<_RecordedRequest> requests = [];

  _FakeConnection(this.onRequest);

  @override
  String get authority => 'fake';

  @override
  String get scheme => 'http';

  @override
  void dispatchCall(ClientCall call) {
    call.onConnectionReady(this);
  }

  @override
  GrpcTransportStream makeRequest(
    String path,
    Duration? timeout,
    Map<String, String> metadata,
    ErrorHandler onError, {
    CallOptions? callOptions,
  }) {
    final stream = _FakeTransportStream();
    final recorded = _RecordedRequest(
      path: path,
      timeout: timeout,
      metadata: Map<String, String>.of(metadata),
      callOptions: callOptions,
      stream: stream,
    );
    requests.add(recorded);
    onRequest(recorded, requests.length);
    return stream;
  }

  @override
  set onStateChanged(void Function(ConnectionState) cb) {}

  @override
  Future<void> shutdown() async {}

  @override
  Future<void> terminate() async {}
}

class _FakeChannel extends base.ClientChannelBase {
  final _FakeConnection connection;

  _FakeChannel(this.connection);

  @override
  ClientConnection createConnection() => connection;
}

class _RetryTestClient extends Client {
  static final _$unary = ClientMethod<int, int>(
    '/retry.TestService/Unary',
    (int v) => [v],
    (List<int> b) => b[0],
  );
  static final _$serverStream = ClientMethod<int, int>(
    '/retry.TestService/ServerStream',
    (int v) => [v],
    (List<int> b) => b[0],
  );
  static final _$clientStream = ClientMethod<int, int>(
    '/retry.TestService/ClientStream',
    (int v) => [v],
    (List<int> b) => b[0],
  );

  _RetryTestClient(super.channel, {super.options, super.interceptors});

  ResponseFuture<int> unary(int request, {CallOptions? options}) =>
      $createUnaryCall(_$unary, request, options: options);

  ResponseStream<int> serverStream(int request, {CallOptions? options}) =>
      $createStreamingCall(
        _$serverStream,
        Stream.fromIterable([request]),
        options: options,
      );

  ResponseFuture<int> clientStream(
    Stream<int> requests, {
    CallOptions? options,
  }) => $createStreamingCall(_$clientStream, requests, options: options).single;
}

class _RetryTestService extends Service {
  Future<int> Function(ServiceCall call, int request)? onUnary;
  Stream<int> Function(ServiceCall call, int request)? onServerStream;
  Future<int> Function(ServiceCall call, Stream<int> requests)? onClientStream;

  @override
  String get $name => 'retry.TestService';

  _RetryTestService() {
    $addMethod(
      ServiceMethod<int, int>(
        'Unary',
        (ServiceCall call, Future<int> request) async {
          final value = await request;
          return onUnary!(call, value);
        },
        false,
        false,
        (List<int> b) => b[0],
        (int v) => [v],
      ),
    );
    $addMethod(
      ServiceMethod<int, int>(
        'ServerStream',
        (ServiceCall call, Future<int> request) async* {
          final value = await request;
          yield* onServerStream!(call, value);
        },
        false,
        true,
        (List<int> b) => b[0],
        (int v) => [v],
      ),
    );
    $addMethod(
      ServiceMethod<int, int>(
        'ClientStream',
        (ServiceCall call, Stream<int> requests) =>
            onClientStream!(call, requests),
        true,
        false,
        (List<int> b) => b[0],
        (int v) => [v],
      ),
    );
  }
}

class _PerMethodRetryInterceptor extends ClientInterceptor {
  final Map<String, RetryPolicy> policies;

  _PerMethodRetryInterceptor(this.policies);

  @override
  ResponseFuture<R> interceptUnary<Q, R>(
    ClientMethod<Q, R> method,
    Q request,
    CallOptions options,
    ClientUnaryInvoker<Q, R> invoker,
  ) {
    final policy = policies[method.path];
    if (policy != null) {
      options = options.mergedWith(CallOptions(retryPolicy: policy));
    }
    return invoker(method, request, options);
  }
}

void main() {
  group('RetryPolicy', () {
    test('supports const construction and sensible defaults', () {
      const policy = RetryPolicy();
      expect(policy.maxAttempts, 5);
      expect(policy.initialBackoff, const Duration(milliseconds: 100));
      expect(policy.maxBackoff, const Duration(seconds: 10));
      expect(policy.backoffMultiplier, 2.0);
      expect(policy.retryableStatusCodes, {StatusCode.unavailable});
      expect(policy.random, isNull);
      expect(policy.isEnabled, isTrue);

      const disabled = RetryPolicy.none;
      expect(disabled.maxAttempts, 1);
      expect(disabled.isEnabled, isFalse);

      const emptyCodes = RetryPolicy(
        maxAttempts: 3,
        retryableStatusCodes: <int>{},
      );
      expect(emptyCodes.isEnabled, isFalse);
    });

    test('computes exponential maxBackoffForAttempt with capping', () {
      const policy = RetryPolicy(
        maxAttempts: 10,
        initialBackoff: Duration(milliseconds: 100),
        maxBackoff: Duration(milliseconds: 350),
        backoffMultiplier: 2.0,
      );

      expect(policy.maxBackoffForAttempt(1), const Duration(milliseconds: 100));
      expect(policy.maxBackoffForAttempt(2), const Duration(milliseconds: 200));
      expect(policy.maxBackoffForAttempt(3), const Duration(milliseconds: 350));
      expect(
        policy.maxBackoffForAttempt(1000),
        const Duration(milliseconds: 350),
      );
      expect(() => policy.maxBackoffForAttempt(0), throwsRangeError);
    });

    test(
      'handles initialBackoff larger than maxBackoff and zero durations',
      () {
        const clamped = RetryPolicy(
          initialBackoff: Duration(seconds: 5),
          maxBackoff: Duration(seconds: 1),
        );
        expect(clamped.maxBackoffForAttempt(1), const Duration(seconds: 1));

        const zero = RetryPolicy(
          initialBackoff: Duration.zero,
          maxBackoff: Duration(seconds: 1),
        );
        expect(zero.maxBackoffForAttempt(1), Duration.zero);
        expect(zero.nextBackoff(1), Duration.zero);
      },
    );

    test('applies uniform jitter in [0, upperBound] using Random', () {
      final policy = RetryPolicy(
        initialBackoff: const Duration(milliseconds: 100),
        maxBackoff: const Duration(milliseconds: 500),
        backoffMultiplier: 2.0,
        random: _FixedRandom([0.0, 0.5, 1.0]),
      );

      expect(policy.nextBackoff(1), Duration.zero);
      expect(policy.nextBackoff(2), const Duration(milliseconds: 100));
      expect(policy.nextBackoff(3), const Duration(milliseconds: 400));
    });

    test('implements value equality, hashCode, and toString', () {
      final p1 = RetryPolicy(
        maxAttempts: 4,
        initialBackoff: const Duration(milliseconds: 50),
        maxBackoff: const Duration(seconds: 2),
        backoffMultiplier: 1.5,
        retryableStatusCodes: {StatusCode.unavailable, StatusCode.aborted},
      );
      final p2 = RetryPolicy(
        maxAttempts: 4,
        initialBackoff: const Duration(milliseconds: 50),
        maxBackoff: const Duration(seconds: 2),
        backoffMultiplier: 1.5,
        retryableStatusCodes: {StatusCode.aborted, StatusCode.unavailable},
      );
      final p3 = RetryPolicy(
        maxAttempts: 3,
        initialBackoff: const Duration(milliseconds: 50),
        maxBackoff: const Duration(seconds: 2),
        backoffMultiplier: 1.5,
        retryableStatusCodes: {StatusCode.unavailable, StatusCode.aborted},
      );

      expect(p1, equals(p2));
      expect(p1.hashCode, equals(p2.hashCode));
      expect(p1, isNot(equals(p3)));
      expect(p1.toString(), contains('maxAttempts: 4'));
    });

    test(
      'copyCallOptionsForAttempt preserves WebCallOptions and clears policy',
      () {
        const policy = RetryPolicy(maxAttempts: 3);
        final webOptions = WebCallOptions(
          metadata: {'x-a': '1'},
          timeout: const Duration(seconds: 5),
          bypassCorsPreflight: true,
          withCredentials: true,
          retryPolicy: policy,
        );
        final copied =
            copyCallOptionsForAttempt(
                  webOptions,
                  metadata: {'x-a': '1', 'grpc-previous-rpc-attempts': '1'},
                  timeout: const Duration(seconds: 3),
                )
                as WebCallOptions;

        expect(copied.retryPolicy, isNull);
        expect(copied.bypassCorsPreflight, isTrue);
        expect(copied.withCredentials, isTrue);
        expect(copied.timeout, const Duration(seconds: 3));
        expect(copied.metadata['grpc-previous-rpc-attempts'], '1');
      },
    );
  });

  group('parseRetryPushback', () {
    test('returns none when header is absent', () {
      expect(parseRetryPushback(null), isA<RetryPushbackNone>());
      expect(parseRetryPushback(const {}), isA<RetryPushbackNone>());
      expect(
        parseRetryPushback(const {'other': '1'}),
        isA<RetryPushbackNone>(),
      );
    });

    test('parses non-negative integer milliseconds', () {
      final zero = parseRetryPushback(const {'grpc-retry-pushback-ms': '0'});
      expect(zero, isA<RetryPushbackDelay>());
      expect((zero as RetryPushbackDelay).delay, Duration.zero);

      final delay = parseRetryPushback(const {'grpc-retry-pushback-ms': '250'});
      expect(delay, isA<RetryPushbackDelay>());
      expect(
        (delay as RetryPushbackDelay).delay,
        const Duration(milliseconds: 250),
      );

      final mixedCase = parseRetryPushback(const {
        'Grpc-Retry-Pushback-Ms': '42',
      });
      expect(mixedCase, isA<RetryPushbackDelay>());
      expect(
        (mixedCase as RetryPushbackDelay).delay,
        const Duration(milliseconds: 42),
      );
    });

    test('returns stop for negative or unparseable values', () {
      for (final invalid in [
        '-1',
        '-100',
        '',
        'abc',
        '10.5',
        '+10',
        ' 10 ',
        '10ms',
        '999999999999999999999999999999',
      ]) {
        expect(
          parseRetryPushback({'grpc-retry-pushback-ms': invalid}),
          isA<RetryPushbackStop>(),
          reason: 'Expected stop for "$invalid"',
        );
      }
    });
  });

  group('Deterministic fakeAsync retry scheduling', () {
    void sendTrailersOnlyError(
      _FakeTransportStream stream,
      int statusCode, {
      Map<String, String> extraTrailers = const {},
    }) {
      stream.incoming.add(
        GrpcMetadata({
          ':status': '200',
          'content-type': 'application/grpc',
          'grpc-status': '$statusCode',
          ...extraTrailers,
        }, endStream: true),
      );
      unawaited(stream.incoming.close());
    }

    void sendSuccessResponse(_FakeTransportStream stream, int value) {
      stream.incoming.add(
        GrpcMetadata({':status': '200', 'content-type': 'application/grpc'}),
      );
      stream.incoming.add(GrpcData([value], isCompressed: false));
      stream.incoming.add(GrpcMetadata({'grpc-status': '0'}, endStream: true));
      unawaited(stream.incoming.close());
    }

    test('schedules exponential backoff delays and resets after pushback', () {
      fakeAsync((async) {
        final attemptTimes = <Duration>[];
        final start = async.getClock(DateTime(2026)).now();

        final connection = _FakeConnection((req, attempt) {
          attemptTimes.add(async.getClock(start).now().difference(start));
          if (attempt == 1) {
            // Normal backoff #1: 100ms * 1.0 = 100ms.
            sendTrailersOnlyError(req.stream, StatusCode.unavailable);
          } else if (attempt == 2) {
            // Positive pushback overrides backoff (350ms, even > maxBackoff 300ms)
            // and resets exponential backoff counter.
            sendTrailersOnlyError(
              req.stream,
              StatusCode.unavailable,
              extraTrailers: {'grpc-retry-pushback-ms': '350'},
            );
          } else if (attempt == 3) {
            // Backoff counter was reset, so next delay uses initialBackoff (100ms).
            sendTrailersOnlyError(req.stream, StatusCode.unavailable);
          } else {
            sendSuccessResponse(req.stream, 77);
          }
        });

        final client = _RetryTestClient(_FakeChannel(connection));
        final received = <int>[];
        final sub = client
            .serverStream(
              1,
              options: CallOptions(
                retryPolicy: RetryPolicy(
                  maxAttempts: 5,
                  initialBackoff: const Duration(milliseconds: 100),
                  maxBackoff: const Duration(milliseconds: 300),
                  backoffMultiplier: 2.0,
                  random: _FixedRandom([1.0]),
                ),
              ),
            )
            .listen(received.add);

        async.flushMicrotasks();
        expect(attemptTimes, [Duration.zero]);

        async.elapse(const Duration(milliseconds: 99));
        expect(attemptTimes.length, 1);

        async.elapse(const Duration(milliseconds: 1));
        expect(attemptTimes.length, 2);
        expect(
          connection.requests[1].metadata['grpc-previous-rpc-attempts'],
          '1',
        );

        // Pushback is 350ms (larger than maxBackoff 300ms).
        async.elapse(const Duration(milliseconds: 349));
        expect(attemptTimes.length, 2);

        async.elapse(const Duration(milliseconds: 1));
        expect(attemptTimes.length, 3);
        expect(
          connection.requests[2].metadata['grpc-previous-rpc-attempts'],
          '2',
        );

        // Exponential backoff was reset to initialBackoff (100ms).
        async.elapse(const Duration(milliseconds: 99));
        expect(attemptTimes.length, 3);

        async.elapse(const Duration(milliseconds: 1));
        expect(attemptTimes.length, 4);
        expect(received, [77]);
        expect(
          connection.requests[3].metadata['grpc-previous-rpc-attempts'],
          '3',
        );
        unawaited(sub.cancel());
      });
    });

    test(
      'shrinks remaining timeout per attempt and never sleeps past deadline',
      () {
        fakeAsync((async) {
          final connection = _FakeConnection((req, attempt) {
            if (attempt == 1) {
              // Fails after 40ms. Remaining deadline = 260ms. Backoff = 100ms.
              Timer(const Duration(milliseconds: 40), () {
                sendTrailersOnlyError(req.stream, StatusCode.unavailable);
              });
            } else if (attempt == 2) {
              // Attempt 2 starts at t=140ms (remaining = 160ms).
              // Fails immediately with backoff 200ms > 160ms remaining ->
              // must stop immediately without sleeping past t=300ms!
              sendTrailersOnlyError(req.stream, StatusCode.unavailable);
            }
          });

          final client = _RetryTestClient(_FakeChannel(connection));
          Object? caught;
          client
              .unary(
                1,
                options: CallOptions(
                  timeout: const Duration(milliseconds: 300),
                  retryPolicy: RetryPolicy(
                    maxAttempts: 5,
                    initialBackoff: const Duration(milliseconds: 100),
                    maxBackoff: const Duration(seconds: 5),
                    backoffMultiplier: 2.0,
                    random: _FixedRandom([1.0]),
                  ),
                ),
              )
              .catchError((Object e) {
                caught = e;
                return -1;
              });

          async.elapse(const Duration(milliseconds: 140));
          expect(connection.requests.length, 2);
          expect(
            connection.requests[0].timeout,
            const Duration(milliseconds: 300),
          );
          expect(
            connection.requests[1].timeout,
            const Duration(milliseconds: 160),
          );
          expect(
            caught,
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.unavailable,
            ),
          );
          // No pending backoff or timeout timers should remain.
          expect(async.pendingTimers, isEmpty);
        });
      },
    );

    test('cancels pending backoff timer immediately on client cancel', () {
      fakeAsync((async) {
        final connection = _FakeConnection((req, attempt) {
          sendTrailersOnlyError(req.stream, StatusCode.unavailable);
        });

        final client = _RetryTestClient(_FakeChannel(connection));
        final call = client.unary(
          1,
          options: CallOptions(
            retryPolicy: RetryPolicy(
              maxAttempts: 5,
              initialBackoff: const Duration(seconds: 10),
              maxBackoff: const Duration(seconds: 10),
              random: _FixedRandom([1.0]),
            ),
          ),
        );

        Object? caught;
        Map<String, String>? headers;
        Map<String, String>? trailers;
        call.catchError((Object e) {
          caught = e;
          return -1;
        });
        call.headers.then((h) => headers = h);
        call.trailers.then((t) => trailers = t);

        async.flushMicrotasks();
        expect(connection.requests.length, 1);
        expect(async.pendingTimers.length, 1);

        async.elapse(const Duration(milliseconds: 50));
        call.cancel();
        async.flushMicrotasks();

        expect(async.pendingTimers, isEmpty);
        expect(connection.requests.length, 1);
        expect(
          caught,
          isA<GrpcError>().having((e) => e.code, 'code', StatusCode.cancelled),
        );
        expect(headers, isEmpty);
        expect(trailers, isEmpty);
      });
    });

    test('commits streaming call when request buffer limit is exceeded', () {
      fakeAsync((async) {
        final connection = _FakeConnection((req, attempt) {
          // Wait until client finishes sending, then fail with UNAVAILABLE.
          Timer(const Duration(milliseconds: 10), () {
            sendTrailersOnlyError(req.stream, StatusCode.unavailable);
          });
        });

        final client = _RetryTestClient(_FakeChannel(connection));
        final requestStream = Stream<int>.fromIterable(
          List<int>.generate(1100, (i) => i % 255),
        );
        Object? caught;
        client
            .clientStream(
              requestStream,
              options: CallOptions(
                retryPolicy: RetryPolicy(
                  maxAttempts: 3,
                  initialBackoff: Duration.zero,
                ),
              ),
            )
            .catchError((Object e) {
              caught = e;
              return -1;
            });

        async.elapse(const Duration(milliseconds: 50));
        // Because >1024 request messages were sent before server responded,
        // the call was committed and must not retry.
        expect(connection.requests.length, 1);
        expect(
          caught,
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            StatusCode.unavailable,
          ),
        );
      });
    });
  });

  group('Loopback integration tests', () {
    late Server server;
    late _RetryTestService service;
    late ClientChannel channel;

    setUp(() async {
      service = _RetryTestService();
      server = Server.create(services: [service]);
      await server.serve(address: 'localhost', port: 0);
      channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
    });

    tearDown(() async {
      await channel.shutdown();
      await server.shutdown();
    });

    test('retries are disabled by default', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        throw GrpcError.unavailable('transient');
      };

      final client = _RetryTestClient(channel);
      await expectLater(
        client.unary(42),
        throwsA(
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            StatusCode.unavailable,
          ),
        ),
      );
      expect(attempts, 1);
    });

    test(
      'unary retries on UNAVAILABLE, sends previous-attempts header, and succeeds',
      () async {
        final seenPreviousAttempts = <String?>[];
        service.onUnary = (call, request) async {
          seenPreviousAttempts.add(
            call.clientMetadata?['grpc-previous-rpc-attempts'],
          );
          if (seenPreviousAttempts.length < 3) {
            call.trailers!['x-attempt'] = '${seenPreviousAttempts.length}';
            throw GrpcError.unavailable('try again');
          }
          call.headers!['x-server-attempt'] = '3';
          call.trailers!['x-server-trailer'] = 'ok';
          return request + 1;
        };

        final client = _RetryTestClient(channel);
        final call = client.unary(
          41,
          options: CallOptions(
            retryPolicy: const RetryPolicy(
              maxAttempts: 4,
              initialBackoff: Duration(milliseconds: 5),
              maxBackoff: Duration(milliseconds: 20),
            ),
          ),
        );

        expect(await call, 42);
        expect(seenPreviousAttempts, [null, '1', '2']);
        expect((await call.headers)['x-server-attempt'], '3');
        expect((await call.trailers)['x-server-trailer'], 'ok');
      },
    );

    test('non-retryable error fails immediately without retry', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        throw GrpcError.invalidArgument('bad request');
      };

      final client = _RetryTestClient(channel);
      await expectLater(
        client.unary(
          1,
          options: CallOptions(
            retryPolicy: const RetryPolicy(
              maxAttempts: 5,
              initialBackoff: Duration(milliseconds: 1),
            ),
          ),
        ),
        throwsA(
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            StatusCode.invalidArgument,
          ),
        ),
      );
      expect(attempts, 1);
    });

    test('respects custom retryableStatusCodes', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        if (attempts < 3) {
          throw GrpcError.resourceExhausted('quota');
        }
        return request * 2;
      };

      final client = _RetryTestClient(channel);
      final result = await client.unary(
        10,
        options: CallOptions(
          retryPolicy: const RetryPolicy(
            maxAttempts: 4,
            initialBackoff: Duration(milliseconds: 1),
            retryableStatusCodes: {StatusCode.resourceExhausted},
          ),
        ),
      );
      expect(result, 20);
      expect(attempts, 3);
    });

    test(
      'respects maxAttempts and surfaces final attempt error and trailers',
      () async {
        var attempts = 0;
        service.onUnary = (call, request) async {
          attempts++;
          throw GrpcError.custom(
            StatusCode.unavailable,
            'failed attempt $attempts',
            null,
            null,
            {'x-failed-attempt': '$attempts'},
          );
        };

        final client = _RetryTestClient(channel);
        final call = client.unary(
          1,
          options: CallOptions(
            retryPolicy: const RetryPolicy(
              maxAttempts: 3,
              initialBackoff: Duration(milliseconds: 1),
            ),
          ),
        );

        await expectLater(
          call,
          throwsA(
            isA<GrpcError>()
                .having((e) => e.code, 'code', StatusCode.unavailable)
                .having((e) => e.message, 'message', 'failed attempt 3')
                .having(
                  (e) => e.trailers?['x-failed-attempt'],
                  'trailers',
                  '3',
                ),
          ),
        );
        expect(attempts, 3);
        expect((await call.trailers)['x-failed-attempt'], '3');
      },
    );

    test(
      'client default RetryPolicy can be overridden with RetryPolicy.none',
      () async {
        var attempts = 0;
        service.onUnary = (call, request) async {
          attempts++;
          if (attempts == 1) {
            throw GrpcError.unavailable('first fails');
          }
          return request;
        };

        final client = _RetryTestClient(
          channel,
          options: CallOptions(
            retryPolicy: const RetryPolicy(
              maxAttempts: 3,
              initialBackoff: Duration(milliseconds: 1),
            ),
          ),
        );

        // Uses client default retry policy and succeeds on attempt 2.
        expect(await client.unary(7), 7);
        expect(attempts, 2);

        // Explicit per-call opt-out via RetryPolicy.none fails on first attempt.
        attempts = 0;
        await expectLater(
          client.unary(7, options: CallOptions(retryPolicy: RetryPolicy.none)),
          throwsA(
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.unavailable,
            ),
          ),
        );
        expect(attempts, 1);
      },
    );

    test('interceptor can attach per-method RetryPolicy', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        if (attempts < 2) {
          throw GrpcError.unavailable('transient');
        }
        return request + 5;
      };

      final client = _RetryTestClient(
        channel,
        interceptors: [
          _PerMethodRetryInterceptor({
            '/retry.TestService/Unary': const RetryPolicy(
              maxAttempts: 3,
              initialBackoff: Duration(milliseconds: 1),
            ),
          }),
        ],
      );

      expect(await client.unary(10), 15);
      expect(attempts, 2);
    });

    test('honors positive grpc-retry-pushback-ms trailer delay', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        if (attempts == 1) {
          call.trailers!['grpc-retry-pushback-ms'] = '60';
          throw GrpcError.unavailable('back off');
        }
        return request;
      };

      final client = _RetryTestClient(channel);
      final sw = Stopwatch()..start();
      final result = await client.unary(
        9,
        options: CallOptions(
          retryPolicy: const RetryPolicy(
            maxAttempts: 3,
            initialBackoff: Duration.zero,
            maxBackoff: Duration.zero,
          ),
        ),
      );
      sw.stop();

      expect(result, 9);
      expect(attempts, 2);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(50));
    });

    test(
      'halts retries immediately on negative or unparseable pushback trailer',
      () async {
        for (final pushback in ['-1', 'not-a-number']) {
          var attempts = 0;
          service.onUnary = (call, request) async {
            attempts++;
            call.trailers!['grpc-retry-pushback-ms'] = pushback;
            throw GrpcError.unavailable('do not retry');
          };

          final client = _RetryTestClient(channel);
          await expectLater(
            client.unary(
              1,
              options: CallOptions(
                retryPolicy: const RetryPolicy(
                  maxAttempts: 5,
                  initialBackoff: Duration(milliseconds: 1),
                ),
              ),
            ),
            throwsA(
              isA<GrpcError>().having(
                (e) => e.code,
                'code',
                StatusCode.unavailable,
              ),
            ),
          );
          expect(attempts, 1, reason: 'pushback "$pushback" must halt retries');
        }
      },
    );

    test('respects overall timeout deadline across retries', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        await Future.delayed(const Duration(milliseconds: 80));
        throw GrpcError.unavailable('still down');
      };

      final client = _RetryTestClient(channel);
      final sw = Stopwatch()..start();
      await expectLater(
        client.unary(
          1,
          options: CallOptions(
            timeout: const Duration(milliseconds: 150),
            retryPolicy: const RetryPolicy(
              maxAttempts: 10,
              initialBackoff: Duration(milliseconds: 10),
              maxBackoff: Duration(milliseconds: 10),
            ),
          ),
        ),
        throwsA(
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            anyOf(StatusCode.deadlineExceeded, StatusCode.unavailable),
          ),
        ),
      );
      sw.stop();

      expect(attempts, lessThan(5));
      expect(sw.elapsedMilliseconds, lessThan(400));
    });

    test('client cancellation aborts pending backoff immediately', () async {
      var attempts = 0;
      final firstAttemptSeen = Completer<void>();
      service.onUnary = (call, request) async {
        attempts++;
        if (!firstAttemptSeen.isCompleted) {
          firstAttemptSeen.complete();
        }
        throw GrpcError.unavailable('retry later');
      };

      final client = _RetryTestClient(channel);
      final sw = Stopwatch()..start();
      final call = client.unary(
        1,
        options: CallOptions(
          retryPolicy: RetryPolicy(
            maxAttempts: 5,
            initialBackoff: const Duration(seconds: 30),
            maxBackoff: const Duration(seconds: 30),
            random: _FixedRandom([1.0]),
          ),
        ),
      );

      await firstAttemptSeen.future;
      await Future.delayed(const Duration(milliseconds: 30));
      unawaited(call.cancel());

      await expectLater(
        call,
        throwsA(
          isA<GrpcError>().having((e) => e.code, 'code', StatusCode.cancelled),
        ),
      );
      sw.stop();

      expect(attempts, 1);
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('does not retry after response headers have been received', () async {
      var attempts = 0;
      service.onUnary = (call, request) async {
        attempts++;
        call.headers!['x-committed'] = 'true';
        call.sendHeaders();
        throw GrpcError.unavailable('failed after headers');
      };

      final client = _RetryTestClient(channel);
      final call = client.unary(
        1,
        options: CallOptions(
          retryPolicy: const RetryPolicy(
            maxAttempts: 5,
            initialBackoff: Duration(milliseconds: 1),
          ),
        ),
      );

      await expectLater(
        call,
        throwsA(
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            StatusCode.unavailable,
          ),
        ),
      );
      expect(attempts, 1);
      expect((await call.headers)['x-committed'], 'true');
    });

    test(
      'server-streaming retries before commit and replays request',
      () async {
        final seenRequests = <int>[];
        final seenPreviousAttempts = <String?>[];
        service.onServerStream = (call, request) async* {
          seenRequests.add(request);
          seenPreviousAttempts.add(
            call.clientMetadata?['grpc-previous-rpc-attempts'],
          );
          if (seenRequests.length < 3) {
            throw GrpcError.unavailable('not ready');
          }
          yield request;
          yield request + 1;
          yield request + 2;
        };

        final client = _RetryTestClient(channel);
        final values = await client
            .serverStream(
              10,
              options: CallOptions(
                retryPolicy: const RetryPolicy(
                  maxAttempts: 4,
                  initialBackoff: Duration(milliseconds: 1),
                ),
              ),
            )
            .toList();

        expect(values, [10, 11, 12]);
        expect(seenRequests, [10, 10, 10]);
        expect(seenPreviousAttempts, [null, '1', '2']);
      },
    );

    test(
      'server-streaming does not retry after receiving a response message',
      () async {
        var attempts = 0;
        service.onServerStream = (call, request) async* {
          attempts++;
          yield 10;
          yield 20;
          throw GrpcError.unavailable('mid-stream failure');
        };

        final client = _RetryTestClient(channel);
        final received = <int>[];
        Object? caught;

        final done = Completer<void>();
        client
            .serverStream(
              1,
              options: CallOptions(
                retryPolicy: const RetryPolicy(
                  maxAttempts: 5,
                  initialBackoff: Duration(milliseconds: 1),
                ),
              ),
            )
            .listen(
              received.add,
              onError: (Object e) => caught = e,
              onDone: done.complete,
            );
        await done.future;

        expect(received, [10, 20]);
        expect(
          caught,
          isA<GrpcError>().having(
            (e) => e.code,
            'code',
            StatusCode.unavailable,
          ),
        );
        expect(attempts, 1);
      },
    );

    test(
      'client-streaming replays buffered requests on retry before commit',
      () async {
        var attempts = 0;
        service.onClientStream = (call, requests) async {
          attempts++;
          final values = await requests.toList();
          if (attempts == 1) {
            throw GrpcError.unavailable('retry please');
          }
          return values.fold<int>(0, (a, b) => a + b);
        };

        final client = _RetryTestClient(channel);
        final sum = await client.clientStream(
          Stream.fromIterable([1, 2, 3, 4]),
          options: CallOptions(
            retryPolicy: const RetryPolicy(
              maxAttempts: 3,
              initialBackoff: Duration(milliseconds: 1),
            ),
          ),
        );

        expect(sum, 10);
        expect(attempts, 2);
      },
    );

    test('client-streaming does not retry on request stream error', () async {
      var attempts = 0;
      service.onClientStream = (call, requests) async {
        attempts++;
        final values = await requests.toList();
        return values.fold<int>(0, (a, b) => a + b);
      };

      final client = _RetryTestClient(channel);
      final controller = StreamController<int>();
      final call = client.clientStream(
        controller.stream,
        options: CallOptions(
          retryPolicy: const RetryPolicy(
            maxAttempts: 4,
            initialBackoff: Duration(milliseconds: 1),
            retryableStatusCodes: {StatusCode.unavailable, StatusCode.unknown},
          ),
        ),
      );

      controller.add(1);
      controller.addError(StateError('request failed'));
      await controller.close();

      await expectLater(
        call,
        throwsA(
          isA<GrpcError>().having((e) => e.code, 'code', StatusCode.unknown),
        ),
      );
      expect(attempts, lessThanOrEqualTo(1));
    });

    test(
      'server-streaming subscription cancel aborts pending backoff',
      () async {
        var attempts = 0;
        final firstAttemptSeen = Completer<void>();
        service.onServerStream = (call, request) async* {
          attempts++;
          if (!firstAttemptSeen.isCompleted) {
            firstAttemptSeen.complete();
          }
          throw GrpcError.unavailable('retry later');
        };

        final client = _RetryTestClient(channel);
        final sw = Stopwatch()..start();
        final sub = client
            .serverStream(
              1,
              options: CallOptions(
                retryPolicy: RetryPolicy(
                  maxAttempts: 5,
                  initialBackoff: const Duration(seconds: 30),
                  maxBackoff: const Duration(seconds: 30),
                  random: _FixedRandom([1.0]),
                ),
              ),
            )
            .listen((_) {}, onError: (_) {});

        await firstAttemptSeen.future;
        await Future.delayed(const Duration(milliseconds: 30));
        await sub.cancel();
        sw.stop();

        expect(attempts, 1);
        expect(sw.elapsedMilliseconds, lessThan(1000));
      },
    );

    test('re-invokes MetadataProvider on each retry attempt', () async {
      var providerCalls = 0;
      final seenTokens = <String?>[];
      service.onUnary = (call, request) async {
        seenTokens.add(call.clientMetadata?['authorization']);
        if (seenTokens.length < 3) {
          throw GrpcError.unavailable('retry');
        }
        return request;
      };

      final client = _RetryTestClient(channel);
      final result = await client.unary(
        5,
        options: CallOptions(
          providers: [
            (metadata, uri) {
              providerCalls++;
              metadata['authorization'] = 'Bearer token-$providerCalls';
            },
          ],
          retryPolicy: const RetryPolicy(
            maxAttempts: 4,
            initialBackoff: Duration(milliseconds: 1),
          ),
        ),
      );

      expect(result, 5);
      expect(providerCalls, 3);
      expect(seenTokens, [
        'Bearer token-1',
        'Bearer token-2',
        'Bearer token-3',
      ]);
    });
  });
}
