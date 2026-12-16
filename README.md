[![Dart](https://github.com/grpc/grpc-dart/actions/workflows/dart.yml/badge.svg)](https://github.com/grpc/grpc-dart/actions/workflows/dart.yml)
[![pub package](https://img.shields.io/pub/v/grpc.svg)](https://pub.dev/packages/grpc)

The [Dart](https://www.dart.dev/) implementation of
[gRPC](https://grpc.io/): A high performance, open source, general RPC framework that puts mobile and HTTP/2 first.

## Learn more

- [Quick Start](https://grpc.io/docs/languages/dart/quickstart) - get an app running in minutes
- [Examples](https://github.com/grpc/grpc-dart/tree/master/example)
- [API reference](https://grpc.io/docs/languages/dart/api)

For complete documentation, see [Dart gRPC](https://grpc.io/docs/languages/dart).

## Supported platforms

- [Dart native](https://dart.dev/platforms)
- [Flutter](https://flutter.dev) (mobile, desktop, and web)
- [Dart web](https://dart.dev/web) (JS and Wasm, via [gRPC-Web](https://github.com/grpc/grpc-web))

> **Note:** On the web, use `package:grpc/grpc_web.dart` (`GrpcWebClientChannel`), or `package:grpc/grpc_or_grpcweb.dart` (`GrpcOrGrpcWebClientChannel`) for apps targeting both native HTTP/2 and gRPC-Web.
> **UDS-unix domain socket** is supported with sdk version >= 2.8.0.

## Contributing

If you experience problems or have feature requests, [open an issue](https://github.com/dart-lang/grpc-dart/issues/new).

Note that we have limited bandwidth to accept PRs, and that all PRs require signing the [EasyCLA](https://lfcla.com).
