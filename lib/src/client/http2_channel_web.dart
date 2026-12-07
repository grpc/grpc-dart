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

import 'channel.dart';
import 'client_transport_connector_web.dart';
import 'connection.dart';
import 'options.dart';

/// Web stub for [ClientChannel].
///
/// Kept available on web so cross-platform apps guarding `ClientChannel`
/// behind a runtime check (such as `if (!kIsWeb)`) still compile cleanly.
/// Constructing a [ClientChannel] on the web throws [UnsupportedError].
class ClientChannel extends ClientChannelBase {
  final Object host;
  final int port;
  final ChannelOptions options;

  ClientChannel(
    this.host, {
    this.port = 443,
    this.options = const ChannelOptions(),
    super.channelShutdownHandler,
  }) {
    throw UnsupportedError(
      'HTTP/2 ClientChannel is not supported on the web. '
      'Use GrpcWebClientChannel or GrpcOrGrpcWebClientChannel instead.',
    );
  }

  @override
  ClientConnection createConnection() => throw UnsupportedError(
    'HTTP/2 ClientChannel is not supported on the web. '
    'Use GrpcWebClientChannel or GrpcOrGrpcWebClientChannel instead.',
  );
}

/// Web stub for [ClientTransportConnectorChannel].
class ClientTransportConnectorChannel extends ClientChannelBase {
  final ClientTransportConnector transportConnector;
  final ChannelOptions options;

  ClientTransportConnectorChannel(
    this.transportConnector, {
    this.options = const ChannelOptions(),
  }) {
    throw UnsupportedError(
      'ClientTransportConnectorChannel is not supported on the web. '
      'Use GrpcWebClientChannel or GrpcOrGrpcWebClientChannel instead.',
    );
  }

  @override
  ClientConnection createConnection() => throw UnsupportedError(
    'ClientTransportConnectorChannel is not supported on the web. '
    'Use GrpcWebClientChannel or GrpcOrGrpcWebClientChannel instead.',
  );
}
