// Copyright (c) 2017, the gRPC project authors. Please see the AUTHORS file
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

import 'dart:async';

import 'package:async/async.dart';

import '../shared/status.dart';
import 'call.dart';

/// A gRPC response.
abstract class Response {
  /// Header metadata returned from the server.
  ///
  /// The [headers] future will complete before any response objects become
  /// available. If [cancel] is called before the headers are available, the
  /// returned future will complete with an error.
  Future<Map<String, String>> get headers;

  /// Trailer metadata returned from the server.
  ///
  /// The [trailers] future will complete after all responses have been received
  /// from the server. If [cancel] is called before the trailers are available,
  /// the returned future will complete with an error.
  Future<Map<String, String>> get trailers;

  /// Cancel this gRPC call. Any remaining request objects will not be sent, and
  /// no further responses will be received.
  Future<void> cancel();
}

/// A gRPC response producing a single value.
class ResponseFuture<R> extends DelegatingFuture<R> implements Response {
  final Response _response;

  static R _ensureOnlyOneResponse<R>(R? previous, R element) {
    if (previous != null) {
      throw GrpcError.unimplemented('More than one response received');
    }
    return element;
  }

  static R _ensureOneResponse<R>(R? value) {
    if (value == null) throw GrpcError.unimplemented('No responses received');
    return value;
  }

  ResponseFuture(ClientCall<dynamic, R> call)
    : _response = call,
      super(
        call.response
            .fold<R?>(null, _ensureOnlyOneResponse)
            .then(_ensureOneResponse),
      );

  ResponseFuture._(super.future, this._response);

  /// Creates a [ResponseFuture] by invoking [call], which may perform
  /// asynchronous work before returning the underlying [ResponseFuture].
  ///
  /// This is useful in `ClientInterceptor.interceptUnary` when asynchronous
  /// work (such as fetching an authentication token or retrying a failed call)
  /// must complete before returning the underlying [ResponseFuture]:
  ///
  /// ```dart
  /// @override
  /// ResponseFuture<R> interceptUnary<Q, R>(
  ///   ClientMethod<Q, R> method,
  ///   Q request,
  ///   CallOptions options,
  ///   ClientUnaryInvoker<Q, R> invoker,
  /// ) {
  ///   return ResponseFuture.async(() async {
  ///     final token = await getAccessToken();
  ///     return invoker(
  ///       method,
  ///       request,
  ///       options.mergedWith(
  ///         CallOptions(metadata: {'authorization': 'Bearer $token'}),
  ///       ),
  ///     );
  ///   });
  /// }
  /// ```
  ///
  /// If [call] returns a [ResponseFuture] synchronously, it is returned
  /// directly. Otherwise, the returned [ResponseFuture] forwards the resolved
  /// response value, [headers], [trailers], and [cancel] to the inner
  /// [ResponseFuture]. If [cancel] is called before [call] completes, the
  /// returned [ResponseFuture] completes with [StatusCode.cancelled],
  /// [headers] and [trailers] complete with empty maps, and the inner
  /// [ResponseFuture] is cancelled as soon as [call] resolves. If [call]
  /// throws synchronously or completes with an error, that error is forwarded
  /// to the returned [ResponseFuture] (as well as [headers] and [trailers] if
  /// accessed).
  factory ResponseFuture.async(FutureOr<ResponseFuture<R>> Function() call) {
    final FutureOr<ResponseFuture<R>> result;
    try {
      result = call();
    } catch (error, stackTrace) {
      final deferred = _DeferredResponseFuture<R>(
        Future<ResponseFuture<R>>.error(error, stackTrace),
      );
      return ResponseFuture<R>._(deferred.future, deferred);
    }
    if (result is ResponseFuture<R>) return result;
    final deferred = _DeferredResponseFuture<R>(result);
    return ResponseFuture<R>._(deferred.future, deferred);
  }

  @override
  Future<Map<String, String>> get headers => _response.headers;

  @override
  Future<Map<String, String>> get trailers => _response.trailers;

  @override
  Future<void> cancel() => _response.cancel();
}

/// A gRPC response producing a stream of values.
class ResponseStream<R> extends StreamView<R> implements Response {
  final Response _response;
  final ResponseFuture<R> Function() _single;

  ResponseStream(ClientCall<dynamic, R> call)
    : _response = call,
      _single = (() => ResponseFuture(call)),
      super(call.response);

  ResponseStream._(super.stream, this._response, this._single);

