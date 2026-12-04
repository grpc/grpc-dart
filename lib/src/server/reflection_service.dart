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

import '../generated/grpc/reflection/v1/reflection.pb.dart' as v1;
import '../shared/status.dart';
import 'call.dart';
import 'reflection_descriptor_index.dart';
import 'service.dart';

/// Protocol version served by [ServerReflectionService].
enum ServerReflectionVersion {
  /// The standardized `grpc.reflection.v1.ServerReflection` service.
  v1('grpc.reflection.v1.ServerReflection'),

  /// The legacy `grpc.reflection.v1alpha.ServerReflection` service.
  ///
  /// Many existing reflection clients (such as older versions of `grpcurl` or
  /// Postman) still query `v1alpha`. Consider registering both versions using
  /// [ServerReflectionService.allVersionsFromFileDescriptorSet].
  v1alpha('grpc.reflection.v1alpha.ServerReflection');

  /// The fully-qualified gRPC service name for this reflection version.
  final String serviceName;

  const ServerReflectionVersion(this.serviceName);
}

/// A gRPC [Service] implementing the gRPC Server Reflection Protocol
/// (`grpc.reflection.v1.ServerReflection` and
/// `grpc.reflection.v1alpha.ServerReflection`).
///
/// Server reflection allows clients such as `grpcurl`, Postman, or Evans to
/// discover registered services and their protobuf schemas at runtime without
/// precompiled `.proto` files.
///
/// Generate a serialized `google.protobuf.FileDescriptorSet` with `protoc`:
///
/// ```sh
/// protoc --include_imports --descriptor_set_out=descriptors.pb my_service.proto
/// ```
///
/// Then register the reflection service(s) alongside your services on a
/// `Server`:
///
/// ```dart
/// final server = Server.create(
///   services: [
///     MyService(),
///     ...ServerReflectionService.allVersionsFromFileDescriptorSet(
///       File('descriptors.pb').readAsBytesSync(),
///     ),
///   ],
/// );
/// ```
class ServerReflectionService extends Service {
  final ReflectionDescriptorIndex _index;
  final List<String> _serviceNames;

  /// The reflection protocol version served by this instance.
  final ServerReflectionVersion version;

  /// Creates a reflection service from a serialized
  /// `google.protobuf.FileDescriptorSet`.
  ///
  /// If [serviceNames] is provided, `list_services` advertises those service
  /// names (sorted and deduplicated) instead of all services discovered in the
  /// descriptor set.
  factory ServerReflectionService.fromFileDescriptorSet(
    List<int> fileDescriptorSetBytes, {
    Iterable<String>? serviceNames,
    ServerReflectionVersion version = ServerReflectionVersion.v1,
  }) => ServerReflectionService.fromFileDescriptorSets(
    [fileDescriptorSetBytes],
    serviceNames: serviceNames,
    version: version,
  );

  /// Creates a reflection service from multiple serialized
  /// `google.protobuf.FileDescriptorSet` payloads.
  ///
  /// Duplicate file descriptors (for example shared imports when multiple
  /// descriptor sets were compiled with `--include_imports`) are deduplicated
  /// by file name.
  ///
  /// If [serviceNames] is provided, `list_services` advertises those service
  /// names (sorted and deduplicated) instead of all services discovered in the
  /// descriptor sets.
  factory ServerReflectionService.fromFileDescriptorSets(
    Iterable<List<int>> fileDescriptorSets, {
    Iterable<String>? serviceNames,
    ServerReflectionVersion version = ServerReflectionVersion.v1,
  }) {
    final index = ReflectionDescriptorIndex.fromFileDescriptorSets(
      fileDescriptorSets,
    );
    return ServerReflectionService._(
      index,
      _resolveServiceNames(index, serviceNames),
      version,
    );
  }

  /// Creates a reflection service from serialized
  /// `google.protobuf.FileDescriptorProto` payloads.
  ///
  /// If [serviceNames] is provided, `list_services` advertises those service
  /// names (sorted and deduplicated) instead of all services discovered in the
  /// file descriptors.
  factory ServerReflectionService.fromFileDescriptorProtos(
    Iterable<List<int>> fileDescriptorProtos, {
    Iterable<String>? serviceNames,
    ServerReflectionVersion version = ServerReflectionVersion.v1,
  }) {
    final index = ReflectionDescriptorIndex.fromFileDescriptorProtos(
      fileDescriptorProtos,
    );
    return ServerReflectionService._(
      index,
      _resolveServiceNames(index, serviceNames),
      version,
    );
  }

  /// Creates both `v1` and `v1alpha` reflection services sharing a single
  /// parsed descriptor index from a serialized
  /// `google.protobuf.FileDescriptorSet`.
  static List<ServerReflectionService> allVersionsFromFileDescriptorSet(
    List<int> fileDescriptorSetBytes, {
    Iterable<String>? serviceNames,
  }) => allVersionsFromFileDescriptorSets([
    fileDescriptorSetBytes,
  ], serviceNames: serviceNames);

  /// Creates both `v1` and `v1alpha` reflection services sharing a single
  /// parsed descriptor index from serialized
  /// `google.protobuf.FileDescriptorSet` payloads.
  static List<ServerReflectionService> allVersionsFromFileDescriptorSets(
    Iterable<List<int>> fileDescriptorSets, {
    Iterable<String>? serviceNames,
  }) {
    final index = ReflectionDescriptorIndex.fromFileDescriptorSets(
      fileDescriptorSets,
    );
    final names = _resolveServiceNames(index, serviceNames);
    return [
      ServerReflectionService._(index, names, ServerReflectionVersion.v1),
      ServerReflectionService._(index, names, ServerReflectionVersion.v1alpha),
    ];
  }

