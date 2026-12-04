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
import 'dart:typed_data';

import 'package:grpc/grpc.dart';
import 'package:grpc/reflection.dart';
import 'package:grpc/src/generated/grpc/reflection/v1alpha/reflection.pbgrpc.dart'
    as v1alpha;
import 'package:protobuf/protobuf.dart';
import 'package:test/test.dart';

// Real `protoc --include_imports --descriptor_set_out=...` outputs for
// `test/src/protos/echo.proto` and `lib/src/protos/google/rpc/status.proto`.
const _echoFileDescriptorSetBase64 =
    'CpwECgplY2hvLnByb3RvEhRncnBjLmdhdGV3YXkudGVzdGluZyInCgtFY2hvUmVxdWVzdBIY'
    'CgdtZXNzYWdlGAEgASgJUgdtZXNzYWdlIigKDEVjaG9SZXNwb25zZRIYCgdtZXNzYWdlGAEg'
    'ASgJUgdtZXNzYWdlIoYBChpTZXJ2ZXJTdHJlYW1pbmdFY2hvUmVxdWVzdBIYCgdtZXNzYWdl'
    'GAEgASgJUgdtZXNzYWdlEiMKDW1lc3NhZ2VfY291bnQYAiABKAVSDG1lc3NhZ2VDb3VudBIp'
    'ChBtZXNzYWdlX2ludGVydmFsGAMgASgFUg9tZXNzYWdlSW50ZXJ2YWwiNwobU2VydmVyU3Ry'
    'ZWFtaW5nRWNob1Jlc3BvbnNlEhgKB21lc3NhZ2UYASABKAlSB21lc3NhZ2Uy2gEKC0VjaG9T'
    'ZXJ2aWNlEk0KBEVjaG8SIS5ncnBjLmdhdGV3YXkudGVzdGluZy5FY2hvUmVxdWVzdBoiLmdy'
    'cGMuZ2F0ZXdheS50ZXN0aW5nLkVjaG9SZXNwb25zZRJ8ChNTZXJ2ZXJTdHJlYW1pbmdFY2hv'
    'EjAuZ3JwYy5nYXRld2F5LnRlc3RpbmcuU2VydmVyU3RyZWFtaW5nRWNob1JlcXVlc3QaMS5n'
    'cnBjLmdhdGV3YXkudGVzdGluZy5TZXJ2ZXJTdHJlYW1pbmdFY2hvUmVzcG9uc2UwAWIGcHJv'
    'dG8z';

const _statusFileDescriptorSetBase64 =
    'CuQBChlnb29nbGUvcHJvdG9idWYvYW55LnByb3RvEg9nb29nbGUucHJvdG9idWYiNgoDQW55'
    'EhkKCHR5cGVfdXJsGAEgASgJUgd0eXBlVXJsEhQKBXZhbHVlGAIgASgMUgV2YWx1ZUJ2ChNj'
    'b20uZ29vZ2xlLnByb3RvYnVmQghBbnlQcm90b1ABWixnb29nbGUuZ29sYW5nLm9yZy9wcm90'
    'b2J1Zi90eXBlcy9rbm93bi9hbnlwYqICA0dQQqoCHkdvb2dsZS5Qcm90b2J1Zi5XZWxsS25v'
    'd25UeXBlc2IGcHJvdG8zCpMCChdnb29nbGUvcnBjL3N0YXR1cy5wcm90bxIKZ29vZ2xlLnJw'
    'YxoZZ29vZ2xlL3Byb3RvYnVmL2FueS5wcm90byJmCgZTdGF0dXMSEgoEY29kZRgBIAEoBVIE'
    'Y29kZRIYCgdtZXNzYWdlGAIgASgJUgdtZXNzYWdlEi4KB2RldGFpbHMYAyADKAsyFC5nb29n'
    'bGUucHJvdG9idWYuQW55UgdkZXRhaWxzQmEKDmNvbS5nb29nbGUucnBjQgtTdGF0dXNQcm90'
    'b1ABWjdnb29nbGUuZ29sYW5nLm9yZy9nZW5wcm90by9nb29nbGVhcGlzL3JwYy9zdGF0dXM7'
    'c3RhdHVz+AEBogIDUlBDYgZwcm90bzM=';

