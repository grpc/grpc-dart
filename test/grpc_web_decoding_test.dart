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

import 'dart:async';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:grpc/src/client/transport/web_streams.dart';
import 'package:grpc/src/shared/message.dart';
import 'package:test/scaffolding.dart';

void main() {
  test('decoding an empty repeated', () async {
    final data =
        await GrpcWebDecoder()
                .bind(
                  Stream.fromIterable([
                    Uint8List.fromList([0, 0, 0, 0, 0]).buffer,
                  ]),
                )
                .first
            as GrpcData;
    check(data.data).isEmpty;
  });
}
