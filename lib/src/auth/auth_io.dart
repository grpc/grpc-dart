// Copyright (c) 2023, the gRPC project authors. Please see the AUTHORS file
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

import 'package:googleapis_auth/auth_io.dart' as auth;
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import 'auth.dart';

class ComputeEngineAuthenticator extends HttpBasedAuthenticator {
  @override
  Future<auth.AccessCredentials> obtainCredentialsWithClient(
    http.Client client,
    String uri,
  ) => auth.obtainAccessCredentialsViaMetadataServer(client);
}

class ServiceAccountAuthenticator extends HttpBasedAuthenticator {
  late auth.ServiceAccountCredentials _serviceAccountCredentials;
  final List<String> _scopes;
  String? _projectId;

  ServiceAccountAuthenticator.fromJson(
    Map<String, dynamic> serviceAccountJson,
    this._scopes,
  ) : _serviceAccountCredentials = auth.ServiceAccountCredentials.fromJson(
        serviceAccountJson,
      ),
      _projectId = serviceAccountJson['project_id'];

  factory ServiceAccountAuthenticator(
    String serviceAccountJsonString,
    List<String> scopes,
  ) => ServiceAccountAuthenticator.fromJson(
    jsonDecode(serviceAccountJsonString),
    scopes,
  );

  String? get projectId => _projectId;

  @override
  Future<auth.AccessCredentials> obtainCredentialsWithClient(
    http.Client client,
    String uri,
  ) => auth.obtainAccessCredentialsViaServiceAccount(
    _serviceAccountCredentials,
    _scopes,
    client,
  );
}

typedef _AdcClientFactory =
    Future<auth.AutoRefreshingAuthClient> Function({
      required List<String> scopes,
      http.Client? baseClient,
    });

/// Intercepts a synthetic probe request sent through an
/// [auth.AutoRefreshingAuthClient] to discover the `X-Goog-User-Project`
/// header configured by `package:googleapis_auth` without making a network
/// request.
class _QuotaProjectCapturingClient extends http.BaseClient {
  static final _probeUri = Uri.parse('https://grpc-adc-probe.invalid/');

  final http.Client _inner;
  String? quotaProject;

  _QuotaProjectCapturingClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url == _probeUri) {
      quotaProject =
          request.headers['X-Goog-User-Project'] ??
          request.headers['x-goog-user-project'];
      return Future.value(http.StreamedResponse(const Stream.empty(), 200));
    }
    return _inner.send(request);
  }
}

class _ApplicationDefaultCredentialsAuthenticator
    extends HttpBasedAuthenticator {
  final List<String> _scopes;
  final _AdcClientFactory _clientFactory;
  auth.AccessCredentials? _initialCredentials;
  String? _quotaProject;

  _ApplicationDefaultCredentialsAuthenticator._(
    this._scopes,
    this._clientFactory,
    this._initialCredentials,
    this._quotaProject,
  );

  static Future<_ApplicationDefaultCredentialsAuthenticator> create(
    List<String> scopes, {
    _AdcClientFactory clientFactory =
        auth.clientViaApplicationDefaultCredentials,
  }) async {
    final copiedScopes = List<String>.unmodifiable(scopes);
    final client = http.Client();
    try {
      final result = await _fetchCredentials(
        copiedScopes,
        client,
        clientFactory,
      );
      return _ApplicationDefaultCredentialsAuthenticator._(
        copiedScopes,
        clientFactory,
        result.credentials,
        result.probed ? result.quotaProject : null,
      );
    } finally {
      client.close();
    }
  }

  static Future<
    ({auth.AccessCredentials credentials, String? quotaProject, bool probed})
  >
  _fetchCredentials(
    List<String> scopes,
    http.Client client,
    _AdcClientFactory clientFactory,
  ) async {
    final captureClient = _QuotaProjectCapturingClient(client);
    final authClient = await clientFactory(
      scopes: scopes,
      baseClient: captureClient,
    );
    try {
      final credentials = authClient.credentials;
      var probed = false;
      if (!credentials.accessToken.hasExpired) {
        final response = await authClient.send(
          http.Request('GET', _QuotaProjectCapturingClient._probeUri),
        );
        await response.stream.drain<void>();
        probed = true;
      }
      return (
        credentials: credentials,
        quotaProject: captureClient.quotaProject,
        probed: probed,
      );
    } finally {
      authClient.close();
    }
  }

  @override
  Future<void> authenticate(Map<String, String> metadata, String uri) async {
    // OAuth2 ADC tokens are scoped by `_scopes`, not the target gRPC URI.
    // Pass a constant URI so calling multiple services with the same
    // authenticator does not trigger redundant refreshes in BaseAuthenticator.
    await super.authenticate(metadata, '');
    if (_quotaProject != null) {
      // https://cloud.google.com/apis/docs/system-parameters#definitions
      metadata['X-Goog-User-Project'] = _quotaProject!;
    }
  }

  @override
  Future<auth.AccessCredentials> obtainCredentialsWithClient(
    http.Client client,
    String uri,
  ) async {
    final initial = _initialCredentials;
    if (initial != null) {
      _initialCredentials = null;
      if (!initial.accessToken.hasExpired) {
        return initial;
      }
    }
    final result = await _fetchCredentials(_scopes, client, _clientFactory);
    if (result.probed) {
      _quotaProject = result.quotaProject;
    }
    return result.credentials;
  }
}

/// Create an [HttpBasedAuthenticator] using [Application Default Credentials][ADC].
///
/// Delegates credential discovery and refresh to
/// [auth.clientViaApplicationDefaultCredentials] from `package:googleapis_auth`,
/// which looks for credentials in the following order of preference:
///  1. A JSON file whose path is specified by `GOOGLE_APPLICATION_CREDENTIALS`,
///     such as [exported service account keys][svc-keys], authorized user
///     credentials, impersonated service account credentials, or external
///     account (Workload Identity Federation) credentials.
///  2. A JSON file created by [`gcloud auth application-default login`][gcloud-login]
///     in a well-known location (`%APPDATA%/gcloud/application_default_credentials.json`
///     on Windows and `$HOME/.config/gcloud/application_default_credentials.json` on Linux/Mac).
///  3. On Google Compute Engine and App Engine Flex we fetch credentials from
///     [GCE metadata service][metadata].
///
/// [metadata]: https://cloud.google.com/compute/docs/storing-retrieving-metadata
/// [svc-keys]: https://cloud.google.com/docs/authentication/getting-started
/// [gcloud-login]: https://cloud.google.com/sdk/gcloud/reference/auth/application-default/login
/// [ADC]: https://cloud.google.com/docs/authentication/production
Future<HttpBasedAuthenticator> applicationDefaultCredentialsAuthenticator(
  List<String> scopes,
) => _ApplicationDefaultCredentialsAuthenticator.create(scopes);

@visibleForTesting
Future<HttpBasedAuthenticator>
applicationDefaultCredentialsAuthenticatorForTesting(
  List<String> scopes, {
  required Future<auth.AutoRefreshingAuthClient> Function({
    required List<String> scopes,
    http.Client? baseClient,
  })
  clientFactory,
}) => _ApplicationDefaultCredentialsAuthenticator.create(
  scopes,
  clientFactory: clientFactory,
);
