// Copyright (c) 2021, the gRPC project authors. Please see the AUTHORS file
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

export 'package:web/web.dart' show HttpStatus;

/// Unavailable on the web
class InternetAddress {}

/// Unavailable on the web
class SecurityContext {}

/// Unavailable on the web
class Socket {}

/// Should not be used on the Web, but is pulled through [ServiceCall] class
/// which is used in the protoc generated code.
class X509Certificate {}

SecurityContext createClientSecurityContext(
  List<int>? certificateBytes,
  String? password,
) => throw UnsupportedError(
  'ChannelCredentials.securityContext is not supported on the web.',
);
