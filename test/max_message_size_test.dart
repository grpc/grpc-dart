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
import 'dart:typed_data';

import 'package:grpc/grpc.dart';
import 'package:grpc/src/client/call.dart' show WebCallOptions;
import 'package:grpc/src/client/transport/web_streams.dart';
import 'package:grpc/src/shared/message.dart' show frame;
import 'package:http2/transport.dart';
import 'package:test/test.dart';

import 'src/server_utils.dart' show TestServerStream;
import 'src/utils.dart' show errorTrailerValidator, validateMetadataMessage;

class _BytesClient extends Client {
  static final _$unary = ClientMethod<List<int>, List<int>>(
    '/test.BytesService/unary',
    (value) => value,
    (value) => value,
  );
  static final _$clientStream = ClientMethod<List<int>, List<int>>(
    '/test.BytesService/clientStream',
    (value) => value,
    (value) => value,
  );
  static final _$serverStream = ClientMethod<List<int>, List<int>>(
    '/test.BytesService/serverStream',
    (value) => value,
    (value) => value,
  );
  static final _$bidiStream = ClientMethod<List<int>, List<int>>(
    '/test.BytesService/bidiStream',
    (value) => value,
    (value) => value,
  );

  _BytesClient(super.channel, {super.options});

  ResponseFuture<List<int>> unary(List<int> request, {CallOptions? options}) =>
      $createUnaryCall(_$unary, request, options: options);

  ResponseFuture<List<int>> clientStream(
    Stream<List<int>> requests, {
    CallOptions? options,
  }) => $createStreamingCall(_$clientStream, requests, options: options).single;

  ResponseStream<List<int>> serverStream(
    List<int> request, {
    CallOptions? options,
  }) => $createStreamingCall(
    _$serverStream,
    Stream.value(request),
    options: options,
  );

  ResponseStream<List<int>> bidiStream(
    Stream<List<int>> requests, {
    CallOptions? options,
  }) => $createStreamingCall(_$bidiStream, requests, options: options);
}

class _BytesService extends Service {
  Future<List<int>> Function(ServiceCall call, Future<List<int>> request)?
  onUnary;
  Stream<List<int>> Function(ServiceCall call, Future<List<int>> request)?
  onServerStream;

  @override
  String get $name => 'test.BytesService';

  _BytesService({this.onUnary, this.onServerStream}) {
    $addMethod(
      ServiceMethod<List<int>, List<int>>(
        'unary',
        _unary,
        false,
        false,
        (value) => value,
        (value) => value,
      ),
    );
    $addMethod(
      ServiceMethod<List<int>, List<int>>(
        'clientStream',
        _clientStream,
        true,
        false,
        (value) => value,
        (value) => value,
      ),
    );
    $addMethod(
      ServiceMethod<List<int>, List<int>>(
        'serverStream',
        _serverStream,
        false,
        true,
        (value) => value,
        (value) => value,
      ),
    );
    $addMethod(
      ServiceMethod<List<int>, List<int>>(
        'bidiStream',
        _bidiStream,
        true,
        true,
        (value) => value,
        (value) => value,
      ),
    );
  }

  Future<List<int>> _unary(ServiceCall call, Future<List<int>> request) async {
    if (onUnary != null) return onUnary!(call, request);
    return await request;
  }

  Future<List<int>> _clientStream(
    ServiceCall call,
    Stream<List<int>> requests,
  ) async {
    final all = await requests.toList();
    return all.isEmpty ? <int>[] : all.last;
  }

  Stream<List<int>> _serverStream(
    ServiceCall call,
    Future<List<int>> request,
  ) async* {
    if (onServerStream != null) {
      yield* onServerStream!(call, request);
      return;
    }
    yield await request;
  }

  Stream<List<int>> _bidiStream(
    ServiceCall call,
    Stream<List<int>> requests,
  ) async* {
    yield* requests;
  }
}

class _DoublingCodec implements Codec {
  const _DoublingCodec();

  @override
  String get encodingName => 'x-doubling';

  @override
  List<int> compress(List<int> data) => data;

  @override
  List<int> decompress(List<int> data) => [...data, ...data];
}