// Minimal protobuf wire-encoding helpers for building descriptor fixtures.
Uint8List _encodeFileDescriptorSet(List<Uint8List> files) {
  final writer = CodedBufferWriter();
  for (final file in files) {
    writer.writeField(1, PbFieldType.OY, file);
  }
  return writer.toBuffer();
}

Uint8List _encodeFileDescriptorProto({
  required String name,
  String package = '',
  List<String> dependencies = const [],
  List<Uint8List> messageTypes = const [],
  List<Uint8List> enumTypes = const [],
  List<Uint8List> services = const [],
  List<Uint8List> extensions = const [],
  bool packageAfterDefinitions = false,
  String? extraUnknownField99,
}) {
  final writer = CodedBufferWriter();
  if (name.isNotEmpty) {
    writer.writeField(1, PbFieldType.OS, name);
  }
  if (!packageAfterDefinitions && package.isNotEmpty) {
    writer.writeField(2, PbFieldType.OS, package);
  }
  for (final dep in dependencies) {
    writer.writeField(3, PbFieldType.OS, dep);
  }
  for (final msg in messageTypes) {
    writer.writeField(4, PbFieldType.OY, msg);
  }
  for (final enm in enumTypes) {
    writer.writeField(5, PbFieldType.OY, enm);
  }
  for (final svc in services) {
    writer.writeField(6, PbFieldType.OY, svc);
  }
  for (final ext in extensions) {
    writer.writeField(7, PbFieldType.OY, ext);
  }
  if (packageAfterDefinitions && package.isNotEmpty) {
    writer.writeField(2, PbFieldType.OS, package);
  }
  if (extraUnknownField99 != null) {
    writer.writeField(99, PbFieldType.OS, extraUnknownField99);
  }
  return writer.toBuffer();
}

Uint8List _encodeDescriptorProto({
  required String name,
  List<String> fieldNames = const [],
  List<Uint8List> nestedTypes = const [],
  List<Uint8List> enumTypes = const [],
  List<Uint8List> extensions = const [],
  List<String> oneofNames = const [],
}) {
  final writer = CodedBufferWriter();
  writer.writeField(1, PbFieldType.OS, name);
  for (final fieldName in fieldNames) {
    final fieldWriter = CodedBufferWriter()
      ..writeField(1, PbFieldType.OS, fieldName);
    writer.writeField(2, PbFieldType.OY, fieldWriter.toBuffer());
  }
  for (final nested in nestedTypes) {
    writer.writeField(3, PbFieldType.OY, nested);
  }
  for (final enm in enumTypes) {
    writer.writeField(4, PbFieldType.OY, enm);
  }
  for (final ext in extensions) {
    writer.writeField(6, PbFieldType.OY, ext);
  }
  for (final oneofName in oneofNames) {
    final oneofWriter = CodedBufferWriter()
      ..writeField(1, PbFieldType.OS, oneofName);
    writer.writeField(8, PbFieldType.OY, oneofWriter.toBuffer());
  }
  return writer.toBuffer();
}

Uint8List _encodeEnumDescriptorProto({
  required String name,
  List<String> values = const [],
}) {
  final writer = CodedBufferWriter();
  writer.writeField(1, PbFieldType.OS, name);
  for (final valueName in values) {
    final valueWriter = CodedBufferWriter()
      ..writeField(1, PbFieldType.OS, valueName);
    writer.writeField(2, PbFieldType.OY, valueWriter.toBuffer());
  }
  return writer.toBuffer();
}

