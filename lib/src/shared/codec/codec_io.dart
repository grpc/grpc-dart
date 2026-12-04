// Copyright (c) 2024, the gRPC project authors. Please see the AUTHORS file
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

import 'dart:io';
import 'dart:typed_data';

import '../status.dart';
import 'codec_all.dart';

/// A gzip compressor and decompressor.
class GzipCodec implements Codec {
  const GzipCodec();

  @override
  final encodingName = 'gzip';

  @override
  List<int> compress(List<int> data) {
    return gzip.encode(data);
  }

  @override
  List<int> decompress(List<int> data) {
    return gzip.decode(data);
  }
}

/// Decompresses [data] using [codec], throwing [GrpcError.resourceExhausted]
/// if [maxLength] is non-null and the decompressed output exceeds [maxLength].
///
/// For [GzipCodec], decompression streams incrementally through [gzip.decoder]
/// so oversized compressed payloads (such as decompression bombs) are aborted
/// before buffering the entire decompressed payload in memory.
List<int> decompressMessage(Codec codec, List<int> data, int? maxLength) {
  if (maxLength == null) {
    return codec.decompress(data);
  }
  if (codec.runtimeType == GzipCodec) {
    final sink = _BoundedByteSink(maxLength);
    final inputSink = gzip.decoder.startChunkedConversion(sink);
    inputSink.add(data);
    inputSink.close();
    return sink.takeBytes();
  }
  final decompressed = codec.decompress(data);
  if (decompressed.length > maxLength) {
    throw GrpcError.resourceExhausted(
      'Received message larger than max (${decompressed.length} vs. $maxLength)',
    );
  }
  return decompressed;
}

class _BoundedByteSink implements Sink<List<int>> {
  final int _maxLength;
  final BytesBuilder _builder = BytesBuilder(copy: false);

  _BoundedByteSink(this._maxLength);

  @override
  void add(List<int> chunk) {
    final newLength = _builder.length + chunk.length;
    if (newLength > _maxLength) {
      throw GrpcError.resourceExhausted(
        'Received message larger than max ($newLength vs. $_maxLength)',
      );
    }
    _builder.add(chunk);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}
