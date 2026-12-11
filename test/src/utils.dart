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

import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:grpc/src/shared/message.dart';
import 'package:grpc/src/shared/streams.dart';
import 'package:http2/transport.dart';

typedef MessageHandler = void Function(StreamMessage message);

List<int> mockEncode(int value) => List.filled(value, 0);

int mockDecode(List<int> value) => value.length;

Map<String, String> headersToMap(List<Header> headers) => {
  for (var h in headers) ascii.decode(h.name): ascii.decode(h.value),
};

void validateRequestHeaders(
  Map<String, String> headers, {
  String? path,
  String authority = 'test',
  String? timeout,
  Map<String, String>? customHeaders,
}) {
  check(headers[':method']).equals('POST');
  check(headers[':scheme']).equals('https');
  if (path != null) {
    check(headers[':path']).equals(path);
  }
  check(headers[':authority']).equals(authority);
  check(headers['grpc-timeout']).equals(timeout);
  check(headers['content-type']).equals('application/grpc');
  check(headers['te']).equals('trailers');
  check(headers['user-agent']).isNotNull().startsWith('grpc-dart/');

  customHeaders?.forEach((key, value) {
    check(headers[key]).equals(value);
  });
}

void validateResponseHeaders(
  Map<String, String> headers, {
  int status = 200,
  bool allowTrailers = false,
  Map<String, String>? customHeaders,
}) {
  check(headers[':status']).equals('200');
  check(headers['content-type']).isNotNull().startsWith('application/grpc');
  if (!allowTrailers) {
    check(headers.containsKey('grpc-status')).isFalse;
    check(headers.containsKey('grpc-message')).isFalse;
  }
  customHeaders?.forEach((key, value) {
    check(headers[key]).equals(value);
  });
}

void validateResponseTrailers(
  Map<String, String> trailers, {
  int status = 0,
  String? message,
  Map<String, String>? customTrailers,
}) {
  check(trailers['grpc-status']).equals('$status');
  if (message != null) {
    check(trailers['grpc-message']).equals(message);
  }
  customTrailers?.forEach((key, value) {
    check(trailers[key]).equals(value);
  });
}

GrpcMetadata validateMetadataMessage(
  StreamMessage message, {
  bool endStream = false,
}) {
  check(message).isA<HeadersStreamMessage>();
  check(message.endStream).equals(endStream);

  final decoded = GrpcHttpDecoder().convert(message);
  check(decoded).isA<GrpcMetadata>();
  return decoded as GrpcMetadata;
}

GrpcData validateDataMessage(StreamMessage message, {bool endStream = false}) {
  check(message).isA<DataStreamMessage>();
  check(message.endStream).equals(endStream);

  final decoded = GrpcHttpDecoder().convert(message);
  check(decoded).isA<GrpcData>();
  return decoded as GrpcData;
}

void Function(StreamMessage message) headerValidator() {
  return (StreamMessage message) {
    final header = validateMetadataMessage(message, endStream: false);
    validateResponseHeaders(header.metadata, allowTrailers: true);
  };
}

void Function(StreamMessage message) errorTrailerValidator(
  int status,
  String statusMessage, {
  bool validateHeader = false,
}) {
  return (StreamMessage message) {
    final trailer = validateMetadataMessage(message, endStream: true);
    if (validateHeader) {
      validateResponseHeaders(trailer.metadata, allowTrailers: true);
    }
    validateResponseTrailers(
      trailer.metadata,
      status: status,
      message: statusMessage,
    );
  };
}
