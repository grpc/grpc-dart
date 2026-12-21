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

@TestOn('browser')
library;

import 'dart:async';

import 'package:checks/checks.dart';
import 'package:grpc/grpc.dart';
import 'package:grpc/grpc_connection_interface.dart' as connection_interface;
import 'package:grpc/grpc_or_grpcweb.dart';
import 'package:http2/transport.dart' show DataStreamMessage, StreamMessage;
import 'package:test/scaffolding.dart';

void main() {
  test('package:grpc/grpc.dart can be imported on the web', () {
    check(supportedAlpnProtocols).deepEquals(['grpc-exp', 'h2']);
    const options = ChannelOptions();
    check(options.credentials.isSecure).isTrue;
    check(const ChannelCredentials.insecure().securityContext).isNull;
    check(
      () => const ChannelCredentials.secure().securityContext,
    ).throws<UnsupportedError>();
    check(() => createSecurityContext(false)).throws<UnsupportedError>();
    check(() => ClientChannel('localhost')).throws<UnsupportedError>();
    check(
      () => connection_interface.ClientChannel('localhost'),
    ).throws<UnsupportedError>();
    check(() => Server.create(services: [])).throws<UnsupportedError>();
    check(() => ConnectionServer([])).throws<UnsupportedError>();
    check(ServerLocalCredentials.new).throws<UnsupportedError>();
    check(ServerTlsCredentials.new).throws<UnsupportedError>();
    check(ComputeEngineAuthenticator.new).throws<UnsupportedError>();
    check(
      () => ServiceAccountAuthenticator('{}', []),
    ).throws<UnsupportedError>();
    check(
      () => ServiceAccountAuthenticator.fromJson({}, []),
    ).throws<UnsupportedError>();
    check(
      () => applicationDefaultCredentialsAuthenticator([]),
    ).throws<UnsupportedError>();
    check(GrpcHttpEncoder.new).throws<UnsupportedError>();
    check(
      () => GrpcHttpEncoder().convert(GrpcData([], isCompressed: false)),
    ).throws<UnsupportedError>();
    final controller = StreamController<GrpcMessage>.broadcast();
    addTearDown(controller.close);
    check(GrpcHttpDecoder.new).throws<UnsupportedError>();
    check(
      () => Stream<StreamMessage>.empty().transform(GrpcHttpDecoder()),
    ).throws<UnsupportedError>();
    check(
      () => GrpcHttpDecoder().bind(const Stream<StreamMessage>.empty()),
    ).throws<UnsupportedError>();
    check(
      () => GrpcHttpDecoder().convert(DataStreamMessage([])),
    ).throws<UnsupportedError>();
    check(
      () => GrpcHttpDecoder().startChunkedConversion(controller.sink),
    ).throws<UnsupportedError>();
    check(
      () => connection_interface.GrpcHttpDecoder().startChunkedConversion(
        controller.sink,
      ),
    ).throws<UnsupportedError>();
  });

  test('GrpcOrGrpcWebClientChannel can be constructed on the web', () {
    final channel = GrpcOrGrpcWebClientChannel.toSingleEndpoint(
      host: 'localhost',
      port: 443,
      transportSecure: true,
    );
    check(channel).isNotNull();
  });
}
