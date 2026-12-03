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

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:grpc/grpc.dart' as grpc;
import 'package:grpc/src/shared/message.dart';
import 'package:http2/transport.dart';
import 'package:test/test.dart';

import 'common.dart';
import 'src/server_utils.dart' as server_utils;

class TestClient extends grpc.Client {
  static final _$infiniteStream = grpc.ClientMethod<int, int>(
    '/test.TestService/infiniteStream',
    (int value) => [value],
    (List<int> value) => value[0],
  );

  TestClient(grpc.ClientChannel super.channel);

  grpc.ResponseStream<int> infiniteStream(
    int request, {
    grpc.CallOptions? options,
  }) {
    return $createStreamingCall(
      _$infiniteStream,
      Stream.value(request),
      options: options,
    );
  }
}

class TestService extends grpc.Service {
  @override
  String get $name => 'test.TestService';
  final void Function() finallyCallback;

  TestService({required this.finallyCallback}) {
    $addMethod(
      grpc.ServiceMethod<int, int>(
        'infiniteStream',
        infiniteStream,
        false,
        true,
        (List<int> value) => value[0],
        (int value) => [value],
      ),
    );
  }

  Stream<int> infiniteStream(
    grpc.ServiceCall call,
    Future<int> request,
  ) async* {
    var count = await request;
    try {
      while (true) {
        count++;
        yield count % 128;
        // TODO(sigurdm): Ideally we should not need this to get the
        //  cancel-event.
        //  See: https://github.com/dart-lang/sdk/issues/34775
        await Future.delayed(Duration(milliseconds: 1));
      }
    } finally {
      finallyCallback();
    }
  }
}

class ClientData {
  final InternetAddress address;
  final int port;
  final SendPort sendPort;

  ClientData({
    required this.address,
    required this.port,
    required this.sendPort,
  });
}

void client(ClientData clientData) async {
  final channel = grpc.ClientChannel(
    clientData.address,
    port: clientData.port,
    options: const grpc.ChannelOptions(
      credentials: grpc.ChannelCredentials.insecure(),
    ),
  );
  TestClient(channel)
      .infiniteStream(1)
      .listen(
        (count) async {
          await channel.terminate();
        },
        onError: (e) {
          clientData.sendPort.send(e);
        },
      );
}

