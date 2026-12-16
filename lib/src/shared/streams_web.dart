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

import 'dart:convert';

import 'message.dart';

class GrpcHttpEncoder extends Converter<GrpcMessage, dynamic> {
  GrpcHttpEncoder() {
    throw UnsupportedError('GrpcHttpEncoder is not supported on the web.');
  }

  @override
  dynamic convert(GrpcMessage input) =>
      throw UnsupportedError('GrpcHttpEncoder is not supported on the web.');
}

class GrpcHttpDecoder extends Converter<Never, GrpcMessage> {
  /// `true` if this decoder is used for decoding responses.
  final bool forResponse;

  GrpcHttpDecoder({this.forResponse = false}) {
    throw UnsupportedError('GrpcHttpDecoder is not supported on the web.');
  }

  @override
  GrpcMessage convert(Object? input) =>
      throw UnsupportedError('GrpcHttpDecoder is not supported on the web.');

  @override
  Never startChunkedConversion(Sink<GrpcMessage> sink) =>
      throw UnsupportedError('GrpcHttpDecoder is not supported on the web.');

  @override
  Stream<GrpcMessage> bind(Stream<Object?> stream) =>
      throw UnsupportedError('GrpcHttpDecoder is not supported on the web.');
}
