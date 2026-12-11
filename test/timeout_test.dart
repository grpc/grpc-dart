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

import 'dart:async';

import 'package:checks/checks.dart';
import 'package:grpc/grpc.dart';
import 'package:http2/transport.dart';
import 'package:test/expect.dart' show fail;
import 'package:test/scaffolding.dart';

import 'src/client_utils.dart';
import 'src/server_utils.dart';
import 'src/utils.dart';

void main() {
  const dummyValue = 0;

  group('Unit:', () {
    test('Timeouts are converted correctly to header string', () {
      check(toTimeoutString(Duration(microseconds: -1))).equals('1n');
      check(toTimeoutString(Duration(microseconds: 0))).equals('0u');
      check(toTimeoutString(Duration(microseconds: 107))).equals('107u');
      check(
        toTimeoutString(Duration(hours: 2, microseconds: 17)),
      ).equals('7200S');
      check(toTimeoutString(Duration(milliseconds: 1420665))).equals('1420S');
      check(
        toTimeoutString(Duration(seconds: 2, microseconds: 3)),
      ).equals('2000m');
      check(
        toTimeoutString(Duration(seconds: 2, milliseconds: 3)),
      ).equals('2003m');
      check(toTimeoutString(Duration(hours: 17, seconds: 3))).equals('61203S');
      check(toTimeoutString(Duration(minutes: 42))).equals('2520S');
      check(toTimeoutString(Duration(days: 201))).equals('4824H');
    });

    test('Timeouts are converted correctly from header string', () {
      check(fromTimeoutString(null)).isNull;
      check(fromTimeoutString('1n')).equals(Duration(microseconds: 1000));
      check(fromTimeoutString('0u')).equals(Duration(microseconds: 0));
      check(fromTimeoutString('107u')).equals(Duration(microseconds: 107));
      check(fromTimeoutString('7200S')).equals(Duration(hours: 2));
      check(fromTimeoutString('1420S')).equals(Duration(seconds: 1420));
      check(fromTimeoutString('2000m')).equals(Duration(seconds: 2));
      check(fromTimeoutString('2003m')).equals(Duration(milliseconds: 2003));
      check(fromTimeoutString('17H')).equals(Duration(hours: 17));
      check(fromTimeoutString('157M')).equals(Duration(minutes: 157));
      check(fromTimeoutString('1')).isNull;
      check(fromTimeoutString('202')).isNull;
      check(fromTimeoutString('1s')).isNull;
      check(fromTimeoutString('ab')).isNull;
      check(fromTimeoutString('-1S')).equals(Duration(seconds: -1));
    });
  });

  group('Client:', () {
    late ClientHarness harness;

    setUp(() {
      harness = ClientHarness()..setUp();
    });

    tearDown(() {
      harness.tearDown();
    });

    test('Calls time out if deadline is exceeded', () async {
      void handleRequest(StreamMessage message) {
        validateDataMessage(message);
        final delay = Future.delayed(Duration(milliseconds: 2));
        check(delay).completes();
        delay.then((_) {
          try {
            harness
              ..sendResponseHeader()
              ..sendResponseValue(dummyValue)
              ..sendResponseTrailer();
          } catch (error) {
            check(error).isA<StateError>();
          }
        });
      }

      final timeout = Duration(microseconds: 1);
      await harness.runFailureTest(
        clientCall: harness.client.unary(
          dummyValue,
          options: CallOptions(timeout: timeout),
        ),
        expectedException: GrpcError.deadlineExceeded('Deadline exceeded'),
        expectedPath: '/Test/Unary',
        expectedTimeout: timeout,
        serverHandlers: [handleRequest],
      );
    });
  });

  group('Server:', () {
    late ServerHarness harness;

    setUp(() {
      harness = ServerHarness()..setUp();
    });

    tearDown(() {
      harness.tearDown();
    });

    test('Calls time out if deadline is exceeded', () async {
      final handlerFinished = Completer<void>();
      Future<int> methodHandler(ServiceCall call, Future<int> request) async {
        try {
          check(call.isTimedOut).isFalse;
          await Future.delayed(Duration(milliseconds: 50));
          check(call.isTimedOut).isTrue;
          try {
            await request;
          } catch (error) {
            check(
              error,
            ).equals(GrpcError.deadlineExceeded('Deadline exceeded'));
            return dummyValue;
          }
          fail('Did not throw');
        } catch (error, stack) {
          registerException(error, stack);
        } finally {
          handlerFinished.complete();
        }
        return dummyValue;
      }

      harness
        ..service.unaryHandler = methodHandler
        ..expectErrorResponse(StatusCode.deadlineExceeded, 'Deadline exceeded')
        ..sendRequestHeader('/Test/Unary', timeout: Duration(microseconds: 1));
      await Future.wait([handlerFinished.future, harness.fromServer.done]);
    });
  }, testOn: 'vm');
}