Future<void> main() async {
  testTcpAndUds(
    'the client interrupting the connection does not crash the server',
    (address) async {
      // interrrupt the connect of client, the server does not crash.
      late grpc.Server server;
      server = grpc.Server.create(
        services: [
          TestService(
            finallyCallback: expectAsync0(() {
              expect(server.shutdown(), completes);
            }, reason: 'the producer should get cancelled'),
          ),
        ],
      );
      await server.serve(address: address, port: 0);
      final receivePort = ReceivePort();
      Isolate.spawn<ClientData>(
        client,
        ClientData(
          address: address,
          port: server.port!,
          sendPort: receivePort.sendPort,
        ),
      );
      receivePort.listen(
        expectAsync1(
          (e) {
            expect(e, isA<grpc.GrpcError>());
            receivePort.close();
          },
          reason: 'the client should send an error from the destroyed channel',
        ),
      );
    },
  );

  test(
    'queued DATA and HEADERS after connection incomingStreams closes do not throw (#836)',
    () async {
      final errors = <Object>[];
      await runZonedGuarded(
        () async {
          final service = server_utils.TestService()
            ..bidirectionalHandler = (call, requests) async* {
              await for (final req in requests) {
                yield req;
              }
            };
          final server = grpc.ConnectionServer([service]);
          final incomingStreamsController =
              StreamController<ServerTransportStream>();
          final connection = _FakeServerTransportConnection(
            incomingStreamsController.stream,
          );
          unawaited(server.serveConnection(connection: connection));

          // Active bidirectional stream: send HEADERS so it transitions to
          // _onDataActive.
          final activeToServer = StreamController<StreamMessage>();
          final activeFromServer = StreamController<StreamMessage>()
            ..stream.listen((_) {});
          incomingStreamsController.add(
            server_utils.TestServerStream(
              activeToServer.stream,
              activeFromServer.sink,
            ),
          );
          activeToServer.add(
            HeadersStreamMessage([
              Header.ascii(':method', 'POST'),
              Header.ascii(':scheme', 'http'),
              Header.ascii(':path', '/Test/Bidirectional'),
              Header.ascii(':authority', 'test'),
              Header.ascii('content-type', 'application/grpc'),
            ]),
          );

          // Second stream opened just before the connection drops, still in
          // _onDataIdle.
          final idleToServer = StreamController<StreamMessage>();
          final idleFromServer = StreamController<StreamMessage>()
            ..stream.listen((_) {});
          incomingStreamsController.add(
            server_utils.TestServerStream(
              idleToServer.stream,
              idleFromServer.sink,
            ),
          );

          // Let the active stream enter _onDataActive, then close
          // incomingStreams so serveConnection's onDone closes
          // onDataReceivedController.
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await incomingStreamsController.close();
          await Future<void>.delayed(const Duration(milliseconds: 10));

          // Now deliver buffered DATA and HEADERS frames as happens after a
          // stall when http2 force-dispatches queued frames before teardown.
          activeToServer.add(DataStreamMessage(frame([0, 0, 0, 1])));
          idleToServer.add(
            HeadersStreamMessage([
              Header.ascii(':method', 'POST'),
              Header.ascii(':scheme', 'http'),
              Header.ascii(':path', '/Test/Bidirectional'),
              Header.ascii(':authority', 'test'),
              Header.ascii('content-type', 'application/grpc'),
            ]),
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));

          await activeToServer.close();
          await activeFromServer.close();
          await idleToServer.close();
          await idleFromServer.done;
          await idleFromServer.close();
        },
        (error, stack) {
          errors.add(error);
        },
      );
      expect(errors, isEmpty);
    },
  );

  test(
    'burst of HTTP/2 DATA frames followed by abrupt EOF does not throw (#836)',
    () async {
      final errors = <Object>[];
      await runZonedGuarded(
        () async {
          final service = server_utils.TestService()
            ..bidirectionalHandler = (call, requests) async* {
              await for (final req in requests) {
                yield req;
              }
            };
          final server = grpc.ConnectionServer([service]);

          final clientToServer = StreamController<List<int>>();
          final serverToClient = StreamController<List<int>>();

          final clientConnection = ClientTransportConnection.viaStreams(
            serverToClient.stream,
            clientToServer.sink,
          );

          // Buffer all client bytes first, simulating frames that pile up in
          // the kernel receive buffer while the server event loop is stalled.
          final bufferedChunks = <List<int>>[];
          final stream = clientConnection.makeRequest([
            Header.ascii(':method', 'POST'),
            Header.ascii(':scheme', 'http'),
            Header.ascii(':path', '/Test/Bidirectional'),
            Header.ascii(':authority', 'test'),
            Header.ascii('content-type', 'application/grpc'),
          ]);
          stream.incomingMessages.listen((_) {}, onError: (_) {});

          // Start the server connection, let initial handshake and stream
          // setup complete.
          final serverIncoming = StreamController<List<int>>();
          final serverConnection = ServerTransportConnection.viaStreams(
            serverIncoming.stream,
            serverToClient.sink,
          );
          unawaited(server.serveConnection(connection: serverConnection));

          var buffering = false;
          clientToServer.stream.listen((chunk) {
            if (buffering) {
              bufferedChunks.add(chunk);
            } else {
              serverIncoming.add(chunk);
            }
          });

          // Send one message so the server stream enters _onDataActive.
          stream.sendData(frame([0, 0, 0, 1]));
          await Future<void>.delayed(const Duration(milliseconds: 30));

          // Simulate an event-loop stall: pause forwarding client bytes while
          // the client queues several DATA frames and then disconnects.
          buffering = true;
          for (var i = 0; i < 5; i++) {
            stream.sendData(frame([0, 0, 0, i + 2]));
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));

          // Deliver the entire burst plus abrupt TCP EOF in one turn.
          for (final chunk in bufferedChunks) {
            serverIncoming.add(chunk);
          }
          await serverIncoming.close();

          await Future<void>.delayed(const Duration(milliseconds: 50));
          await clientConnection.terminate();
          await clientToServer.close();
          await serverToClient.close();
        },
        (error, stack) {
          errors.add(error);
        },
      );
      expect(errors, isEmpty);
    },
  );
}

class _FakeServerTransportConnection implements ServerTransportConnection {
  @override
  final Stream<ServerTransportStream> incomingStreams;

  _FakeServerTransportConnection(this.incomingStreams);

  @override
  Stream<int> get onPingReceived => const Stream<int>.empty();

  @override
  Stream<void> get onFrameReceived => const Stream<void>.empty();

  @override
  Future<void> get onInitialPeerSettingsReceived => Future<void>.value();

  @override
  set onActiveStateChanged(ActiveStateHandler callback) {}

  @override
  Future<void> ping() => Future<void>.value();

  @override
  Future<void> finish() => Future<void>.value();

  @override
  Future<void> terminate([int? errorCode, String? message]) =>
      Future<void>.value();
}