  /// Creates a [ResponseStream] by invoking [call], which may perform
  /// asynchronous work before returning the underlying [ResponseStream].
  ///
  /// This is useful in `ClientInterceptor.interceptStreaming` when asynchronous
  /// work (such as fetching an authentication token) must complete before
  /// returning the underlying [ResponseStream]:
  ///
  /// ```dart
  /// @override
  /// ResponseStream<R> interceptStreaming<Q, R>(
  ///   ClientMethod<Q, R> method,
  ///   Stream<Q> requests,
  ///   CallOptions options,
  ///   ClientStreamingInvoker<Q, R> invoker,
  /// ) {
  ///   return ResponseStream.async(() async {
  ///     final token = await getAccessToken();
  ///     return invoker(
  ///       method,
  ///       requests,
  ///       options.mergedWith(
  ///         CallOptions(metadata: {'authorization': 'Bearer $token'}),
  ///       ),
  ///     );
  ///   });
  /// }
  /// ```
  ///
  /// If [call] returns a [ResponseStream] synchronously, it is returned
  /// directly. Otherwise, the returned [ResponseStream] forwards events,
  /// [single], [headers], [trailers], and [cancel] to the inner
  /// [ResponseStream]. If [cancel] is called (or a listener cancels its
  /// subscription) before [call] completes, [headers] and [trailers] complete
  /// with empty maps and the inner [ResponseStream] is cancelled as soon as
  /// [call] resolves. If [call] throws synchronously or completes with an
  /// error, that error is forwarded to the returned [ResponseStream] (as well
  /// as [headers] and [trailers] if accessed).
  factory ResponseStream.async(FutureOr<ResponseStream<R>> Function() call) {
    final FutureOr<ResponseStream<R>> result;
    try {
      result = call();
    } catch (error, stackTrace) {
      final deferred = _DeferredResponseStream<R>(
        Future<ResponseStream<R>>.error(error, stackTrace),
      );
      return ResponseStream<R>._(deferred.stream, deferred, deferred.toSingle);
    }
    if (result is ResponseStream<R>) return result;
    final deferred = _DeferredResponseStream<R>(result);
    return ResponseStream<R>._(deferred.stream, deferred, deferred.toSingle);
  }

  @override
  ResponseFuture<R> get single => _single();

  @override
  Future<Map<String, String>> get headers => _response.headers;

  @override
  Future<Map<String, String>> get trailers => _response.trailers;

  @override
  Future<void> cancel() => _response.cancel();
}

class _DeferredResponseFuture<R> implements Response {
  final Completer<R> _result = Completer<R>();
  ResponseFuture<R>? _inner;
  bool _isCancelled = false;
  bool _hasOuterError = false;
  Object? _outerError;
  StackTrace? _outerStackTrace;

  Future<Map<String, String>>? _headersFuture;
  Completer<Map<String, String>>? _headersCompleter;
  Future<Map<String, String>>? _trailersFuture;
  Completer<Map<String, String>>? _trailersCompleter;

  _DeferredResponseFuture(Future<ResponseFuture<R>> future) {
    future.then(_onValue, onError: _onError);
  }

  Future<R> get future => _result.future;

  void _onValue(ResponseFuture<R> inner) {
    if (_isCancelled) {
      inner.ignore();
      Future.sync(inner.cancel).ignore();
      return;
    }
    _inner = inner;
    if (!_result.isCompleted) {
      _result.complete(inner);
    }
    if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
      _headersCompleter!.complete(inner.headers);
    }
    if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
      _trailersCompleter!.complete(inner.trailers);
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (_isCancelled) return;
    _hasOuterError = true;
    _outerError = error;
    _outerStackTrace = stackTrace;
    if (!_result.isCompleted) {
      _result.completeError(error, stackTrace);
    }
    if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
      _headersCompleter!.completeError(error, stackTrace);
    }
    if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
      _trailersCompleter!.completeError(error, stackTrace);
    }
  }

  @override
  Future<Map<String, String>> get headers {
    if (_headersFuture != null) return _headersFuture!;
    if (_inner != null) return _headersFuture = _inner!.headers;
    if (_hasOuterError) {
      return _headersFuture = Future.error(_outerError!, _outerStackTrace);
    }
    if (_isCancelled) {
      return _headersFuture = Future.value(const <String, String>{});
    }
    final completer = Completer<Map<String, String>>();
    _headersCompleter = completer;
    return _headersFuture = completer.future;
  }

  @override
  Future<Map<String, String>> get trailers {
    if (_trailersFuture != null) return _trailersFuture!;
    if (_inner != null) return _trailersFuture = _inner!.trailers;
    if (_hasOuterError) {
      return _trailersFuture = Future.error(_outerError!, _outerStackTrace);
    }
    if (_isCancelled) {
      return _trailersFuture = Future.value(const <String, String>{});
    }
    final completer = Completer<Map<String, String>>();
    _trailersCompleter = completer;
    return _trailersFuture = completer.future;
  }

  @override
  Future<void> cancel() {
    if (_inner != null) {
      return _inner!.cancel();
    }
    if (!_isCancelled) {
      _isCancelled = true;
      if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
        _headersCompleter!.complete(const <String, String>{});
      }
      if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
        _trailersCompleter!.complete(const <String, String>{});
      }
      if (!_result.isCompleted) {
        final error = GrpcError.cancelled('Cancelled by client.');
        final stackTrace = StackTrace.current;
        scheduleMicrotask(() {
          if (!_result.isCompleted) {
            _result.completeError(error, stackTrace);
          }
        });
      }
    }
    return Future.value();
  }
}

class _DeferredResponseStream<R> implements Response {
  final Future<ResponseStream<R>> _future;
  final StreamController<R> _controller = StreamController<R>();
  ResponseStream<R>? _inner;
  StreamSubscription<R>? _innerSubscription;
  bool _isCancelled = false;
  bool _hasOuterError = false;
  Object? _outerError;
  StackTrace? _outerStackTrace;

