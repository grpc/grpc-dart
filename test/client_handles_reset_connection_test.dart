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
import 'dart:io';
import 'dart:typed_data';

import 'package:grpc/grpc.dart' as grpc;
import 'package:test/test.dart';

class TestClient extends grpc.Client {
  static final _$unary = grpc.ClientMethod<int, int>(
    '/test.TestService/unary',
    (int value) => [value],
    (List<int> value) => value[0],
  );

  TestClient(super.channel);

  grpc.ResponseFuture<int> unary(int request, {grpc.CallOptions? options}) =>
      $createUnaryCall(_$unary, request, options: options);
}

/// `SO_LINGER {on, 0}`: closing the socket sends RST instead of FIN.
RawSocketOption _lingerZero() {
  if (Platform.isWindows) {
    // struct linger { u_short l_onoff; u_short l_linger; }, SO_LINGER 0x0080.
    return RawSocketOption(
      RawSocketOption.levelSocket,
      0x0080,
      Uint8List.fromList([1, 0, 0, 0]),
    );
  }
  // struct linger { int l_onoff; int l_linger; }; SO_LINGER is 13 on Linux,
  // 0x0080 on BSD/macOS.
  return RawSocketOption(
    RawSocketOption.levelSocket,
    Platform.isLinux ? 13 : 0x0080,
    Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, 0]),
  );
}

/// A plaintext server that, on every connection, waits for the client's first
/// HEADERS frame (the call has started on a ready connection) and then resets
/// the TCP connection.
///
/// With [onPreface], it resets the connection as soon as it has received the
/// client connection preface instead, that is, while the client is still
/// setting the connection up.
class ResettingServer {
  ResettingServer._(this._server, this.onPreface);

  final ServerSocket _server;
  final bool onPreface;
  int connections = 0;

  int get port => _server.port;

  static Future<ResettingServer> start({bool onPreface = false}) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final resetting = ResettingServer._(server, onPreface);
    server.listen(resetting._accept);
    return resetting;
  }

  void _accept(Socket socket) {
    connections++;
    final buffer = <int>[];
    var reset = false;
    void resetConnection() {
      reset = true;
      socket.setRawOption(_lingerZero());
      socket.destroy();
    }

    socket.listen((data) {
      if (reset) return;
      buffer.addAll(data);
      // Client preface (24 bytes), then frames: 3-byte length, 1-byte type,
      // 1-byte flags, 4-byte stream id.
      if (onPreface) {
        if (buffer.length >= 24) resetConnection();
        return;
      }
      var i = 24;
      while (buffer.length >= i + 9) {
        final length = (buffer[i] << 16) | (buffer[i + 1] << 8) | buffer[i + 2];
        if (buffer[i + 3] == 0x1) {
          resetConnection();
          return;
        }
        i += 9 + length;
      }
    }, onError: (_) {});
  }

  Future<void> close() => _server.close();
}

/// Shuts [channel] down, failing the test (and terminating the channel) if
/// that does not complete within 5 s.
Future<void> expectShutdownCompletes(
  grpc.ClientChannel channel,
  String reason,
) async {
  var completed = true;
  await channel.shutdown().timeout(
    const Duration(seconds: 5),
    onTimeout: () => completed = false,
  );
  if (!completed) await channel.terminate();
  expect(
    completed,
    isTrue,
    reason: '$reason: shutdown() did not complete within 5 s',
  );
}

void main() {
  late ResettingServer server;

  tearDown(() => server.close());

  test('a connection reset by the server after a call has started is '
      'abandoned: the next call reconnects and shutdown() completes', () async {
    server = await ResettingServer.start();
    for (var i = 0; i < 5; i++) {
      final channel = grpc.ClientChannel(
        '127.0.0.1',
        port: server.port,
        options: const grpc.ChannelOptions(
          credentials: grpc.ChannelCredentials.insecure(),
        ),
      );
      final connectionsBefore = server.connections;
      try {
        for (var call = 0; call < 2; call++) {
          await expectLater(
            TestClient(channel).unary(1),
            throwsA(isA<grpc.GrpcError>()),
            reason: 'attempt $i, call $call',
          );
        }
        expect(
          server.connections - connectionsBefore,
          greaterThanOrEqualTo(2),
          reason: 'the second call must open a new connection',
        );
      } finally {
        await expectShutdownCompletes(channel, 'attempt $i');
      }
    }
  });

  test('a connection closed while it is being set up is not stored as ready: '
      'shutdown() completes', () async {
    server = await ResettingServer.start(onPreface: true);
    for (var i = 0; i < 5; i++) {
      final channel = grpc.ClientChannel(
        '127.0.0.1',
        port: server.port,
        options: const grpc.ChannelOptions(
          credentials: grpc.ChannelCredentials.insecure(),
        ),
      );
      final states = <grpc.ConnectionState>[];
      final subscription = channel.onConnectionStateChanged.listen(states.add);
      final connectionsBefore = server.connections;
      try {
        // The deadline expires before the connection is set up, so no call is
        // dispatched on it once it is ready, and nothing else would notice that
        // the stored connection is dead.
        await expectLater(
          TestClient(channel).unary(
            1,
            options: grpc.CallOptions(timeout: Duration(milliseconds: 1)),
          ),
          throwsA(
            isA<grpc.GrpcError>().having(
              (e) => e.code,
              'code',
              grpc.StatusCode.deadlineExceeded,
            ),
          ),
          reason: 'attempt $i',
        );
        // Let the connection attempt and the reset play out.
        await Future.delayed(const Duration(milliseconds: 200));
        expect(
          server.connections - connectionsBefore,
          1,
          reason: 'attempt $i: the call must have opened a connection',
        );
        expect(
          states,
          isNot(contains(grpc.ConnectionState.ready)),
          reason: 'attempt $i: the closed connection must not become ready',
        );
      } finally {
        await expectShutdownCompletes(channel, 'attempt $i');
        await subscription.cancel();
      }
    }
  });
}
