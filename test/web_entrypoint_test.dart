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

import 'package:grpc/grpc.dart';
import 'package:grpc/grpc_connection_interface.dart' as connection_interface;
import 'package:grpc/grpc_or_grpcweb.dart';
import 'package:test/test.dart';

void main() {
  test('package:grpc/grpc.dart can be imported on the web', () {
    const options = ChannelOptions();
    expect(options.credentials.isSecure, isTrue);
    expect(const ChannelCredentials.insecure().securityContext, isNull);
    expect(
      () => const ChannelCredentials.secure().securityContext,
      throwsUnsupportedError,
    );
    expect(
      () => ClientChannel('localhost').createConnection(),
      throwsUnsupportedError,
    );
    expect(
      () => connection_interface.ClientChannel('localhost').createConnection(),
      throwsUnsupportedError,
    );
  });

  test('GrpcOrGrpcWebClientChannel can be constructed on the web', () {
    final channel = GrpcOrGrpcWebClientChannel.toSingleEndpoint(
      host: 'localhost',
      port: 443,
      transportSecure: true,
    );
    expect(channel, isNotNull);
  });
}
