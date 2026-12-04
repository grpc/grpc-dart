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

/// Empty conditional-export target for native-only APIs on web platforms.
///
/// Exporting this library under `if (dart.library.js_interop)` keeps the main
/// `package:grpc/grpc.dart` entrypoint free of `dart:io` and `package:http2`
/// on web and Wasm without duplicating stub signatures, and turns accidental
/// web usage of native-only symbols into a web compile-time error.
library;
