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

import 'dart:collection';
import 'dart:typed_data';

import 'package:protobuf/protobuf.dart';

/// Parsed metadata for a single `google.protobuf.FileDescriptorProto`,
/// preserving its exact original serialized bytes.
class _IndexedFile {
  final String name;
  final Uint8List rawBytes;
  final List<String> dependencies;

  _IndexedFile({
    required this.name,
    required this.rawBytes,
    required this.dependencies,
  });
}

/// An in-memory index over serialized `google.protobuf.FileDescriptorProto`
/// payloads used to answer gRPC Server Reflection queries.
///
/// Original serialized `FileDescriptorProto` bytes are preserved verbatim so
/// unknown fields, custom options, and newer protobuf edition metadata are
/// never lost during reflection responses.
class ReflectionDescriptorIndex {
  static const _maxNestingDepth = CodedBufferReader.DEFAULT_RECURSION_LIMIT;

  final Map<String, _IndexedFile> _filesByName = {};
  final Map<String, _IndexedFile> _filesBySymbol = {};
  final Set<String> _messageTypes = {};
  final Map<String, Map<int, _IndexedFile>> _filesByExtension = {};
  final Set<String> _discoveredServices = {};

  late final List<String> discoveredServiceNames = List.unmodifiable(
    _discoveredServices.toList()..sort(),
  );

  ReflectionDescriptorIndex.fromFileDescriptorSets(
    Iterable<List<int>> fileDescriptorSets,
  ) {
    for (final setBytes in fileDescriptorSets) {
      for (final fileBytes in _extractFileDescriptorProtos(setBytes)) {
        _addFileDescriptorProto(fileBytes);
      }
    }
  }

  ReflectionDescriptorIndex.fromFileDescriptorProtos(
    Iterable<List<int>> fileDescriptorProtos,
  ) {
    for (final fileBytes in fileDescriptorProtos) {
      _addFileDescriptorProto(Uint8List.fromList(fileBytes));
    }
  }

