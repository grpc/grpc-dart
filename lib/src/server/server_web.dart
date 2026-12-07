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

import '../shared/codec_registry.dart';
import '../shared/io_bits/io_bits.dart'
    show InternetAddress, SecurityContext, Socket, X509Certificate;
import '../shared/status.dart';
import 'interceptor.dart';
import 'server_keepalive.dart';
import 'service.dart';

typedef GrpcErrorHandler = void Function(GrpcError error, StackTrace? trace);

/// Wrapper around grpc_server_credentials, a way to authenticate a server.
abstract class ServerCredentials {
  /// Validates incoming connection. Returns `true` if connection is
  /// allowed to proceed.
  bool validateClient(Socket socket) => true;

  /// Creates [SecurityContext] from these credentials if possible.
  /// Otherwise returns `null`.
  SecurityContext? get securityContext;
}

/// Set of credentials that only allows local TCP connections.
class ServerLocalCredentials extends ServerCredentials {
  ServerLocalCredentials() {
    throw UnsupportedError(
      'ServerLocalCredentials is not supported on the web.',
    );
  }

  @override
  bool validateClient(Socket socket) => throw UnsupportedError(
    'ServerLocalCredentials is not supported on the web.',
  );

  @override
  SecurityContext? get securityContext => null;
}

class ServerTlsCredentials extends ServerCredentials {
  final List<int>? certificate;
  final String? certificatePassword;
  final List<int>? privateKey;
  final String? privateKeyPassword;

  ServerTlsCredentials({
    this.certificate,
    this.certificatePassword,
    this.privateKey,
    this.privateKeyPassword,
  }) {
    throw UnsupportedError('ServerTlsCredentials is not supported on the web.');
  }

  @override
  SecurityContext get securityContext => throw UnsupportedError(
    'ServerTlsCredentials is not supported on the web.',
  );

  @override
  bool validateClient(Socket socket) => true;
}

/// A gRPC server that serves via provided HTTP/2 server connections.
///
/// Not supported on web platforms.
class ConnectionServer {
  ConnectionServer(
    List<Service> services, [
    List<Interceptor> interceptors = const <Interceptor>[],
    List<ServerInterceptor> serverInterceptors = const <ServerInterceptor>[],
    CodecRegistry? codecRegistry,
    GrpcErrorHandler? errorHandler,
    ServerKeepAliveOptions keepAliveOptions = const ServerKeepAliveOptions(),
  ]) {
    throw UnsupportedError('ConnectionServer is not supported on the web.');
  }

  Service? lookupService(String service) =>
      throw UnsupportedError('ConnectionServer is not supported on the web.');

  Future<void> serveConnection({
    required dynamic connection,
    X509Certificate? clientCertificate,
    InternetAddress? remoteAddress,
  }) => throw UnsupportedError('ConnectionServer is not supported on the web.');
}

/// A gRPC server.
///
/// Not supported on web platforms.
class Server extends ConnectionServer {
  @Deprecated('use Server.create() instead')
  Server(
    super.services, [
    super.interceptors,
    super.serverInterceptors,
    super.codecRegistry,
    super.errorHandler,
    super.keepAliveOptions,
  ]);

  Server.create({
    required List<Service> services,
    ServerKeepAliveOptions keepAliveOptions = const ServerKeepAliveOptions(),
    List<Interceptor> interceptors = const <Interceptor>[],
    List<ServerInterceptor> serverInterceptors = const <ServerInterceptor>[],
    CodecRegistry? codecRegistry,
    GrpcErrorHandler? errorHandler,
  }) : super(
         services,
         interceptors,
         serverInterceptors,
         codecRegistry,
         errorHandler,
         keepAliveOptions,
       );

  int? get port =>
      throw UnsupportedError('Server is not supported on the web.');

  @override
  Service? lookupService(String service) =>
      throw UnsupportedError('Server is not supported on the web.');

  Future<void> serve({
    dynamic address,
    int? port,
    ServerCredentials? security,
    dynamic http2ServerSettings,
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) => throw UnsupportedError('Server is not supported on the web.');

  @Deprecated(
    'This is internal functionality, and will be removed in next major version.',
  )
  void serveStream(dynamic stream) =>
      throw UnsupportedError('Server is not supported on the web.');

  Future<void> shutdown() =>
      throw UnsupportedError('Server is not supported on the web.');
}