  /// Creates both `v1` and `v1alpha` reflection services sharing a single
  /// parsed descriptor index from serialized
  /// `google.protobuf.FileDescriptorProto` payloads.
  static List<ServerReflectionService> allVersionsFromFileDescriptorProtos(
    Iterable<List<int>> fileDescriptorProtos, {
    Iterable<String>? serviceNames,
  }) {
    final index = ReflectionDescriptorIndex.fromFileDescriptorProtos(
      fileDescriptorProtos,
    );
    final names = _resolveServiceNames(index, serviceNames);
    return [
      ServerReflectionService._(index, names, ServerReflectionVersion.v1),
      ServerReflectionService._(index, names, ServerReflectionVersion.v1alpha),
    ];
  }

  ServerReflectionService._(this._index, this._serviceNames, this.version) {
    // grpc.reflection.v1 and grpc.reflection.v1alpha share identical wire
    // formats for ServerReflectionRequest and ServerReflectionResponse; only
    // the service name differs.
    $addMethod(
      ServiceMethod<v1.ServerReflectionRequest, v1.ServerReflectionResponse>(
        'ServerReflectionInfo',
        _serverReflectionInfo,
        true,
        true,
        v1.ServerReflectionRequest.fromBuffer,
        (v1.ServerReflectionResponse value) => value.writeToBuffer(),
      ),
    );
  }

  static List<String> _resolveServiceNames(
    ReflectionDescriptorIndex index,
    Iterable<String>? serviceNames,
  ) {
    if (serviceNames == null) {
      return index.discoveredServiceNames;
    }
    final normalized = {
      for (final name in serviceNames)
        ReflectionDescriptorIndex.normalizeSymbol(name),
    };
    return List.unmodifiable(normalized.toList()..sort());
  }

  @override
  String get $name => version.serviceName;

  Stream<v1.ServerReflectionResponse> _serverReflectionInfo(
    ServiceCall call,
    Stream<v1.ServerReflectionRequest> requests,
  ) async* {
    final sentInStream = <String>{};
    await for (final request in requests) {
      yield _handleRequest(request, sentInStream);
    }
  }

  v1.ServerReflectionResponse _handleRequest(
    v1.ServerReflectionRequest request,
    Set<String> sentInStream,
  ) {
    final response = v1.ServerReflectionResponse(
      validHost: request.host,
      originalRequest: request,
    );

    switch (request.whichMessageRequest()) {
      case v1.ServerReflectionRequest_MessageRequest.fileByFilename:
        final filename = request.fileByFilename;
        final files = _index.fileByFilename(filename, sentInStream);
        if (files == null) {
          response.errorResponse = v1.ErrorResponse(
            errorCode: StatusCode.notFound,
            errorMessage: 'File not found: $filename',
          );
        } else {
          response.fileDescriptorResponse = v1.FileDescriptorResponse(
            fileDescriptorProto: files,
          );
        }

      case v1.ServerReflectionRequest_MessageRequest.fileContainingSymbol:
        final symbol = request.fileContainingSymbol;
        final files = _index.fileContainingSymbol(symbol, sentInStream);
        if (files == null) {
          response.errorResponse = v1.ErrorResponse(
            errorCode: StatusCode.notFound,
            errorMessage: 'Symbol not found: $symbol',
          );
        } else {
          response.fileDescriptorResponse = v1.FileDescriptorResponse(
            fileDescriptorProto: files,
          );
        }

      case v1.ServerReflectionRequest_MessageRequest.fileContainingExtension:
        final extReq = request.fileContainingExtension;
        final files = _index.fileContainingExtension(
          extReq.containingType,
          extReq.extensionNumber,
          sentInStream,
        );
        if (files == null) {
          response.errorResponse = v1.ErrorResponse(
            errorCode: StatusCode.notFound,
            errorMessage:
                'Extension not found: '
                '${extReq.containingType} (${extReq.extensionNumber})',
          );
        } else {
          response.fileDescriptorResponse = v1.FileDescriptorResponse(
            fileDescriptorProto: files,
          );
        }

      case v1.ServerReflectionRequest_MessageRequest.allExtensionNumbersOfType:
        final typeName = request.allExtensionNumbersOfType;
        final numbers = _index.allExtensionNumbersOfType(typeName);
        if (numbers == null) {
          response.errorResponse = v1.ErrorResponse(
            errorCode: StatusCode.notFound,
            errorMessage: 'Type not found: $typeName',
          );
        } else {
          response.allExtensionNumbersResponse = v1.ExtensionNumberResponse(
            baseTypeName: typeName,
            extensionNumber: numbers,
          );
        }

      case v1.ServerReflectionRequest_MessageRequest.listServices:
        response.listServicesResponse = v1.ListServiceResponse(
          service: [
            for (final name in _serviceNames) v1.ServiceResponse(name: name),
          ],
        );

      case v1.ServerReflectionRequest_MessageRequest.notSet:
        response.errorResponse = v1.ErrorResponse(
          errorCode: StatusCode.invalidArgument,
          errorMessage: 'No reflection request was set.',
        );
    }

    return response;
  }
}