Matcher isResourceExhausted([Object? messageMatcher]) {
  var matcher = isA<GrpcError>().having(
    (e) => e.code,
    'code',
    StatusCode.resourceExhausted,
  );
  if (messageMatcher != null) {
    matcher = matcher.having((e) => e.message, 'message', messageMatcher);
  }
  return matcher;
}

void main() {
  group('Options and validation', () {
    test('defaults are null (unlimited)', () {
      const channelOptions = ChannelOptions();
      expect(channelOptions.maxReceiveMessageLength, isNull);
      expect(channelOptions.maxSendMessageLength, isNull);

      final callOptions = CallOptions();
      expect(callOptions.maxReceiveMessageLength, isNull);
      expect(callOptions.maxSendMessageLength, isNull);

      final webOptions = WebCallOptions();
      expect(webOptions.maxReceiveMessageLength, isNull);
      expect(webOptions.maxSendMessageLength, isNull);
    });

    test('zero is allowed', () {
      const channelOptions = ChannelOptions(
        maxReceiveMessageLength: 0,
        maxSendMessageLength: 0,
      );
      expect(channelOptions.maxReceiveMessageLength, 0);
      expect(channelOptions.maxSendMessageLength, 0);

      final callOptions = CallOptions(
        maxReceiveMessageLength: 0,
        maxSendMessageLength: 0,
      );
      expect(callOptions.maxReceiveMessageLength, 0);
      expect(callOptions.maxSendMessageLength, 0);

      final webOptions = WebCallOptions(
        maxReceiveMessageLength: 0,
        maxSendMessageLength: 0,
      );
      expect(webOptions.maxReceiveMessageLength, 0);
      expect(webOptions.maxSendMessageLength, 0);
    });

    test('negative limits are rejected', () {
      expect(
        () => ChannelOptions(maxReceiveMessageLength: -1),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => ChannelOptions(maxSendMessageLength: -1),
        throwsA(isA<AssertionError>()),
      );
      expect(() => CallOptions(maxReceiveMessageLength: -1), throwsRangeError);
      expect(() => CallOptions(maxSendMessageLength: -1), throwsRangeError);
      expect(
        () => WebCallOptions(maxReceiveMessageLength: -1),
        throwsRangeError,
      );
      expect(() => WebCallOptions(maxSendMessageLength: -1), throwsRangeError);
      expect(
        () => Server.create(services: [], maxReceiveMessageLength: -1),
        throwsRangeError,
      );
      expect(
        () => Server.create(services: [], maxSendMessageLength: -1),
        throwsRangeError,
      );
      expect(
        () =>
            ConnectionServer.create(services: [], maxReceiveMessageLength: -1),
        throwsRangeError,
      );
      expect(
        () => ConnectionServer.create(services: [], maxSendMessageLength: -1),
        throwsRangeError,
      );
      expect(
        () => GrpcHttpDecoder(maxReceiveMessageLength: -1),
        throwsRangeError,
      );
      expect(
        () => GrpcWebDecoder(maxReceiveMessageLength: -1),
        throwsRangeError,
      );
      expect(
        () => grpcDecompressor(maxReceiveMessageLength: -1),
        throwsRangeError,
      );
    });

    test('CallOptions.mergedWith preserves and overrides limits', () {
      final base = CallOptions(
        maxReceiveMessageLength: 100,
        maxSendMessageLength: 200,
      );
      final empty = CallOptions();
      final override = CallOptions(
        maxReceiveMessageLength: 500,
        maxSendMessageLength: 600,
      );
      final partial = CallOptions(maxReceiveMessageLength: 300);

      expect(base.mergedWith(null).maxReceiveMessageLength, 100);
      expect(base.mergedWith(null).maxSendMessageLength, 200);

      expect(base.mergedWith(empty).maxReceiveMessageLength, 100);
      expect(base.mergedWith(empty).maxSendMessageLength, 200);

      expect(empty.mergedWith(base).maxReceiveMessageLength, 100);
      expect(empty.mergedWith(base).maxSendMessageLength, 200);

      expect(base.mergedWith(override).maxReceiveMessageLength, 500);
      expect(base.mergedWith(override).maxSendMessageLength, 600);

      expect(base.mergedWith(partial).maxReceiveMessageLength, 300);
      expect(base.mergedWith(partial).maxSendMessageLength, 200);

      final from = CallOptions.from([base, partial, empty]);
      expect(from.maxReceiveMessageLength, 300);
      expect(from.maxSendMessageLength, 200);
    });

    test('WebCallOptions.mergedWith preserves precedence and limits', () {
      final callOpts = CallOptions(
        maxReceiveMessageLength: 100,
        maxSendMessageLength: 200,
      );
      final webOpts = WebCallOptions(
        bypassCorsPreflight: true,
        withCredentials: true,
        maxReceiveMessageLength: 300,
        maxSendMessageLength: 400,
      );
      final webNoLimits = WebCallOptions(bypassCorsPreflight: true);

      final callThenWeb = callOpts.mergedWith(webOpts) as WebCallOptions;
      expect(callThenWeb.maxReceiveMessageLength, 300);
      expect(callThenWeb.maxSendMessageLength, 400);
      expect(callThenWeb.bypassCorsPreflight, isTrue);
      expect(callThenWeb.withCredentials, isTrue);

      final webThenCall = webOpts.mergedWith(callOpts) as WebCallOptions;
      expect(webThenCall.maxReceiveMessageLength, 100);
      expect(webThenCall.maxSendMessageLength, 200);
      expect(webThenCall.bypassCorsPreflight, isTrue);
      expect(webThenCall.withCredentials, isTrue);

      final callThenWebNoLimits =
          callOpts.mergedWith(webNoLimits) as WebCallOptions;
      expect(callThenWebNoLimits.maxReceiveMessageLength, 100);
      expect(callThenWebNoLimits.maxSendMessageLength, 200);
    });
  });

  group('GrpcHttpDecoder maxReceiveMessageLength', () {
    test('allows messages up to limit and rejects limit + 1', () async {
      final okInput = StreamController<StreamMessage>();
      final okResult = okInput.stream
          .transform(GrpcHttpDecoder(maxReceiveMessageLength: 4))
          .toList();
      okInput
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage(frame([1, 2, 3, 4])))
        ..close();
      final messages = await okResult;
      expect((messages[1] as GrpcData).data, [1, 2, 3, 4]);

      final tooBigInput = StreamController<StreamMessage>();
      final tooBigResult = tooBigInput.stream
          .transform(GrpcHttpDecoder(maxReceiveMessageLength: 4))
          .toList();
      tooBigInput
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage(frame([1, 2, 3, 4, 5])))
        ..close();
      await expectLater(
        tooBigResult,
        throwsA(isResourceExhausted(contains('5 vs. 4'))),
      );
    });

    test('rejects huge length prefix without allocating payload', () async {
      final input = StreamController<StreamMessage>();
      final result = input.stream
          .transform(GrpcHttpDecoder(maxReceiveMessageLength: 1024))
          .toList();
      // 5-byte gRPC frame header claiming 0xFFFFFFFF (~4 GiB) bytes, with no
      // payload following. Must fail immediately without allocating.
      input
        ..add(HeadersStreamMessage([]))
        ..add(DataStreamMessage([0, 0xFF, 0xFF, 0xFF, 0xFF]))
        ..close();
      await expectLater(
        result,
        throwsA(isResourceExhausted(contains('4294967295 vs. 1024'))),
      );
    });

    test(
      'zero limit allows empty message and rejects 1-byte message',
      () async {
        final okInput = StreamController<StreamMessage>();
        final okResult = okInput.stream
            .transform(GrpcHttpDecoder(maxReceiveMessageLength: 0))
            .toList();
        okInput
          ..add(HeadersStreamMessage([]))
          ..add(DataStreamMessage(frame([])))
          ..close();
        final messages = await okResult;
        expect((messages[1] as GrpcData).data, isEmpty);

        final failInput = StreamController<StreamMessage>();
        final failResult = failInput.stream
            .transform(GrpcHttpDecoder(maxReceiveMessageLength: 0))
            .toList();
        failInput
          ..add(HeadersStreamMessage([]))
          ..add(DataStreamMessage(frame([42])))
          ..close();
        await expectLater(
          failResult,
          throwsA(isResourceExhausted(contains('1 vs. 0'))),
        );
      },
    );
  });

  group('grpcDecompressor maxReceiveMessageLength', () {
    test(
      'rejects gzip decompression bomb exceeding decompressed limit',
      () async {
        final rawPayload = Uint8List(100 * 1024); // 100 KiB of zeros
        final compressed = const GzipCodec().compress(rawPayload);
        expect(compressed.length, lessThan(1024));

        final input = StreamController<GrpcMessage>();
        final result = input.stream
            .transform(
              grpcDecompressor(
                codecRegistry: CodecRegistry(codecs: const [GzipCodec()]),
                maxReceiveMessageLength: 1024,
              ),
            )
            .toList();
        input
          ..add(GrpcMetadata({'grpc-encoding': 'gzip'}))
          ..add(GrpcData(compressed, isCompressed: true))
          ..close();
        await expectLater(result, throwsA(isResourceExhausted()));
      },
    );

    test('allows gzip payload whose decompressed size equals limit', () async {
      final rawPayload = Uint8List(1024);
      final compressed = const GzipCodec().compress(rawPayload);

      final input = StreamController<GrpcMessage>();
      final result = input.stream
          .transform(
            grpcDecompressor(
              codecRegistry: CodecRegistry(codecs: const [GzipCodec()]),
              maxReceiveMessageLength: 1024,
            ),
          )
          .toList();
      input
        ..add(GrpcMetadata({'grpc-encoding': 'gzip'}))
        ..add(GrpcData(compressed, isCompressed: true))
        ..close();
      final messages = await result;
      expect((messages[1] as GrpcData).data.length, 1024);
    });

    test('rejects custom codec output exceeding limit', () async {
      final input = StreamController<GrpcMessage>();
      final result = input.stream
          .transform(
            grpcDecompressor(
              codecRegistry: CodecRegistry(codecs: const [_DoublingCodec()]),
              maxReceiveMessageLength: 5,
            ),
          )
          .toList();
      input
        ..add(GrpcMetadata({'grpc-encoding': 'x-doubling'}))
        ..add(GrpcData([1, 2, 3], isCompressed: true))
        ..close();
      await expectLater(
        result,
        throwsA(isResourceExhausted(contains('6 vs. 5'))),
      );
    });

    test('rejects uncompressed GrpcData exceeding limit', () async {
      final input = StreamController<GrpcMessage>();
      final result = input.stream
          .transform(grpcDecompressor(maxReceiveMessageLength: 3))
          .toList();
      input
        ..add(GrpcData([1, 2, 3, 4], isCompressed: false))
        ..close();
      await expectLater(
        result,
        throwsA(isResourceExhausted(contains('4 vs. 3'))),
      );
    });
  });

  group('Loopback round-trip message size limits', () {
    test('default unlimited allows >4 MiB payloads both ways', () async {
      final server = Server.create(services: [_BytesService()]);
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final client = _BytesClient(channel);
        final payload = Uint8List(5 * 1024 * 1024); // 5 MiB
        final response = await client.unary(payload);
        expect(response.length, payload.length);
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('client receive limit via ChannelOptions', () async {
      final server = Server.create(services: [_BytesService()]);
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
          maxReceiveMessageLength: 16,
        ),
      );
      try {
        final client = _BytesClient(channel);
        // Exact limit succeeds.
        expect((await client.unary(Uint8List(16))).length, 16);
        // Exceeding limit fails with RESOURCE_EXHAUSTED.
        await expectLater(
          client.unary(Uint8List(17)),
          throwsA(isResourceExhausted(contains('17 vs. 16'))),
        );
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('client send limit via ChannelOptions', () async {
      final server = Server.create(services: [_BytesService()]);
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
          maxSendMessageLength: 16,
        ),
      );
      try {
        final client = _BytesClient(channel);
        // Exact limit succeeds.
        expect((await client.unary(Uint8List(16))).length, 16);
        // Exceeding limit fails with RESOURCE_EXHAUSTED.
        await expectLater(
          client.unary(Uint8List(17)),
          throwsA(isResourceExhausted(contains('17 vs. 16'))),
        );
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('per-call CallOptions overrides ChannelOptions limits', () async {
      final server = Server.create(services: [_BytesService()]);
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
          maxReceiveMessageLength: 16,
          maxSendMessageLength: 16,
        ),
      );
      try {
        final client = _BytesClient(channel);

        // Increase both limits per call -> 64-byte payload succeeds.
        final expanded = await client.unary(
          Uint8List(64),
          options: CallOptions(
            maxReceiveMessageLength: 64,
            maxSendMessageLength: 64,
          ),
        );
        expect(expanded.length, 64);

        // Tighten receive limit per call -> 12-byte response fails.
        await expectLater(
          client.unary(
            Uint8List(12),
            options: CallOptions(maxReceiveMessageLength: 8),
          ),
          throwsA(isResourceExhausted(contains('12 vs. 8'))),
        );

        // Tighten send limit per call -> 12-byte request fails.
        await expectLater(
          client.unary(
            Uint8List(12),
            options: CallOptions(maxSendMessageLength: 8),
          ),
          throwsA(isResourceExhausted(contains('12 vs. 8'))),
        );

        // Client-level CallOptions override ChannelOptions and can still be
        // overridden per call.
        final clientWithOptions = _BytesClient(
          channel,
          options: CallOptions(
            maxReceiveMessageLength: 32,
            maxSendMessageLength: 32,
          ),
        );
        expect((await clientWithOptions.unary(Uint8List(32))).length, 32);
        await expectLater(
          clientWithOptions.unary(Uint8List(33)),
          throwsA(isResourceExhausted(contains('33 vs. 32'))),
        );
        expect(
          (await clientWithOptions.unary(
            Uint8List(48),
            options: CallOptions(
              maxReceiveMessageLength: 48,
              maxSendMessageLength: 48,
            ),
          )).length,
          48,
        );
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('server receive limit via Server.create', () async {
      final serverErrors = <GrpcError>[];
      final server = Server.create(
        services: [_BytesService()],
        maxReceiveMessageLength: 32,
        errorHandler: (error, _) => serverErrors.add(error),
      );
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final client = _BytesClient(channel);
        // Exact limit succeeds.
        expect((await client.unary(Uint8List(32))).length, 32);
        // Exceeding limit by 1 fails.
        await expectLater(
          client.unary(Uint8List(33)),
          throwsA(isResourceExhausted(contains('33 vs. 32'))),
        );
        // Multi-HTTP/2-frame oversized payload also fails cleanly.
        await expectLater(
          client.unary(Uint8List(100 * 1024)),
          throwsA(isResourceExhausted(contains('102400 vs. 32'))),
        );
        expect(serverErrors, hasLength(2));
        expect(serverErrors.first, isResourceExhausted());
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('server send limit via Server.create', () async {
      final serverErrors = <GrpcError>[];
      final server = Server.create(
        services: [
          _BytesService(
            onUnary: (call, request) async {
              final req = await request;
              // Return a payload of length equal to req[0].
              return Uint8List(req.first);
            },
          ),
        ],
        maxSendMessageLength: 32,
        errorHandler: (error, _) => serverErrors.add(error),
      );
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final client = _BytesClient(channel);
        // Exact limit succeeds.
        expect((await client.unary([32])).length, 32);
        // Exceeding limit fails with RESOURCE_EXHAUSTED.
        await expectLater(
          client.unary([33]),
          throwsA(isResourceExhausted(contains('33 vs. 32'))),
        );
        expect(serverErrors, hasLength(1));
        expect(serverErrors.single, isResourceExhausted(contains('33 vs. 32')));
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test(
      'streaming calls enforce client and server limits mid-stream',
      () async {
        final server = Server.create(
          services: [
            _BytesService(
              onServerStream: (call, request) async* {
                await request;
                yield Uint8List(8);
                yield Uint8List(32);
              },
            ),
          ],
          maxReceiveMessageLength: 16,
        );
        await server.serve(address: 'localhost', port: 0);

        // 1. Client receive limit fails on 2nd server-stream message.
        final recvChannel = ClientChannel(
          'localhost',
          port: server.port!,
          options: const ChannelOptions(
            credentials: ChannelCredentials.insecure(),
            maxReceiveMessageLength: 16,
          ),
        );
        try {
          final client = _BytesClient(recvChannel);
          final received = <List<int>>[];
          await expectLater(
            client.serverStream([1]).forEach(received.add),
            throwsA(isResourceExhausted(contains('32 vs. 16'))),
          );
          expect(received, hasLength(1));
          expect(received.single.length, 8);
        } finally {
          await recvChannel.shutdown();
        }

        // 2. Client send limit fails on 2nd client-stream message.
        final sendChannel = ClientChannel(
          'localhost',
          port: server.port!,
          options: const ChannelOptions(
            credentials: ChannelCredentials.insecure(),
            maxSendMessageLength: 10,
          ),
        );
        try {
          final client = _BytesClient(sendChannel);
          await expectLater(
            client.clientStream(
              Stream.fromIterable([Uint8List(8), Uint8List(12)]),
            ),
            throwsA(isResourceExhausted(contains('12 vs. 10'))),
          );
        } finally {
          await sendChannel.shutdown();
        }

        // 3. Server receive limit fails on 2nd client-stream message.
        final unlimitedChannel = ClientChannel(
          'localhost',
          port: server.port!,
          options: const ChannelOptions(
            credentials: ChannelCredentials.insecure(),
          ),
        );
        try {
          final client = _BytesClient(unlimitedChannel);
          await expectLater(
            client.clientStream(
              Stream.fromIterable([Uint8List(8), Uint8List(20)]),
            ),
            throwsA(isResourceExhausted(contains('20 vs. 16'))),
          );
        } finally {
          await unlimitedChannel.shutdown();
        }

        await server.shutdown();
      },
    );

    test('server send limit fails mid-stream on server streaming', () async {
      final server = Server.create(
        services: [
          _BytesService(
            onServerStream: (call, request) async* {
              await request;
              yield Uint8List(8);
              yield Uint8List(24);
            },
          ),
        ],
        maxSendMessageLength: 16,
      );
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final client = _BytesClient(channel);
        final received = <List<int>>[];
        await expectLater(
          client.serverStream([1]).forEach(received.add),
          throwsA(isResourceExhausted(contains('24 vs. 16'))),
        );
        expect(received, hasLength(1));
        expect(received.single.length, 8);
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test(
      'compressed messages exceeding decompressed receive limit are rejected',
      () async {
        final codecRegistry = CodecRegistry(codecs: const [GzipCodec()]);
        final bomb = Uint8List(64 * 1024); // compresses to < 200 bytes
        expect(const GzipCodec().compress(bomb).length, lessThan(512));

        // Server rejects compressed request whose decompressed size > limit.
        final serverWithRecvLimit = Server.create(
          services: [_BytesService()],
          codecRegistry: codecRegistry,
          maxReceiveMessageLength: 1024,
        );
        await serverWithRecvLimit.serve(address: 'localhost', port: 0);
        final clientChannel1 = ClientChannel(
          'localhost',
          port: serverWithRecvLimit.port!,
          options: ChannelOptions(
            credentials: const ChannelCredentials.insecure(),
            codecRegistry: codecRegistry,
          ),
        );
        try {
          final client = _BytesClient(clientChannel1);
          // Compressed message within decompressed limit succeeds.
          final ok = await client.unary(
            Uint8List(1024),
            options: CallOptions(compression: const GzipCodec()),
          );
          expect(ok.length, 1024);

          // Compressed bomb fails on server.
          await expectLater(
            client.unary(
              bomb,
              options: CallOptions(compression: const GzipCodec()),
            ),
            throwsA(isResourceExhausted()),
          );
        } finally {
          await clientChannel1.shutdown();
          await serverWithRecvLimit.shutdown();
        }

        // Client rejects compressed response whose decompressed size > limit.
        final serverSendingBomb = Server.create(
          services: [
            _BytesService(
              onUnary: (call, request) async {
                await request;
                return bomb;
              },
            ),
          ],
          codecRegistry: codecRegistry,
        );
        await serverSendingBomb.serve(address: 'localhost', port: 0);
        final clientChannel2 = ClientChannel(
          'localhost',
          port: serverSendingBomb.port!,
          options: ChannelOptions(
            credentials: const ChannelCredentials.insecure(),
            codecRegistry: codecRegistry,
            maxReceiveMessageLength: 1024,
          ),
        );
        try {
          final client = _BytesClient(clientChannel2);
          await expectLater(client.unary([1]), throwsA(isResourceExhausted()));
        } finally {
          await clientChannel2.shutdown();
          await serverSendingBomb.shutdown();
        }
      },
    );

    test(
      'send limit checks serialized payload size before compression',
      () async {
        final codecRegistry = CodecRegistry(codecs: const [GzipCodec()]);
        final compressible = Uint8List(4096); // compresses to < 100 bytes
        expect(const GzipCodec().compress(compressible).length, lessThan(100));

        final server = Server.create(
          services: [
            _BytesService(
              onUnary: (call, request) async {
                await request;
                return compressible;
              },
            ),
          ],
          codecRegistry: codecRegistry,
          maxSendMessageLength: 1024,
        );
        await server.serve(address: 'localhost', port: 0);
        final channel = ClientChannel(
          'localhost',
          port: server.port!,
          options: ChannelOptions(
            credentials: const ChannelCredentials.insecure(),
            codecRegistry: codecRegistry,
            maxSendMessageLength: 1024,
          ),
        );
        try {
          final client = _BytesClient(channel);
          // Client send limit rejects 4096-byte payload even with gzip.
          await expectLater(
            client.unary(
              compressible,
              options: CallOptions(compression: const GzipCodec()),
            ),
            throwsA(isResourceExhausted(contains('4096 vs. 1024'))),
          );
          // Server send limit rejects 4096-byte response even with gzip.
          await expectLater(
            client.unary([1]),
            throwsA(isResourceExhausted(contains('4096 vs. 1024'))),
          );
        } finally {
          await channel.shutdown();
          await server.shutdown();
        }
      },
    );
  });

  group('ConnectionServer message size limits', () {
    test(
      'enforces maxReceiveMessageLength via ConnectionServer.create',
      () async {
        final server = ConnectionServer.create(
          services: [_BytesService()],
          maxReceiveMessageLength: 4,
        );
        final toServer = StreamController<StreamMessage>();
        final fromServer = StreamController<StreamMessage>();
        server.serveStream_(
          stream: TestServerStream(toServer.stream, fromServer.sink),
        );

        final received = fromServer.stream.toList();
        toServer
          ..add(
            HeadersStreamMessage([
              Header.ascii(':method', 'POST'),
              Header.ascii(':scheme', 'http'),
              Header.ascii(':path', '/test.BytesService/unary'),
              Header.ascii(':authority', 'localhost'),
              Header.ascii('content-type', 'application/grpc'),
            ]),
          )
          ..add(DataStreamMessage(frame([1, 2, 3, 4, 5])))
          ..close();

        final messages = await received;
        expect(messages, hasLength(1));
        errorTrailerValidator(
          StatusCode.resourceExhausted,
          'Received message larger than max (5 vs. 4)',
          validateHeader: true,
        )(messages.single);
        await fromServer.close();
      },
    );

    test('enforces maxSendMessageLength via ConnectionServer', () async {
      final server = ConnectionServer(
        [
          _BytesService(
            onUnary: (call, request) async {
              await request;
              return [1, 2, 3, 4, 5];
            },
          ),
        ],
        const [],
        const [],
        null,
        null,
        const ServerKeepAliveOptions(),
        null,
        4,
      );
      final toServer = StreamController<StreamMessage>();
      final fromServer = StreamController<StreamMessage>();
      server.serveStream_(
        stream: TestServerStream(toServer.stream, fromServer.sink),
      );

      final received = fromServer.stream.toList();
      toServer
        ..add(
          HeadersStreamMessage([
            Header.ascii(':method', 'POST'),
            Header.ascii(':scheme', 'http'),
            Header.ascii(':path', '/test.BytesService/unary'),
            Header.ascii(':authority', 'localhost'),
            Header.ascii('content-type', 'application/grpc'),
          ]),
        )
        ..add(DataStreamMessage(frame([1])))
        ..close();

      final messages = await received;
      expect(messages, hasLength(1));
      final trailer = validateMetadataMessage(messages.single, endStream: true);
      expect(
        trailer.metadata['grpc-status'],
        StatusCode.resourceExhausted.toString(),
      );
      expect(
        Uri.decodeFull(trailer.metadata['grpc-message']!),
        'Sent message larger than max (5 vs. 4)',
      );
      await fromServer.close();
    });
  });
}
