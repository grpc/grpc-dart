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

/// gRPC Server Reflection support (`grpc.reflection.v1` and
/// `grpc.reflection.v1alpha`).
///
/// Exports [ServerReflectionService] and [ServerReflectionVersion] for serving
/// reflection queries, along with the `grpc.reflection.v1` client and protobuf
/// message types.
library;

export 'src/generated/grpc/reflection/v1/reflection.pb.dart'
    show
        ErrorResponse,
        ExtensionNumberResponse,
        ExtensionRequest,
        FileDescriptorResponse,
        ListServiceResponse,
        ServerReflectionRequest,
        ServerReflectionRequest_MessageRequest,
        ServerReflectionResponse,
        ServerReflectionResponse_MessageResponse,
        ServiceResponse;
export 'src/generated/grpc/reflection/v1/reflection.pbgrpc.dart'
    show ServerReflectionClient;
export 'src/server/reflection_service.dart'
    show ServerReflectionService, ServerReflectionVersion;
