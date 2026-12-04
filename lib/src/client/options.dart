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

import 'dart:math';

import '../shared/codec_registry.dart';
import 'client_keepalive.dart';
import 'proxy.dart';
import 'transport/http2_credentials.dart';
import 'user_agent_io.dart' if (dart.library.js_interop) 'user_agent_web.dart';

export 'user_agent_io.dart'
    if (dart.library.js_interop) 'user_agent_web.dart'
    show defaultUserAgent;

const defaultIdleTimeout = Duration(minutes: 5);

/// It seems like Google's gRPC endpoints will forcefully close the
/// connection after precisely 1 hour. So we *proactively* refresh our
/// connection after 50 minutes. This will avoid one failed RPC call.
const defaultConnectionTimeOut = Duration(minutes: 50);

typedef BackoffStrategy = Duration Function(Duration? lastBackoff);

// Backoff algorithm from https://github.com/grpc/grpc/blob/master/doc/connection-backoff.md
const _initialBackoff = Duration(seconds: 1);
const _maxBackoff = Duration(seconds: 120);
const _multiplier = 1.6;
const _jitter = 0.2;
final _random = Random();

Duration defaultBackoffStrategy(Duration? lastBackoff) {
  if (lastBackoff == null) return _initialBackoff;
  final jitter = _random.nextDouble() * 2 * _jitter - _jitter;
  final nextBackoff = lastBackoff * (_multiplier + jitter);
  return nextBackoff < _maxBackoff ? nextBackoff : _maxBackoff;
}

/// Options controlling how connections are made on a [ClientChannel].
class ChannelOptions {
  final ChannelCredentials credentials;
  final Duration? idleTimeout;
  final CodecRegistry? codecRegistry;

  /// The maximum time a single connection will be used for new requests.
  final Duration connectionTimeout;

  /// The maximum allowed time to wait for a connection to be established.
  /// If [connectTimeout] is longer than the system level timeout duration,
  /// a timeout may occur sooner than specified in [connectTimeout].
  final Duration? connectTimeout;
  final BackoffStrategy backoffStrategy;
  final String? _userAgent;
  String get userAgent => _userAgent ?? defaultUserAgent;
  final ClientKeepAliveOptions keepAlive;
  final Proxy? proxy;

  /// The maximum size in bytes of a single received message, or `null` for
  /// unlimited.
  ///
  /// Must be non-negative if specified. Can be overridden per RPC via
  /// [CallOptions.maxReceiveMessageLength].
  final int? maxReceiveMessageLength;

  /// The maximum size in bytes of a single sent message, or `null` for
  /// unlimited.
  ///
  /// Checked against the serialized message payload before compression.
  /// Must be non-negative if specified. Can be overridden per RPC via
  /// [CallOptions.maxSendMessageLength].
  final int? maxSendMessageLength;

  const ChannelOptions({
    this.credentials = const ChannelCredentials.secure(),
    this.idleTimeout = defaultIdleTimeout,
    String? userAgent,
    this.backoffStrategy = defaultBackoffStrategy,
    this.connectTimeout,
    this.connectionTimeout = defaultConnectionTimeOut,
    this.codecRegistry,
    this.keepAlive = const ClientKeepAliveOptions(),
    this.proxy,
    this.maxReceiveMessageLength,
    this.maxSendMessageLength,
  }) : assert(
         maxReceiveMessageLength == null || maxReceiveMessageLength >= 0,
         'maxReceiveMessageLength must be non-negative',
       ),
       assert(
         maxSendMessageLength == null || maxSendMessageLength >= 0,
         'maxSendMessageLength must be non-negative',
       ),
       _userAgent = userAgent;
}
