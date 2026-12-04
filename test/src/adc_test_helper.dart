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
import 'dart:convert';
import 'dart:io';

import 'package:grpc/grpc.dart';
import 'package:http/http.dart' as http;

final class _MockHttpClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;
  var closed = false;

  _MockHttpClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);

  @override
  void close() {
    closed = true;
    super.close();
  }
}

http.StreamedResponse _jsonResponse(
  Map<String, Object?> body, {
  int statusCode = 200,
}) => http.StreamedResponse(
  Stream.value(utf8.encode(jsonEncode(body))),
  statusCode,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<String> _readBody(http.BaseRequest request) async =>
    utf8.decode(await request.finalize().toBytes());

Future<void> main(List<String> args) async {
  final scenario = args.first;
  final clients = <_MockHttpClient>[];
  final recordedRequests = <Map<String, Object?>>[];

  Future<void> run(
    Future<http.StreamedResponse> Function(http.BaseRequest request) handler,
    Future<Map<String, Object?>> Function() body,
  ) async {
    final result = await http.runWithClient(body, () {
      final client = _MockHttpClient(handler);
      clients.add(client);
      return client;
    });
    stdout.writeln(
      jsonEncode({
        ...result,
        'requests': recordedRequests,
        'clientCount': clients.length,
        'allClientsClosed': clients.every((c) => c.closed),
      }),
    );
  }

  switch (scenario) {
    case 'authorized_user':
      await run(
        (request) async {
          final body = await _readBody(request);
          recordedRequests.add({
            'method': request.method,
            'url': request.url.toString(),
            'body': body,
          });
          return _jsonResponse({
            'access_token': 'au-token-1',
            'token_type': 'Bearer',
            'expires_in': 3600,
          });
        },
        () async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticator([
                'https://www.googleapis.com/auth/cloud-platform',
              ]);
          final metadata = <String, String>{};
          await authenticator.authenticate(
            metadata,
            'https://example.com/pkg.Svc',
          );
          return {'metadata': metadata};
        },
      );

    case 'service_account':
      await run(
        (request) async {
          final body = await _readBody(request);
          recordedRequests.add({
            'method': request.method,
            'url': request.url.toString(),
            'body': body,
          });
          return _jsonResponse({
            'access_token': 'sa-token-1',
            'token_type': 'Bearer',
            'expires_in': 3600,
          });
        },
        () async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticator([
                'https://www.googleapis.com/auth/cloud-platform',
              ]);
          final metadata = <String, String>{};
          await authenticator.authenticate(
            metadata,
            'https://example.com/pkg.Svc',
          );
          return {'metadata': metadata};
        },
      );

    case 'impersonated_service_account':
      await run(
        (request) async {
          final body = await _readBody(request);
          recordedRequests.add({
            'method': request.method,
            'url': request.url.toString(),
            'authorization': request.headers['Authorization'],
            'body': body,
          });
          if (request.url.host == 'oauth2.googleapis.com') {
            return _jsonResponse({
              'access_token': 'source-token-1',
              'token_type': 'Bearer',
              'expires_in': 3600,
            });
          }
          if (request.url.host == 'iamcredentials.googleapis.com') {
            return _jsonResponse({
              'accessToken': 'impersonated-token-1',
              'expireTime': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
            });
          }
          return _jsonResponse({'error': 'unexpected url'}, statusCode: 404);
        },
        () async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticator([
                'https://www.googleapis.com/auth/cloud-platform',
              ]);
          final metadata = <String, String>{};
          await authenticator.authenticate(
            metadata,
            'https://example.com/pkg.Svc',
          );
          return {'metadata': metadata};
        },
      );

    case 'external_account':
      await run(
        (request) async {
          final body = await _readBody(request);
          recordedRequests.add({
            'method': request.method,
            'url': request.url.toString(),
            'authorization': request.headers['Authorization'],
            'body': body,
          });
          if (request.url.host == 'sts.googleapis.com') {
            return _jsonResponse({
              'access_token': 'sts-token-1',
              'issued_token_type':
                  'urn:ietf:params:oauth:token-type:access_token',
              'token_type': 'Bearer',
              'expires_in': 3600,
            });
          }
          if (request.url.host == 'iamcredentials.googleapis.com') {
            return _jsonResponse({
              'accessToken': 'wif-impersonated-token-1',
              'expireTime': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
            });
          }
          return _jsonResponse({'error': 'unexpected url'}, statusCode: 404);
        },
        () async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticator([
                'https://www.googleapis.com/auth/cloud-platform',
              ]);
          final metadata = <String, String>{};
          await authenticator.authenticate(
            metadata,
            'https://example.com/pkg.Svc',
          );
          return {'metadata': metadata};
        },
      );

    case 'metadata_server':
      await run(
        (request) async {
          recordedRequests.add({
            'method': request.method,
            'url': request.url.toString(),
            'metadataFlavor': request.headers['Metadata-Flavor'],
          });
          final path = request.url.path;
          if (path.endsWith('/token')) {
            return _jsonResponse({
              'access_token': 'gce-token-1',
              'token_type': 'Bearer',
              'expires_in': 3600,
            });
          }
          if (path.endsWith('/scopes')) {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode('https://www.googleapis.com/auth/cloud-platform\n'),
              ),
              200,
            );
          }
          if (path.endsWith('/universe-domain')) {
            return http.StreamedResponse(
              Stream.value(utf8.encode('googleapis.com')),
              200,
            );
          }
          return _jsonResponse({'error': 'unexpected path'}, statusCode: 404);
        },
        () async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticator([
                'https://www.googleapis.com/auth/cloud-platform',
              ]);
          final metadata = <String, String>{};
          await authenticator.authenticate(
            metadata,
            'https://example.com/pkg.Svc',
          );
          return {'metadata': metadata};
        },
      );

    case 'external_account_refresh_and_recovery':
      final subjectTokenFile = File(args[1]);
      var iamAttempt = 0;
      late DateTime initialExpiry;
      final secondAttemptFailed = Completer<void>();
      await run(
        (request) async {
          final body = await _readBody(request);
          recordedRequests.add({
            'method': request.method,
            'url': request.url.toString(),
            'body': body,
          });
          if (request.url.host == 'sts.googleapis.com') {
            return _jsonResponse({
              'access_token': 'sts-token',
              'issued_token_type':
                  'urn:ietf:params:oauth:token-type:access_token',
              'token_type': 'Bearer',
              'expires_in': 3600,
            });
          }
          if (request.url.host == 'iamcredentials.googleapis.com') {
            iamAttempt++;
            if (iamAttempt == 1) {
              // Short-lived token within the 30s premature refresh window.
              initialExpiry = DateTime.now().toUtc().add(
                const Duration(milliseconds: 250),
              );
              return _jsonResponse({
                'accessToken': 'wif-token-initial',
                'expireTime': initialExpiry.toIso8601String(),
              });
            }
            if (iamAttempt == 2) {
              // Transient failure during premature refresh.
              if (!secondAttemptFailed.isCompleted) {
                secondAttemptFailed.complete();
              }
              return _jsonResponse({
                'error': 'transient failure',
              }, statusCode: 503);
            }
            return _jsonResponse({
              'accessToken': 'wif-token-recovered',
              'expireTime': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
            });
          }
          return _jsonResponse({'error': 'unexpected url'}, statusCode: 404);
        },
        () async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticator([
                'https://www.googleapis.com/auth/cloud-platform',
              ]);
          final metadata1 = <String, String>{};
          await authenticator.authenticate(
            metadata1,
            'https://example.com/pkg.Svc',
          );

          // Wait for both the premature refresh failure and initial expiry.
          await secondAttemptFailed.future;
          while (!DateTime.now().toUtc().isAfter(initialExpiry)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          // Let the failed premature refresh clear its in-flight future.
          await Future<void>.delayed(const Duration(milliseconds: 20));

          // Rotate the subject token on disk before the next fetch.
          subjectTokenFile.writeAsStringSync('rotated-oidc-subject-token');

          final metadata2 = <String, String>{};
          await authenticator.authenticate(
            metadata2,
            'https://example.com/pkg.Svc',
          );
          return {'metadata1': metadata1, 'metadata2': metadata2};
        },
      );

    case 'expect_error':
      await run(
        (request) async =>
            _jsonResponse({'error': 'unexpected request'}, statusCode: 500),
        () async {
          try {
            await applicationDefaultCredentialsAuthenticator([
              'https://www.googleapis.com/auth/cloud-platform',
            ]);
            return {'threw': false};
          } catch (e) {
            return {
              'threw': true,
              'errorType': e.runtimeType.toString(),
              'errorMessage': e.toString(),
            };
          }
        },
      );

    default:
      stderr.writeln('Unknown scenario: $scenario');
      exitCode = 2;
  }
}