Uint8List _encodeServiceDescriptorProto({
  required String name,
  List<String> methods = const [],
}) {
  final writer = CodedBufferWriter();
  writer.writeField(1, PbFieldType.OS, name);
  for (final methodName in methods) {
    final methodWriter = CodedBufferWriter()
      ..writeField(1, PbFieldType.OS, methodName);
    writer.writeField(2, PbFieldType.OY, methodWriter.toBuffer());
  }
  return writer.toBuffer();
}

Uint8List _encodeExtensionDescriptorProto({
  required String name,
  required String extendee,
  required int number,
}) {
  final writer = CodedBufferWriter()
    ..writeField(1, PbFieldType.OS, name)
    ..writeField(2, PbFieldType.OS, extendee)
    ..writeField(3, PbFieldType.O3, number);
  return writer.toBuffer();
}

String _readFileDescriptorName(List<int> bytes) {
  final reader = CodedBufferReader(bytes);
  while (!reader.isAtEnd()) {
    final tag = reader.readTag();
    if (tag == 0) break;
    if (getTagFieldNumber(tag) == 1 &&
        getTagWireType(tag) == WIRETYPE_LENGTH_DELIMITED) {
      return reader.readString();
    }
    reader.skipField(tag);
  }
  return '';
}

class _TestDescriptors {
  late final Uint8List commonProto;
  late final Uint8List typesAProto;
  late final Uint8List typesBProto;
  late final Uint8List serviceProto;
  late final Uint8List ext1Proto;
  late final Uint8List ext2Proto;
  late final Uint8List rootProto;
  late final Uint8List descriptorSetBytes;

  _TestDescriptors() {
    commonProto = _encodeFileDescriptorProto(
      name: 'common.proto',
      package: 'acme.common',
      messageTypes: [
        _encodeDescriptorProto(name: 'Timestamp', fieldNames: ['seconds']),
      ],
      enumTypes: [
        _encodeEnumDescriptorProto(
          name: 'Currency',
          values: ['CURRENCY_UNSPECIFIED', 'CURRENCY_USD'],
        ),
      ],
      extraUnknownField99: 'custom-metadata-preserved-verbatim',
    );

    typesAProto = _encodeFileDescriptorProto(
      name: 'types_a.proto',
      package: 'acme.orders',
      dependencies: ['common.proto'],
      messageTypes: [
        _encodeDescriptorProto(
          name: 'Order',
          fieldNames: ['id', 'total'],
          oneofNames: ['payment_method'],
          enumTypes: [
            _encodeEnumDescriptorProto(
              name: 'Priority',
              values: ['PRIORITY_LOW', 'PRIORITY_HIGH'],
            ),
          ],
          nestedTypes: [
            _encodeDescriptorProto(
              name: 'LineItem',
              fieldNames: ['sku'],
              nestedTypes: [
                _encodeDescriptorProto(name: 'Money', fieldNames: ['nanos']),
              ],
            ),
          ],
        ),
        _encodeDescriptorProto(name: 'Customer', fieldNames: ['email']),
      ],
    );

    typesBProto = _encodeFileDescriptorProto(
      name: 'types_b.proto',
      package: 'acme.orders',
      dependencies: ['common.proto', 'missing_optional_dep.proto'],
      enumTypes: [
        _encodeEnumDescriptorProto(
          name: 'OrderStatus',
          values: ['ORDER_OPEN', 'ORDER_CLOSED'],
        ),
      ],
    );

    serviceProto = _encodeFileDescriptorProto(
      name: 'service.proto',
      package: 'acme.orders',
      dependencies: ['types_a.proto', 'types_b.proto'],
      services: [
        _encodeServiceDescriptorProto(
          name: 'OrderService',
          methods: ['GetOrder', 'StreamOrders'],
        ),
      ],
      // Verify wire field order independence (`package` after `service`).
      packageAfterDefinitions: true,
    );

    ext1Proto = _encodeFileDescriptorProto(
      name: 'ext1.proto',
      package: 'acme.ext',
      dependencies: ['types_a.proto'],
      extensions: [
        _encodeExtensionDescriptorProto(
          name: 'order_note',
          extendee: '.acme.orders.Order',
          number: 101,
        ),
        _encodeExtensionDescriptorProto(
          name: 'order_tag',
          extendee: '.acme.orders.Order',
          number: 100,
        ),
      ],
    );

    ext2Proto = _encodeFileDescriptorProto(
      name: 'ext2.proto',
      package: 'acme.ext',
      dependencies: ['types_a.proto'],
      messageTypes: [
        _encodeDescriptorProto(
          name: 'ExtHolder',
          extensions: [
            _encodeExtensionDescriptorProto(
              name: 'nested_order_ext',
              extendee: '.acme.orders.Order',
              number: 200,
            ),
          ],
        ),
      ],
    );

    rootProto = _encodeFileDescriptorProto(
      name: 'root.proto',
      messageTypes: [_encodeDescriptorProto(name: 'RootMsg')],
      services: [
        _encodeServiceDescriptorProto(name: 'RootService', methods: ['Ping']),
      ],
    );

    descriptorSetBytes = _encodeFileDescriptorSet([
      commonProto,
      typesAProto,
      typesBProto,
      serviceProto,
      ext1Proto,
      ext2Proto,
      rootProto,
    ]);
  }
}