  /// Extracts each length-delimited `file` entry (field 1) from a serialized
  /// `google.protobuf.FileDescriptorSet`.
  static List<Uint8List> _extractFileDescriptorProtos(List<int> bytes) {
    final files = <Uint8List>[];
    final reader = CodedBufferReader(bytes);
    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (fieldNumber == 1 && wireType == WIRETYPE_LENGTH_DELIMITED) {
        files.add(reader.readBytes());
      } else {
        reader.skipField(tag);
      }
    }
    return files;
  }

  void _addFileDescriptorProto(Uint8List rawBytes) {
    final reader = CodedBufferReader(rawBytes);
    var fileName = '';
    var packageName = '';
    final dependencies = <String>[];
    final messageTypeBytes = <Uint8List>[];
    final enumTypeBytes = <Uint8List>[];
    final serviceBytes = <Uint8List>[];
    final extensionBytes = <Uint8List>[];

    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (wireType == WIRETYPE_LENGTH_DELIMITED) {
        switch (fieldNumber) {
          case 1: // FileDescriptorProto.name
            fileName = reader.readString();
          case 2: // FileDescriptorProto.package
            packageName = reader.readString();
          case 3: // FileDescriptorProto.dependency
            dependencies.add(reader.readString());
          case 4: // FileDescriptorProto.message_type
            messageTypeBytes.add(reader.readBytesAsView());
          case 5: // FileDescriptorProto.enum_type
            enumTypeBytes.add(reader.readBytesAsView());
          case 6: // FileDescriptorProto.service
            serviceBytes.add(reader.readBytesAsView());
          case 7: // FileDescriptorProto.extension
            extensionBytes.add(reader.readBytesAsView());
          default:
            reader.skipField(tag);
        }
      } else {
        reader.skipField(tag);
      }
    }

    if (fileName.isEmpty) {
      throw const FormatException(
        'FileDescriptorProto is missing a non-empty "name" field.',
      );
    }

    // Gracefully skip duplicate files (e.g., shared imports across multiple
    // FileDescriptorSets compiled with --include_imports).
    if (_filesByName.containsKey(fileName)) {
      return;
    }

    final indexedFile = _IndexedFile(
      name: fileName,
      rawBytes: rawBytes,
      dependencies: List.unmodifiable(dependencies),
    );
    _filesByName[fileName] = indexedFile;

    final normalizedPackage = normalizeSymbol(packageName);
    for (final bytes in messageTypeBytes) {
      _indexMessage(bytes, normalizedPackage, indexedFile, 0);
    }
    for (final bytes in enumTypeBytes) {
      _indexEnum(bytes, normalizedPackage, indexedFile);
    }
    for (final bytes in serviceBytes) {
      _indexService(bytes, normalizedPackage, indexedFile);
    }
    for (final bytes in extensionBytes) {
      _indexExtension(bytes, normalizedPackage, indexedFile);
    }
  }

  void _indexMessage(
    Uint8List bytes,
    String scopePrefix,
    _IndexedFile file,
    int depth,
  ) {
    if (depth >= _maxNestingDepth) {
      throw InvalidProtocolBufferException.recursionLimitExceeded();
    }

    final reader = CodedBufferReader(bytes);
    var name = '';
    final fieldBytes = <Uint8List>[];
    final nestedTypeBytes = <Uint8List>[];
    final enumTypeBytes = <Uint8List>[];
    final extensionBytes = <Uint8List>[];
    final oneofBytes = <Uint8List>[];

    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (wireType == WIRETYPE_LENGTH_DELIMITED) {
        switch (fieldNumber) {
          case 1: // DescriptorProto.name
            name = reader.readString();
          case 2: // DescriptorProto.field
            fieldBytes.add(reader.readBytesAsView());
          case 3: // DescriptorProto.nested_type
            nestedTypeBytes.add(reader.readBytesAsView());
          case 4: // DescriptorProto.enum_type
            enumTypeBytes.add(reader.readBytesAsView());
          case 6: // DescriptorProto.extension
            extensionBytes.add(reader.readBytesAsView());
          case 8: // DescriptorProto.oneof_decl
            oneofBytes.add(reader.readBytesAsView());
          default:
            reader.skipField(tag);
        }
      } else {
        reader.skipField(tag);
      }
    }

    if (name.isEmpty) return;

    final fullName = _qualify(scopePrefix, name);
    _filesBySymbol[fullName] = file;
    _messageTypes.add(fullName);

    for (final fb in fieldBytes) {
      final fieldName = _readSingleName(fb);
      if (fieldName.isNotEmpty) {
        _filesBySymbol[_qualify(fullName, fieldName)] = file;
      }
    }
    for (final ob in oneofBytes) {
      final oneofName = _readSingleName(ob);
      if (oneofName.isNotEmpty) {
        _filesBySymbol[_qualify(fullName, oneofName)] = file;
      }
    }
    for (final eb in enumTypeBytes) {
      _indexEnum(eb, fullName, file);
    }
    for (final extBytes in extensionBytes) {
      _indexExtension(extBytes, fullName, file);
    }
    for (final nestedBytes in nestedTypeBytes) {
      _indexMessage(nestedBytes, fullName, file, depth + 1);
    }
  }

  void _indexEnum(Uint8List bytes, String scopePrefix, _IndexedFile file) {
    final reader = CodedBufferReader(bytes);
    var name = '';
    final valueBytes = <Uint8List>[];

    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (wireType == WIRETYPE_LENGTH_DELIMITED) {
        switch (fieldNumber) {
          case 1: // EnumDescriptorProto.name
            name = reader.readString();
          case 2: // EnumDescriptorProto.value
            valueBytes.add(reader.readBytesAsView());
          default:
            reader.skipField(tag);
        }
      } else {
        reader.skipField(tag);
      }
    }

    if (name.isEmpty) return;

    final fullName = _qualify(scopePrefix, name);
    _filesBySymbol[fullName] = file;

    for (final vb in valueBytes) {
      final valueName = _readSingleName(vb);
      if (valueName.isNotEmpty) {
        // Protobuf enum values live in the enclosing scope (C++-style scoping),
        // e.g. `pkg.ENUM_VAL` or `pkg.Message.ENUM_VAL`.
        _filesBySymbol[_qualify(scopePrefix, valueName)] = file;
        // Also allow enum-qualified lookups (`pkg.MyEnum.ENUM_VAL`) if not
        // already claimed by another symbol.
        _filesBySymbol.putIfAbsent(_qualify(fullName, valueName), () => file);
      }
    }
  }

  void _indexService(Uint8List bytes, String scopePrefix, _IndexedFile file) {
    final reader = CodedBufferReader(bytes);
    var name = '';
    final methodBytes = <Uint8List>[];

    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (wireType == WIRETYPE_LENGTH_DELIMITED) {
        switch (fieldNumber) {
          case 1: // ServiceDescriptorProto.name
            name = reader.readString();
          case 2: // ServiceDescriptorProto.method
            methodBytes.add(reader.readBytesAsView());
          default:
            reader.skipField(tag);
        }
      } else {
        reader.skipField(tag);
      }
    }

    if (name.isEmpty) return;

    final fullName = _qualify(scopePrefix, name);
    _filesBySymbol[fullName] = file;
    _discoveredServices.add(fullName);

    for (final mb in methodBytes) {
      final methodName = _readSingleName(mb);
      if (methodName.isNotEmpty) {
        _filesBySymbol[_qualify(fullName, methodName)] = file;
      }
    }
  }

  void _indexExtension(Uint8List bytes, String scopePrefix, _IndexedFile file) {
    final reader = CodedBufferReader(bytes);
    var name = '';
    var extendee = '';
    int? number;

    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (fieldNumber == 1 && wireType == WIRETYPE_LENGTH_DELIMITED) {
        name = reader.readString();
      } else if (fieldNumber == 2 && wireType == WIRETYPE_LENGTH_DELIMITED) {
        extendee = reader.readString();
      } else if (fieldNumber == 3 && wireType == WIRETYPE_VARINT) {
        number = reader.readInt32();
      } else {
        reader.skipField(tag);
      }
    }

    if (name.isNotEmpty) {
      _filesBySymbol[_qualify(scopePrefix, name)] = file;
    }

    final normalizedExtendee = normalizeSymbol(extendee);
    if (normalizedExtendee.isNotEmpty && number != null) {
      _filesByExtension.putIfAbsent(normalizedExtendee, () => {})[number] =
          file;
    }
  }

  /// Reads field 1 (`string name`) from a descriptor submessage.
  static String _readSingleName(Uint8List bytes) {
    final reader = CodedBufferReader(bytes);
    var name = '';
    while (!reader.isAtEnd()) {
      final tag = reader.readTag();
      if (tag == 0) break;
      final fieldNumber = getTagFieldNumber(tag);
      final wireType = getTagWireType(tag);
      if (fieldNumber == 1 && wireType == WIRETYPE_LENGTH_DELIMITED) {
        name = reader.readString();
      } else {
        reader.skipField(tag);
      }
    }
    return name;
  }

  static String _qualify(String prefix, String name) =>
      prefix.isEmpty ? name : '$prefix.$name';

  /// Strips an optional leading `.` from a fully-qualified protobuf symbol.
  static String normalizeSymbol(String symbol) =>
      symbol.startsWith('.') ? symbol.substring(1) : symbol;

  /// Returns the serialized `FileDescriptorProto` for [filename] along with its
  /// transitive dependencies not yet present in [sentInStream].
  ///
  /// The requested root file itself is always included even if it was sent in
  /// an earlier response on the same stream, matching gRPC reflection behavior.
  List<Uint8List>? fileByFilename(String filename, Set<String> sentInStream) {
    final file = _filesByName[filename];
    if (file == null) return null;
    return _collectWithDependencies(file, sentInStream);
  }

  /// Returns the serialized `FileDescriptorProto` containing [symbol] along
  /// with its transitive dependencies not yet present in [sentInStream].
  List<Uint8List>? fileContainingSymbol(
    String symbol,
    Set<String> sentInStream,
  ) {
    final file = _filesBySymbol[normalizeSymbol(symbol)];
    if (file == null) return null;
    return _collectWithDependencies(file, sentInStream);
  }

  /// Returns the serialized `FileDescriptorProto` defining extension
  /// [extensionNumber] on [containingType] along with its transitive
  /// dependencies not yet present in [sentInStream].
  List<Uint8List>? fileContainingExtension(
    String containingType,
    int extensionNumber,
    Set<String> sentInStream,
  ) {
    final file =
        _filesByExtension[normalizeSymbol(containingType)]?[extensionNumber];
    if (file == null) return null;
    return _collectWithDependencies(file, sentInStream);
  }

  /// Returns all sorted extension numbers registered for [typeName], or `null`
  /// if [typeName] is not a known message type and has no registered
  /// extensions.
  List<int>? allExtensionNumbersOfType(String typeName) {
    final normalized = normalizeSymbol(typeName);
    final extensions = _filesByExtension[normalized];
    if (extensions != null) {
      return extensions.keys.toList()..sort();
    }
    if (_messageTypes.contains(normalized)) {
      return const [];
    }
    return null;
  }

  List<Uint8List> _collectWithDependencies(
    _IndexedFile root,
    Set<String> sentInStream,
  ) {
    final result = <Uint8List>[];
    final visitedInRequest = <String>{root.name};
    final queue = Queue<_IndexedFile>()..add(root);

    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      final alreadySent = sentInStream.contains(current.name);
      if (result.isEmpty || !alreadySent) {
        sentInStream.add(current.name);
        result.add(current.rawBytes);
      }
      for (final depName in current.dependencies) {
        if (visitedInRequest.add(depName)) {
          final dep = _filesByName[depName];
          if (dep != null) {
            queue.add(dep);
          }
        }
      }
    }

    return result;
  }
}