  Future<Map<String, String>>? _headersFuture;
  Completer<Map<String, String>>? _headersCompleter;
  Future<Map<String, String>>? _trailersFuture;
  Completer<Map<String, String>>? _trailersCompleter;
  final List<void Function()> _onCancelCallbacks = [];

  _DeferredResponseStream(this._future) {
    _controller.onListen = _onListen;
    _controller.onCancel = _onControllerCancel;
    _future.then(_onValue, onError: _onError);
  }

  Stream<R> get stream => _controller.stream;

  void _onValue(ResponseStream<R> inner) {
    if (_isCancelled) {
      Future.sync(inner.cancel).ignore();
      return;
    }
    _inner = inner;
    if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
      _headersCompleter!.complete(inner.headers);
    }
    if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
      _trailersCompleter!.complete(inner.trailers);
    }
    if (_controller.hasListener && !_controller.isClosed) {
      _attachToInner();
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (_isCancelled) return;
    _hasOuterError = true;
    _outerError = error;
    _outerStackTrace = stackTrace;
    if (!_controller.isClosed) {
      _controller.addError(error, stackTrace);
      unawaited(_controller.close());
    }
    if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
      _headersCompleter!.completeError(error, stackTrace);
    }
    if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
      _trailersCompleter!.completeError(error, stackTrace);
    }
  }

  void _onListen() {
    if (_isCancelled || _controller.isClosed) return;
    if (_inner != null) {
      _attachToInner();
    }
  }

  void _attachToInner() {
    if (_innerSubscription != null || _inner == null) return;
    // Cancelled in _onControllerCancel when the downstream listener cancels.
    // ignore: cancel_subscriptions
    final subscription = _inner!.listen(
      _controller.add,
      onError: _controller.addError,
      onDone: () {
        _innerSubscription = null;
        if (!_controller.isClosed) {
          unawaited(_controller.close());
        }
      },
    );
    if (_controller.isPaused) {
      subscription.pause();
    }
    _controller.onPause = subscription.pause;
    _controller.onResume = subscription.resume;
    _innerSubscription = subscription;
  }

  Future<void> _onControllerCancel() async {
    final subscription = _innerSubscription;
    _innerSubscription = null;
    if (subscription != null) {
      await subscription.cancel();
    }
    if (_inner != null) {
      await _inner!.cancel();
    } else if (!_isCancelled && !_hasOuterError) {
      _isCancelled = true;
      if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
        _headersCompleter!.complete(const <String, String>{});
      }
      if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
        _trailersCompleter!.complete(const <String, String>{});
      }
      _runCancelCallbacks();
    }
  }

  void _runCancelCallbacks() {
    for (final callback in _onCancelCallbacks) {
      callback();
    }
    _onCancelCallbacks.clear();
  }

  ResponseFuture<R> toSingle() {
    if (_inner != null) {
      return _inner!.single;
    }
    final deferred = _DeferredResponseFuture<R>(
      _future.then<ResponseFuture<R>>((stream) => stream.single),
    );
    if (_isCancelled) {
      unawaited(deferred.cancel());
    } else {
      _onCancelCallbacks.add(() => unawaited(deferred.cancel()));
    }
    return ResponseFuture<R>._(deferred.future, deferred);
  }

  @override
  Future<Map<String, String>> get headers {
    if (_headersFuture != null) return _headersFuture!;
    if (_inner != null) return _headersFuture = _inner!.headers;
    if (_hasOuterError) {
      return _headersFuture = Future.error(_outerError!, _outerStackTrace);
    }
    if (_isCancelled) {
      return _headersFuture = Future.value(const <String, String>{});
    }
    final completer = Completer<Map<String, String>>();
    _headersCompleter = completer;
    return _headersFuture = completer.future;
  }

  @override
  Future<Map<String, String>> get trailers {
    if (_trailersFuture != null) return _trailersFuture!;
    if (_inner != null) return _trailersFuture = _inner!.trailers;
    if (_hasOuterError) {
      return _trailersFuture = Future.error(_outerError!, _outerStackTrace);
    }
    if (_isCancelled) {
      return _trailersFuture = Future.value(const <String, String>{});
    }
    final completer = Completer<Map<String, String>>();
    _trailersCompleter = completer;
    return _trailersFuture = completer.future;
  }

  @override
  Future<void> cancel() {
    if (_inner != null) {
      return _inner!.cancel();
    }
    if (!_isCancelled) {
      _isCancelled = true;
      if (_headersCompleter != null && !_headersCompleter!.isCompleted) {
        _headersCompleter!.complete(const <String, String>{});
      }
      if (_trailersCompleter != null && !_trailersCompleter!.isCompleted) {
        _trailersCompleter!.complete(const <String, String>{});
      }
      _runCancelCallbacks();
      if (!_controller.isClosed) {
        _controller.addError(
          GrpcError.cancelled('Cancelled by client.'),
          StackTrace.current,
        );
        unawaited(_controller.close());
      }
    }
    return Future.value();
  }
}
