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

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:googleapis_auth/auth_io.dart' as auth;
import 'package:grpc/src/auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _SpyClient extends http.BaseClient {
  var closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    throw UnsupportedError('Unexpected HTTP request: ${request.url}');
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

final class _FakeAutoRefreshingAuthClient extends http.BaseClient
    implements auth.AutoRefreshingAuthClient {
  final http.Client _baseClient;
  final String? _quotaProject;
  @override
  final auth.AccessCredentials credentials;
  var closed = false;
  final _updates = StreamController<auth.AccessCredentials>.broadcast();

  _FakeAutoRefreshingAuthClient(
    this._baseClient,
    this.credentials, {
    String? quotaProject,
  }) : _quotaProject = quotaProject;

  @override
  Stream<auth.AccessCredentials> get credentialUpdates => _updates.stream;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final forwarded = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..headers['Authorization'] = 'Bearer ${credentials.accessToken.data}';
    if (_quotaProject != null) {
      forwarded.headers['X-Goog-User-Project'] = _quotaProject;
    }
    return _baseClient.send(forwarded);
  }

  @override
  void close() {
    closed = true;
    _updates.close();
    super.close();
  }
}

auth.AccessCredentials _credentials(String token, Duration ttl) =>
    auth.AccessCredentials(
      auth.AccessToken('Bearer', token, DateTime.now().toUtc().add(ttl)),
      null,
      const ['https://www.googleapis.com/auth/cloud-platform'],
    );

Future<void> _withSpyClients(
  Future<void> Function(List<_SpyClient> clients) body,
) {
  final clients = <_SpyClient>[];
  return http.runWithClient(() => body(clients), () {
    final client = _SpyClient();
    clients.add(client);
    return client;
  });
}