void main() {
  late _TestDescriptors fixtures;

  setUpAll(() {
    fixtures = _TestDescriptors();
  });

  group('ServerReflectionService v1 round-trip', () {
    late Server server;
    late ClientChannel channel;
    late ServerReflectionClient client;

    setUp(() async {
      server = Server.create(
        services: ServerReflectionService.allVersionsFromFileDescriptorSet(
          fixtures.descriptorSetBytes,
        ),
      );
      await server.serve(address: 'localhost', port: 0);
      channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      client = ServerReflectionClient(channel);
    });

    tearDown(() async {
      await channel.shutdown();
      await server.shutdown();
    });

    Future<List<ServerReflectionResponse>> sendAll(
      List<ServerReflectionRequest> requests,
    ) => client.serverReflectionInfo(Stream.fromIterable(requests)).toList();

    test(
      'list_services returns sorted services discovered from descriptors',
      () async {
        final responses = await sendAll([
          ServerReflectionRequest(host: 'test-host', listServices: ''),
        ]);

        expect(responses, hasLength(1));
        final resp = responses.single;
        expect(resp.validHost, 'test-host');
        expect(resp.originalRequest.listServices, '');
        expect(
          resp.whichMessageResponse(),
          ServerReflectionResponse_MessageResponse.listServicesResponse,
        );
        expect(resp.listServicesResponse.service.map((s) => s.name).toList(), [
          'RootService',
          'acme.orders.OrderService',
        ]);
      },
    );

    test('file_by_filename returns transitive closure without duplicates and '
        'preserves exact raw bytes', () async {
      final responses = await sendAll([
        ServerReflectionRequest(
          host: 'example.com',
          fileByFilename: 'service.proto',
        ),
      ]);

      expect(responses, hasLength(1));
      final resp = responses.single;
      expect(resp.validHost, 'example.com');
      expect(resp.originalRequest.fileByFilename, 'service.proto');
      expect(
        resp.whichMessageResponse(),
        ServerReflectionResponse_MessageResponse.fileDescriptorResponse,
      );

      final rawFiles = resp.fileDescriptorResponse.fileDescriptorProto;
      final names = rawFiles.map(_readFileDescriptorName).toList();
      // Diamond dependency `common.proto` appears only once; missing optional
      // dependency is gracefully skipped.
      expect(names, [
        'service.proto',
        'types_a.proto',
        'types_b.proto',
        'common.proto',
      ]);
      // Exact bytes preserved verbatim (including unknown field 99 on common).
      expect(rawFiles[0], equals(fixtures.serviceProto));
      expect(rawFiles[3], equals(fixtures.commonProto));
    });

    test('file_containing_symbol resolves services, methods, messages, nested '
        'types, fields, oneofs, enums, enum values, and extensions', () async {
      final expectedFileBySymbol = <String, String>{
        'acme.orders.OrderService': 'service.proto',
        '.acme.orders.OrderService': 'service.proto',
        'acme.orders.OrderService.GetOrder': 'service.proto',
        'acme.orders.OrderService.StreamOrders': 'service.proto',
        'acme.orders.Order': 'types_a.proto',
        'acme.orders.Order.id': 'types_a.proto',
        'acme.orders.Order.payment_method': 'types_a.proto',
        'acme.orders.Order.LineItem': 'types_a.proto',
        'acme.orders.Order.LineItem.Money': 'types_a.proto',
        'acme.orders.Order.Priority': 'types_a.proto',
        'acme.orders.Order.PRIORITY_HIGH': 'types_a.proto',
        'acme.orders.Order.Priority.PRIORITY_HIGH': 'types_a.proto',
        'acme.orders.OrderStatus': 'types_b.proto',
        'acme.orders.ORDER_OPEN': 'types_b.proto',
        'acme.orders.OrderStatus.ORDER_OPEN': 'types_b.proto',
        'acme.common.Timestamp': 'common.proto',
        'acme.common.Currency': 'common.proto',
        'acme.common.CURRENCY_USD': 'common.proto',
        'acme.ext.order_note': 'ext1.proto',
        'acme.ext.ExtHolder.nested_order_ext': 'ext2.proto',
        'RootService': 'root.proto',
        'RootService.Ping': 'root.proto',
        'RootMsg': 'root.proto',
      };

      for (final entry in expectedFileBySymbol.entries) {
        final responses = await sendAll([
          ServerReflectionRequest(fileContainingSymbol: entry.key),
        ]);
        expect(responses, hasLength(1), reason: 'symbol: ${entry.key}');
        final resp = responses.single;
        expect(
          resp.whichMessageResponse(),
          ServerReflectionResponse_MessageResponse.fileDescriptorResponse,
          reason: 'symbol: ${entry.key}',
        );
        expect(
          _readFileDescriptorName(
            resp.fileDescriptorResponse.fileDescriptorProto.first,
          ),
          entry.value,
          reason: 'symbol: ${entry.key}',
        );
      }
    });

    test('file_containing_extension resolves top-level and nested extensions '
        'with transitive dependencies', () async {
      final responses = await sendAll([
        ServerReflectionRequest(
          fileContainingExtension: ExtensionRequest(
            containingType: 'acme.orders.Order',
            extensionNumber: 100,
          ),
        ),
        ServerReflectionRequest(
          fileContainingExtension: ExtensionRequest(
            containingType: '.acme.orders.Order',
            extensionNumber: 200,
          ),
        ),
      ]);

      expect(responses, hasLength(2));
      expect(
        responses[0].fileDescriptorResponse.fileDescriptorProto
            .map(_readFileDescriptorName)
            .toList(),
        ['ext1.proto', 'types_a.proto', 'common.proto'],
      );
      // `types_a.proto` and `common.proto` were already sent on this stream,
      // so the second response only needs to send `ext2.proto`.
      expect(
        responses[1].fileDescriptorResponse.fileDescriptorProto
            .map(_readFileDescriptorName)
            .toList(),
        ['ext2.proto'],
      );
    });

    test('all_extension_numbers_of_type returns sorted numbers, empty list for '
        'unextended known type, and NOT_FOUND for unknown type', () async {
      final responses = await sendAll([
        ServerReflectionRequest(allExtensionNumbersOfType: 'acme.orders.Order'),
        ServerReflectionRequest(
          allExtensionNumbersOfType: 'acme.orders.Customer',
        ),
        ServerReflectionRequest(
          allExtensionNumbersOfType: 'acme.orders.UnknownMessage',
        ),
      ]);

      expect(responses, hasLength(3));

      expect(
        responses[0].whichMessageResponse(),
        ServerReflectionResponse_MessageResponse.allExtensionNumbersResponse,
      );
      expect(
        responses[0].allExtensionNumbersResponse.baseTypeName,
        'acme.orders.Order',
      );
      expect(responses[0].allExtensionNumbersResponse.extensionNumber, [
        100,
        101,
        200,
      ]);

      expect(
        responses[1].whichMessageResponse(),
        ServerReflectionResponse_MessageResponse.allExtensionNumbersResponse,
      );
      expect(
        responses[1].allExtensionNumbersResponse.baseTypeName,
        'acme.orders.Customer',
      );
      expect(responses[1].allExtensionNumbersResponse.extensionNumber, isEmpty);

      expect(
        responses[2].whichMessageResponse(),
        ServerReflectionResponse_MessageResponse.errorResponse,
      );
      expect(responses[2].errorResponse.errorCode, StatusCode.notFound);
    });

    test('multiple requests on one bidi stream handle errors without aborting '
        'and deduplicate transitive dependencies per stream', () async {
      final controller = StreamController<ServerReflectionRequest>();
      final responseStream = client.serverReflectionInfo(controller.stream);
      final responses = <ServerReflectionResponse>[];
      final done = Completer<void>();

      final sub = responseStream.listen(
        responses.add,
        onError: done.completeError,
        onDone: done.complete,
      );

      // 1. Fetch service.proto -> sends service + types_a + types_b + common.
      controller.add(
        ServerReflectionRequest(host: 'h1', fileByFilename: 'service.proto'),
      );
      // 2. Unknown file -> NOT_FOUND ErrorResponse (stream stays open).
      controller.add(
        ServerReflectionRequest(host: 'h2', fileByFilename: 'nope.proto'),
      );
      // 3. Unknown symbol -> NOT_FOUND ErrorResponse.
      controller.add(
        ServerReflectionRequest(
          host: 'h3',
          fileContainingSymbol: 'acme.NoSuchSymbol',
        ),
      );
      // 4. Unknown extension -> NOT_FOUND ErrorResponse.
      controller.add(
        ServerReflectionRequest(
          host: 'h4',
          fileContainingExtension: ExtensionRequest(
            containingType: 'acme.orders.Order',
            extensionNumber: 9999,
          ),
        ),
      );
      // 5. Empty/unset request -> INVALID_ARGUMENT ErrorResponse.
      controller.add(ServerReflectionRequest(host: 'h5'));
      // 6. Fetch ext1.proto -> types_a & common already sent on this stream.
      controller.add(
        ServerReflectionRequest(host: 'h6', fileByFilename: 'ext1.proto'),
      );
      // 7. Re-fetch service.proto -> root file itself is still returned.
      controller.add(
        ServerReflectionRequest(host: 'h7', fileByFilename: 'service.proto'),
      );
      // 8. List services still succeeds after all prior errors.
      controller.add(ServerReflectionRequest(host: 'h8', listServices: ''));

      await controller.close();
      await done.future;
      await sub.cancel();

      expect(responses, hasLength(8));
      expect(responses.map((r) => r.validHost).toList(), [
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'h7',
        'h8',
      ]);

      expect(
        responses[0].fileDescriptorResponse.fileDescriptorProto
            .map(_readFileDescriptorName)
            .toList(),
        ['service.proto', 'types_a.proto', 'types_b.proto', 'common.proto'],
      );

      expect(responses[1].errorResponse.errorCode, StatusCode.notFound);
      expect(responses[2].errorResponse.errorCode, StatusCode.notFound);
      expect(responses[3].errorResponse.errorCode, StatusCode.notFound);
      expect(responses[4].errorResponse.errorCode, StatusCode.invalidArgument);

      expect(
        responses[5].fileDescriptorResponse.fileDescriptorProto
            .map(_readFileDescriptorName)
            .toList(),
        ['ext1.proto'],
      );
      expect(
        responses[6].fileDescriptorResponse.fileDescriptorProto
            .map(_readFileDescriptorName)
            .toList(),
        ['service.proto'],
      );
      expect(
        responses[7].listServicesResponse.service.map((s) => s.name).toList(),
        ['RootService', 'acme.orders.OrderService'],
      );

      // A brand new bidi stream starts with a fresh sent-files set.
      final freshResponses = await sendAll([
        ServerReflectionRequest(fileByFilename: 'ext1.proto'),
      ]);
      expect(
        freshResponses.single.fileDescriptorResponse.fileDescriptorProto
            .map(_readFileDescriptorName)
            .toList(),
        ['ext1.proto', 'types_a.proto', 'common.proto'],
      );
    });

    test(
      'v1alpha client works seamlessly over grpc.reflection.v1alpha',
      () async {
        final v1AlphaClient = v1alpha.ServerReflectionClient(channel);
        final responses = await v1AlphaClient
            .serverReflectionInfo(
              Stream.fromIterable([
                v1alpha.ServerReflectionRequest(
                  host: 'alpha-host',
                  listServices: '',
                ),
                v1alpha.ServerReflectionRequest(
                  host: 'alpha-host',
                  fileContainingSymbol: 'acme.orders.OrderService.GetOrder',
                ),
                v1alpha.ServerReflectionRequest(
                  host: 'alpha-host',
                  fileContainingExtension: v1alpha.ExtensionRequest(
                    containingType: 'acme.orders.Order',
                    extensionNumber: 101,
                  ),
                ),
                v1alpha.ServerReflectionRequest(
                  host: 'alpha-host',
                  allExtensionNumbersOfType: 'acme.orders.Order',
                ),
                v1alpha.ServerReflectionRequest(
                  host: 'alpha-host',
                  fileByFilename: 'missing.proto',
                ),
                v1alpha.ServerReflectionRequest(host: 'alpha-host'),
              ]),
            )
            .toList();

        expect(responses, hasLength(6));
        expect(
          responses[0].listServicesResponse.service.map((s) => s.name).toList(),
          ['RootService', 'acme.orders.OrderService'],
        );
        expect(
          responses[1].fileDescriptorResponse.fileDescriptorProto
              .map(_readFileDescriptorName)
              .toList(),
          ['service.proto', 'types_a.proto', 'types_b.proto', 'common.proto'],
        );
        expect(
          responses[2].fileDescriptorResponse.fileDescriptorProto
              .map(_readFileDescriptorName)
              .toList(),
          ['ext1.proto'],
        );
        expect(responses[3].allExtensionNumbersResponse.extensionNumber, [
          100,
          101,
          200,
        ]);
        expect(responses[4].errorResponse.errorCode, StatusCode.notFound);
        expect(
          responses[5].errorResponse.errorCode,
          StatusCode.invalidArgument,
        );
      },
    );
  });

  group('ServerReflectionService configuration and constructors', () {
    test('serviceNames overrides discovered services (sorted, deduplicated, '
        'leading dot stripped)', () async {
      final server = Server.create(
        services: [
          ServerReflectionService.fromFileDescriptorSet(
            fixtures.descriptorSetBytes,
            serviceNames: [
              '.acme.orders.OrderService',
              'acme.orders.OrderService',
            ],
          ),
        ],
      );
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final v1Client = ServerReflectionClient(channel);
        final listResp = await v1Client
            .serverReflectionInfo(
              Stream.value(ServerReflectionRequest(listServices: '')),
            )
            .single;
        expect(listResp.listServicesResponse.service.map((s) => s.name), [
          'acme.orders.OrderService',
        ]);

        // v1alpha is not registered when using fromFileDescriptorSet(v1).
        final v1AlphaClient = v1alpha.ServerReflectionClient(channel);
        await expectLater(
          v1AlphaClient
              .serverReflectionInfo(
                Stream.value(v1alpha.ServerReflectionRequest(listServices: '')),
              )
              .toList(),
          throwsA(
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.unimplemented,
            ),
          ),
        );
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('v1alpha-only registration serves v1alpha and rejects v1', () async {
      final server = Server.create(
        services: [
          ServerReflectionService.fromFileDescriptorProtos(
            [fixtures.commonProto, fixtures.typesAProto],
            serviceNames: ['custom.Service'],
            version: ServerReflectionVersion.v1alpha,
          ),
        ],
      );
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final v1AlphaClient = v1alpha.ServerReflectionClient(channel);
        final resp = await v1AlphaClient
            .serverReflectionInfo(
              Stream.value(v1alpha.ServerReflectionRequest(listServices: '')),
            )
            .single;
        expect(resp.listServicesResponse.service.map((s) => s.name), [
          'custom.Service',
        ]);

        final v1Client = ServerReflectionClient(channel);
        await expectLater(
          v1Client
              .serverReflectionInfo(
                Stream.value(ServerReflectionRequest(listServices: '')),
              )
              .toList(),
          throwsA(
            isA<GrpcError>().having(
              (e) => e.code,
              'code',
              StatusCode.unimplemented,
            ),
          ),
        );
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('fromFileDescriptorSets deduplicates shared imports and handles real '
        'protoc FileDescriptorSets', () async {
      final echoFds = base64Decode(_echoFileDescriptorSetBase64);
      final statusFds = base64Decode(_statusFileDescriptorSetBase64);

      final server = Server.create(
        services: ServerReflectionService.allVersionsFromFileDescriptorSets([
          echoFds,
          statusFds,
          // Passing statusFds twice simulates duplicate shared imports.
          statusFds,
        ]),
      );
      await server.serve(address: 'localhost', port: 0);
      final channel = ClientChannel(
        'localhost',
        port: server.port!,
        options: const ChannelOptions(
          credentials: ChannelCredentials.insecure(),
        ),
      );
      try {
        final client = ServerReflectionClient(channel);
        final responses = await client
            .serverReflectionInfo(
              Stream.fromIterable([
                ServerReflectionRequest(listServices: ''),
                ServerReflectionRequest(
                  fileContainingSymbol: 'grpc.gateway.testing.EchoService.Echo',
                ),
                ServerReflectionRequest(
                  fileContainingSymbol: 'google.rpc.Status',
                ),
              ]),
            )
            .toList();

        expect(responses, hasLength(3));
        expect(responses[0].listServicesResponse.service.map((s) => s.name), [
          'grpc.gateway.testing.EchoService',
        ]);
        expect(
          responses[1].fileDescriptorResponse.fileDescriptorProto
              .map(_readFileDescriptorName)
              .toList(),
          ['echo.proto'],
        );
        expect(
          responses[2].fileDescriptorResponse.fileDescriptorProto
              .map(_readFileDescriptorName)
              .toList(),
          ['google/rpc/status.proto', 'google/protobuf/any.proto'],
        );
      } finally {
        await channel.shutdown();
        await server.shutdown();
      }
    });

    test('allVersionsFromFileDescriptorProtos registers both versions', () {
      final services =
          ServerReflectionService.allVersionsFromFileDescriptorProtos([
            fixtures.rootProto,
          ]);
      expect(services.map((s) => s.$name).toList(), [
        'grpc.reflection.v1.ServerReflection',
        'grpc.reflection.v1alpha.ServerReflection',
      ]);
    });

    test('rejects invalid descriptor bytes', () {
      // FileDescriptorProto missing required `name` field.
      final unnamedProto = _encodeFileDescriptorProto(
        name: '',
        package: 'acme',
      );
      expect(
        () => ServerReflectionService.fromFileDescriptorProtos([unnamedProto]),
        throwsFormatException,
      );

      // Truncated length-delimited payload in FileDescriptorSet.
      expect(
        () => ServerReflectionService.fromFileDescriptorSet([0x0a, 0x10, 0x01]),
        throwsA(isA<InvalidProtocolBufferException>()),
      );
    });
  });
}
