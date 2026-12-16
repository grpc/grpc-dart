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

import 'package:googleapis_auth/googleapis_auth.dart' as auth;
import 'package:http/http.dart' as http;

import 'auth.dart';

class ComputeEngineAuthenticator extends HttpBasedAuthenticator {
  ComputeEngineAuthenticator() {
    throw UnsupportedError(
      'ComputeEngineAuthenticator is not supported on the web.',
    );
  }

  @override
  Future<auth.AccessCredentials> obtainCredentialsWithClient(
    http.Client client,
    String uri,
  ) => throw UnsupportedError(
    'ComputeEngineAuthenticator is not supported on the web.',
  );
}

class ServiceAccountAuthenticator extends HttpBasedAuthenticator {
  ServiceAccountAuthenticator.fromJson(
    Map<String, dynamic> serviceAccountJson,
    List<String> scopes,
  ) {
    throw UnsupportedError(
      'ServiceAccountAuthenticator is not supported on the web.',
    );
  }

  factory ServiceAccountAuthenticator(
    String serviceAccountJsonString,
    List<String> scopes,
  ) => throw UnsupportedError(
    'ServiceAccountAuthenticator is not supported on the web.',
  );

  String? get projectId => throw UnsupportedError(
    'ServiceAccountAuthenticator is not supported on the web.',
  );

  @override
  Future<auth.AccessCredentials> obtainCredentialsWithClient(
    http.Client client,
    String uri,
  ) => throw UnsupportedError(
    'ServiceAccountAuthenticator is not supported on the web.',
  );
}

Future<HttpBasedAuthenticator> applicationDefaultCredentialsAuthenticator(
  List<String> scopes,
) => throw UnsupportedError(
  'applicationDefaultCredentialsAuthenticator is not supported on the web.',
);