Future<Map<String, dynamic>> _runAdcHelper(
  String scenario, {
  List<String> extraArgs = const [],
  Map<String, String> envOverrides = const {},
}) async {
  final env = Map<String, String>.of(Platform.environment)
    ..remove('GOOGLE_APPLICATION_CREDENTIALS')
    ..remove('GOOGLE_CLOUD_QUOTA_PROJECT')
    ..addAll(envOverrides);

  final result = await Process.run(
    Platform.resolvedExecutable,
    ['test/src/adc_test_helper.dart', scenario, ...extraArgs],
    environment: env,
    includeParentEnvironment: false,
  );
  if (result.exitCode != 0) {
    fail(
      'ADC helper ($scenario) failed with exit code ${result.exitCode}\n'
      'stdout: ${result.stdout}\n'
      'stderr: ${result.stderr}',
    );
  }
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

void main() {
  group('applicationDefaultCredentialsAuthenticator (unit)', () {
    test(
      'reuses initial credentials, ignores URI changes, and closes clients',
      () async {
        var factoryCalls = 0;
        final authClients = <_FakeAutoRefreshingAuthClient>[];
        final seenScopes = <List<String>>[];

        await _withSpyClients((httpClients) async {
          final inputScopes = ['scope-a'];
          final authenticator =
              await applicationDefaultCredentialsAuthenticatorForTesting(
                inputScopes,
                clientFactory: ({required scopes, baseClient}) async {
                  factoryCalls++;
                  seenScopes.add(List.of(scopes));
                  final client = _FakeAutoRefreshingAuthClient(
                    baseClient!,
                    _credentials('tok-initial', const Duration(hours: 1)),
                    quotaProject: 'my-quota-project',
                  );
                  authClients.add(client);
                  return client;
                },
              );
          // Mutating caller-owned scopes list must not affect future fetches.
          inputScopes.add('mutated-scope');

          expect(factoryCalls, 1);
          expect(authClients.single.closed, isTrue);
          expect(httpClients.single.closed, isTrue);

          final metadata1 = <String, String>{};
          await authenticator.authenticate(
            metadata1,
            'https://example.com/pkg.ServiceA',
          );
          expect(metadata1['authorization'], 'Bearer tok-initial');
          expect(metadata1['X-Goog-User-Project'], 'my-quota-project');
          expect(factoryCalls, 1);

          // Calling a different gRPC service URI must not re-fetch ADC tokens.
          final metadata2 = <String, String>{};
          await authenticator.authenticate(
            metadata2,
            'https://example.com/pkg.ServiceB',
          );
          expect(metadata2['authorization'], 'Bearer tok-initial');
          expect(metadata2['X-Goog-User-Project'], 'my-quota-project');
          expect(factoryCalls, 1);
          expect(seenScopes, [
            ['scope-a'],
          ]);
          expect(httpClients.every((c) => c.closed), isTrue);
        });
      },
    );

    test(
      'omits X-Goog-User-Project when absent and updates it on refresh',
      () async {
        var attempt = 0;
        final authClients = <_FakeAutoRefreshingAuthClient>[];
        late auth.AccessCredentials initialCreds;
        final secondAttemptCalled = Completer<void>();

        await _withSpyClients((httpClients) async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticatorForTesting(
                const ['scope-a'],
                clientFactory: ({required scopes, baseClient}) async {
                  attempt++;
                  final creds = _credentials(
                    'tok-$attempt',
                    attempt == 1
                        ? const Duration(milliseconds: 250)
                        : const Duration(hours: 1),
                  );
                  if (attempt == 1) {
                    initialCreds = creds;
                  } else if (!secondAttemptCalled.isCompleted) {
                    secondAttemptCalled.complete();
                  }
                  final client = _FakeAutoRefreshingAuthClient(
                    baseClient!,
                    creds,
                    quotaProject: attempt == 1 ? null : 'updated-quota-project',
                  );
                  authClients.add(client);
                  return client;
                },
              );

          final metadata1 = <String, String>{};
          await authenticator.authenticate(
            metadata1,
            'https://example.com/pkg.Svc',
          );
          expect(metadata1['authorization'], 'Bearer tok-1');
          expect(metadata1.containsKey('X-Goog-User-Project'), isFalse);

          // Initial token was within the 30s premature refresh window, so a
          // background refresh already triggered. Wait for it and expiry, then
          // confirm subsequent calls receive the refreshed token and quota
          // project.
          await secondAttemptCalled.future;
          while (!initialCreds.accessToken.hasExpired) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }

          final metadata2 = <String, String>{};
          await authenticator.authenticate(
            metadata2,
            'https://example.com/pkg.Svc',
          );
          expect(metadata2['authorization'], 'Bearer tok-2');
          expect(metadata2['X-Goog-User-Project'], 'updated-quota-project');
          expect(authClients.every((c) => c.closed), isTrue);
          expect(httpClients.every((c) => c.closed), isTrue);
        });
      },
    );

    test(
      'closes http client when initial credential acquisition fails',
      () async {
        await _withSpyClients((httpClients) async {
          await expectLater(
            applicationDefaultCredentialsAuthenticatorForTesting(
              const ['scope-a'],
              clientFactory: ({required scopes, baseClient}) async {
                throw StateError('initial ADC failure');
              },
            ),
            throwsA(isA<StateError>()),
          );
          expect(httpClients, hasLength(1));
          expect(httpClients.single.closed, isTrue);
        });
      },
    );

    test(
      'deduplicates concurrent refreshes and recovers from transient failures',
      () async {
        var attempt = 0;
        final failCompleter = Completer<auth.AutoRefreshingAuthClient>();
        final recoverCompleter = Completer<auth.AutoRefreshingAuthClient>();
        late http.Client recoverBaseClient;
        late auth.AccessCredentials initialCreds;

        await _withSpyClients((httpClients) async {
          final authenticator =
              await applicationDefaultCredentialsAuthenticatorForTesting(
                const ['scope-a'],
                clientFactory: ({required scopes, baseClient}) {
                  attempt++;
                  if (attempt == 1) {
                    initialCreds = _credentials(
                      'tok-1',
                      const Duration(milliseconds: 20),
                    );
                    return Future.value(
                      _FakeAutoRefreshingAuthClient(
                        baseClient!,
                        initialCreds,
                        quotaProject: 'proj-1',
                      ),
                    );
                  }
                  if (attempt == 2) {
                    return failCompleter.future;
                  }
                  recoverBaseClient = baseClient!;
                  return recoverCompleter.future;
                },
              );

          // Wait for initial token to expire before first authenticate so no
          // premature refresh fires; authenticate must discard expired initial
          // credentials and trigger attempt 2.
          while (!initialCreds.accessToken.hasExpired) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }

          final m1 = <String, String>{};
          final m2 = <String, String>{};
          final f1 = authenticator.authenticate(m1, 'https://example.com/a');
          final f2 = authenticator.authenticate(m2, 'https://example.com/b');
          expect(attempt, 2);

          final check1 = expectLater(f1, throwsA(isA<Exception>()));
          final check2 = expectLater(f2, throwsA(isA<Exception>()));
          failCompleter.completeError(Exception('transient 503'));
          await Future.wait([check1, check2]);
          expect(httpClients.every((c) => c.closed), isTrue);

          // Concurrent retry after failure should deduplicate and succeed.
          final m3 = <String, String>{};
          final m4 = <String, String>{};
          final f3 = authenticator.authenticate(m3, 'https://example.com/a');
          final f4 = authenticator.authenticate(m4, 'https://example.com/b');
          expect(attempt, 3);

          recoverCompleter.complete(
            _FakeAutoRefreshingAuthClient(
              recoverBaseClient,
              _credentials('tok-recovered', const Duration(hours: 1)),
              quotaProject: 'proj-recovered',
            ),
          );
          await Future.wait([f3, f4]);

          expect(m3['authorization'], 'Bearer tok-recovered');
          expect(m3['X-Goog-User-Project'], 'proj-recovered');
          expect(m4['authorization'], 'Bearer tok-recovered');
          expect(m4['X-Goog-User-Project'], 'proj-recovered');
          expect(httpClients.every((c) => c.closed), isTrue);
        });
      },
    );
  });

  group('applicationDefaultCredentialsAuthenticator (end-to-end ADC files)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('grpc_adc_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    File writeJsonFile(String name, Map<String, Object?> data) {
      final file = File(p.join(tempDir.path, name));
      file.writeAsStringSync(jsonEncode(data));
      return file;
    }

    test('supports authorized_user credentials and quota_project_id', () async {
      final adcFile = writeJsonFile('authorized_user.json', {
        'type': 'authorized_user',
        'client_id': 'test-client-id',
        'client_secret': 'test-client-secret',
        'refresh_token': 'test-refresh-token',
        'quota_project_id': 'auth-user-quota',
      });

      final output = await _runAdcHelper(
        'authorized_user',
        envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path},
      );

      final metadata = output['metadata'] as Map<String, dynamic>;
      expect(metadata['authorization'], 'Bearer au-token-1');
      expect(metadata['X-Goog-User-Project'], 'auth-user-quota');
      expect(output['allClientsClosed'], isTrue);
      expect(output['requests'], hasLength(1));
    });

    test('respects GOOGLE_CLOUD_QUOTA_PROJECT over quota_project_id', () async {
      final adcFile = writeJsonFile('authorized_user.json', {
        'type': 'authorized_user',
        'client_id': 'test-client-id',
        'client_secret': 'test-client-secret',
        'refresh_token': 'test-refresh-token',
        'quota_project_id': 'file-quota',
      });

      final output = await _runAdcHelper(
        'authorized_user',
        envOverrides: {
          'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path,
          'GOOGLE_CLOUD_QUOTA_PROJECT': 'env-quota-override',
        },
      );

      final metadata = output['metadata'] as Map<String, dynamic>;
      expect(metadata['authorization'], 'Bearer au-token-1');
      expect(metadata['X-Goog-User-Project'], 'env-quota-override');
      expect(output['allClientsClosed'], isTrue);
    });

    test('supports service_account credentials and quota_project_id', () async {
      final privateKey = File('test/data/localhost.key').readAsStringSync();
      final adcFile = writeJsonFile('service_account.json', {
        'type': 'service_account',
        'project_id': 'test-project',
        'private_key_id': 'key-123',
        'private_key': privateKey,
        'client_email': 'sa@test-project.iam.gserviceaccount.com',
        'client_id': '1234567890',
        'quota_project_id': 'sa-quota',
      });

      final output = await _runAdcHelper(
        'service_account',
        envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path},
      );

      final metadata = output['metadata'] as Map<String, dynamic>;
      expect(metadata['authorization'], 'Bearer sa-token-1');
      expect(metadata['X-Goog-User-Project'], 'sa-quota');
      expect(output['allClientsClosed'], isTrue);
      expect(output['requests'], hasLength(1));
    });

    test(
      'supports impersonated_service_account credentials with delegates and quota_project_id',
      () async {
        final adcFile = writeJsonFile('impersonated.json', {
          'type': 'impersonated_service_account',
          'service_account_impersonation_url':
              'https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/target@my-proj.iam.gserviceaccount.com:generateAccessToken',
          'delegates': [
            'projects/-/serviceAccounts/delegate@my-proj.iam.gserviceaccount.com',
          ],
          'quota_project_id': 'imp-quota',
          'source_credentials': {
            'type': 'authorized_user',
            'client_id': 'source-client-id',
            'client_secret': 'source-client-secret',
            'refresh_token': 'source-refresh-token',
          },
        });

        final output = await _runAdcHelper(
          'impersonated_service_account',
          envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path},
        );

        final metadata = output['metadata'] as Map<String, dynamic>;
        expect(metadata['authorization'], 'Bearer impersonated-token-1');
        expect(metadata['X-Goog-User-Project'], 'imp-quota');
        expect(output['allClientsClosed'], isTrue);

        final requests = (output['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(requests, hasLength(2));
        expect(requests[0]['url'], contains('oauth2.googleapis.com'));
        expect(requests[1]['url'], contains('iamcredentials.googleapis.com'));
        expect(requests[1]['authorization'], 'Bearer source-token-1');
        final iamBody =
            jsonDecode(requests[1]['body'] as String) as Map<String, dynamic>;
        expect(iamBody['delegates'], [
          'projects/-/serviceAccounts/delegate@my-proj.iam.gserviceaccount.com',
        ]);
      },
    );

    test(
      'supports external_account (Workload Identity Federation) direct STS exchange',
      () async {
        final subjectTokenFile = File(p.join(tempDir.path, 'subject_token'));
        subjectTokenFile.writeAsStringSync('my-oidc-subject-token');

        final adcFile = writeJsonFile('external_account.json', {
          'type': 'external_account',
          'audience':
              '//iam.googleapis.com/projects/123/locations/global/workloadIdentityPools/pool/providers/prov',
          'subject_token_type': 'urn:ietf:params:oauth:token-type:jwt',
          'token_url': 'https://sts.googleapis.com/v1/token',
          'credential_source': {'file': subjectTokenFile.path},
          'quota_project_id': 'wif-quota',
        });

        final output = await _runAdcHelper(
          'external_account',
          envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path},
        );

        final metadata = output['metadata'] as Map<String, dynamic>;
        expect(metadata['authorization'], 'Bearer sts-token-1');
        expect(metadata['X-Goog-User-Project'], 'wif-quota');
        expect(output['allClientsClosed'], isTrue);

        final requests = (output['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(requests, hasLength(1));
        expect(requests[0]['url'], 'https://sts.googleapis.com/v1/token');
        final stsBody =
            jsonDecode(requests[0]['body'] as String) as Map<String, dynamic>;
        expect(stsBody['subjectToken'], 'my-oidc-subject-token');
      },
    );

    test(
      'supports external_account with service_account_impersonation_url',
      () async {
        final subjectTokenFile = File(p.join(tempDir.path, 'subject_token'));
        subjectTokenFile.writeAsStringSync('my-oidc-subject-token');

        final adcFile = writeJsonFile('external_account_imp.json', {
          'type': 'external_account',
          'audience':
              '//iam.googleapis.com/projects/123/locations/global/workloadIdentityPools/pool/providers/prov',
          'subject_token_type': 'urn:ietf:params:oauth:token-type:jwt',
          'token_url': 'https://sts.googleapis.com/v1/token',
          'service_account_impersonation_url':
              'https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/wif-sa@my-proj.iam.gserviceaccount.com:generateAccessToken',
          'credential_source': {'file': subjectTokenFile.path},
          'quota_project_id': 'wif-imp-quota',
        });

        final output = await _runAdcHelper(
          'external_account',
          envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path},
        );

        final metadata = output['metadata'] as Map<String, dynamic>;
        expect(metadata['authorization'], 'Bearer wif-impersonated-token-1');
        expect(metadata['X-Goog-User-Project'], 'wif-imp-quota');
        expect(output['allClientsClosed'], isTrue);

        final requests = (output['requests'] as List)
            .cast<Map<String, dynamic>>();
        expect(requests, hasLength(2));
        expect(requests[0]['url'], 'https://sts.googleapis.com/v1/token');
        expect(requests[1]['url'], contains('iamcredentials.googleapis.com'));
        expect(requests[1]['authorization'], 'Bearer sts-token-1');
      },
    );

    test(
      'refreshes expired external_account credentials and recovers after transient error',
      () async {
        final subjectTokenFile = File(p.join(tempDir.path, 'subject_token'));
        subjectTokenFile.writeAsStringSync('initial-oidc-subject-token');

        final adcFile = writeJsonFile('external_account_refresh.json', {
          'type': 'external_account',
          'audience':
              '//iam.googleapis.com/projects/123/locations/global/workloadIdentityPools/pool/providers/prov',
          'subject_token_type': 'urn:ietf:params:oauth:token-type:jwt',
          'token_url': 'https://sts.googleapis.com/v1/token',
          'service_account_impersonation_url':
              'https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/wif-sa@my-proj.iam.gserviceaccount.com:generateAccessToken',
          'credential_source': {'file': subjectTokenFile.path},
          'quota_project_id': 'wif-refresh-quota',
        });

        final output = await _runAdcHelper(
          'external_account_refresh_and_recovery',
          extraArgs: [subjectTokenFile.path],
          envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': adcFile.path},
        );

        final metadata1 = output['metadata1'] as Map<String, dynamic>;
        final metadata2 = output['metadata2'] as Map<String, dynamic>;
        expect(metadata1['authorization'], 'Bearer wif-token-initial');
        expect(metadata1['X-Goog-User-Project'], 'wif-refresh-quota');
        expect(metadata2['authorization'], 'Bearer wif-token-recovered');
        expect(metadata2['X-Goog-User-Project'], 'wif-refresh-quota');
        expect(output['allClientsClosed'], isTrue);

        // Verify the rotated subject token on disk was picked up on refresh.
        final stsRequests = (output['requests'] as List)
            .cast<Map<String, dynamic>>()
            .where((r) => r['url'] == 'https://sts.googleapis.com/v1/token')
            .toList();
        expect(stsRequests.length, greaterThanOrEqualTo(3));
        final lastStsBody =
            jsonDecode(stsRequests.last['body'] as String)
                as Map<String, dynamic>;
        expect(lastStsBody['subjectToken'], 'rotated-oidc-subject-token');
      },
    );

    test(
      'throws immediately when GOOGLE_APPLICATION_CREDENTIALS file is missing',
      () async {
        final missingPath = p.join(tempDir.path, 'does_not_exist.json');
        final output = await _runAdcHelper(
          'expect_error',
          envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': missingPath},
        );
        expect(output['threw'], isTrue);
        expect(output['allClientsClosed'], isTrue);
      },
    );

    test(
      'throws immediately when GOOGLE_APPLICATION_CREDENTIALS contains invalid JSON',
      () async {
        final badFile = File(p.join(tempDir.path, 'bad.json'))
          ..writeAsStringSync('{not valid json');
        final output = await _runAdcHelper(
          'expect_error',
          envOverrides: {'GOOGLE_APPLICATION_CREDENTIALS': badFile.path},
        );
        expect(output['threw'], isTrue);
        expect(output['allClientsClosed'], isTrue);
      },
    );

    test(
      'falls back to GCE metadata server when no ADC file is present',
      () async {
        final output = await _runAdcHelper(
          'metadata_server',
          envOverrides: {'HOME': tempDir.path, 'APPDATA': tempDir.path},
        );

        final metadata = output['metadata'] as Map<String, dynamic>;
        expect(metadata['authorization'], 'Bearer gce-token-1');
        expect(metadata.containsKey('X-Goog-User-Project'), isFalse);
        expect(output['allClientsClosed'], isTrue);
      },
    );
  });
}
