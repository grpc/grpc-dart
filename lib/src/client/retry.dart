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

import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:meta/meta.dart';

import '../shared/status.dart';
import 'call.dart';
import 'channel.dart';
import 'connection.dart';
import 'method.dart';

const _previousAttemptsHeader = 'grpc-previous-rpc-attempts';
const _retryPushbackHeader = 'grpc-retry-pushback-ms';

/// Maximum pushback duration in milliseconds that safely converts to
/// microseconds on both Dart VM (64-bit int) and web (IEEE-754 double).
const _maxSafePushbackMs = 9007199254740;

/// Maximum number of request messages buffered for replay on streaming calls
/// before the call is committed and the retry buffer is released.
const _maxBufferedRequests = 1024;

final _nonNegativeIntegerPattern = RegExp(r'^[0-9]+$');
final _defaultRandom = Random();

/// Configuration for opt-in automatic retries of failed gRPC calls per
/// [gRFC A6](https://github.com/grpc/proposal/blob/master/A6-client-retries.md).
///
/// Retries are disabled by default. Attach a [RetryPolicy] to [CallOptions]
/// (either as default client options or per call) to enable retries.
///
/// Per gRFC A6:
/// - Retry attempts include the `grpc-previous-rpc-attempts` metadata header
///   (`'1'`, `'2'`, ...), which is omitted on the initial attempt.
/// - Exponential backoff delays are chosen uniformly at random from
///   `[Duration.zero, min(initialBackoff * backoffMultiplier^(n - 1), maxBackoff)]`.
/// - A server `grpc-retry-pushback-ms` trailer overrides the backoff delay when
///   it is a non-negative integer (and resets the exponential backoff), or
///   halts retries immediately when it is negative or unparseable.
/// - Retries respect the overall [CallOptions.timeout] deadline and will not
///   sleep past it.
/// - Once an RPC is committed - meaning response headers (other than a
///   Trailers-Only error response) or a response message have been received
///   from the server - it will not be retried on subsequent errors.
/// - For unary and server-streaming calls, the single request message is
///   replayed on retries. For client-streaming and bidirectional calls,
///   outgoing request messages are buffered for replay until the RPC is
///   committed or the retry buffer limit is exceeded, at which point the call
///   is committed and will no longer retry.
class RetryPolicy {
  /// A policy that disables retries ([maxAttempts] set to `1`).
  ///
  /// Useful for opting out on a specific non-idempotent call when the [Client]
  /// has a default [RetryPolicy] configured.
  static const RetryPolicy none = RetryPolicy(maxAttempts: 1);

  /// The maximum number of attempts, including the initial attempt.
  ///
  /// Must be at least `1`. A value of `1` disables retries.
  final int maxAttempts;

  /// The initial upper bound for randomized exponential backoff delays.
  final Duration initialBackoff;

  /// The maximum upper bound for randomized exponential backoff delays.
  ///
  /// Does not cap explicit server pushback delays sent via
  /// `grpc-retry-pushback-ms`.
  final Duration maxBackoff;

  /// The multiplier applied to the backoff upper bound after each failed
  /// attempt.
  ///
  /// Must be positive and finite.
  final double backoffMultiplier;

  /// The set of gRPC [StatusCode] values eligible for retry.
  ///
  /// Defaults to `{StatusCode.unavailable}`.
  final Set<int> retryableStatusCodes;

  /// Optional random number generator used for backoff jitter.
  ///
  /// When omitted, a default [Random] instance is used. Supplying a seeded or
  /// deterministic [Random] allows predictable backoff delays in tests.
  final Random? random;

  /// Creates an immutable [RetryPolicy].
  const RetryPolicy({
    this.maxAttempts = 5,
    this.initialBackoff = const Duration(milliseconds: 100),
    this.maxBackoff = const Duration(seconds: 10),
    this.backoffMultiplier = 2.0,
    this.retryableStatusCodes = const {StatusCode.unavailable},
    this.random,
  }) : assert(maxAttempts >= 1, 'maxAttempts must be at least 1'),
       assert(
         backoffMultiplier > 0 && backoffMultiplier < double.infinity,
         'backoffMultiplier must be positive and finite',
       );

  /// Whether this policy can perform at least one retry.
  bool get isEnabled => maxAttempts > 1 && retryableStatusCodes.isNotEmpty;

  /// Returns the unjittered backoff upper bound for [retryAttempt] (1-based:
  /// `1` for the first retry after the initial attempt fails).
  ///
  /// Computes `min(initialBackoff * backoffMultiplier^(retryAttempt - 1), maxBackoff)`.
  Duration maxBackoffForAttempt(int retryAttempt) {
    if (retryAttempt < 1) {
      throw RangeError.value(retryAttempt, 'retryAttempt', 'Must be >= 1');
    }
    final maxMicros = maxBackoff.inMicroseconds;
    final initialMicros = initialBackoff.inMicroseconds;
    if (maxMicros <= 0 || initialMicros <= 0) {
      return Duration.zero;
    }
    var current = initialMicros.toDouble();
    if (current >= maxMicros) {
      return maxBackoff;
    }
    for (var i = 1; i < retryAttempt; i++) {
      current *= backoffMultiplier;
      if (!current.isFinite || current >= maxMicros) {
        return maxBackoff;
      }
    }
    if (current <= 0) {
      return Duration.zero;
    }
    return Duration(microseconds: current.round());
  }

  /// Computes a randomized backoff delay uniformly distributed in
  /// `[Duration.zero, maxBackoffForAttempt(retryAttempt)]` per gRFC A6.
  Duration nextBackoff(int retryAttempt) {
    final upperBound = maxBackoffForAttempt(retryAttempt);
    if (upperBound <= Duration.zero) {
      return Duration.zero;
    }
    final rng = random ?? _defaultRandom;
    final jitteredMicros = (upperBound.inMicroseconds * rng.nextDouble())
        .round();
    return Duration(microseconds: jitteredMicros);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RetryPolicy &&
        other.maxAttempts == maxAttempts &&
        other.initialBackoff == initialBackoff &&
        other.maxBackoff == maxBackoff &&
        other.backoffMultiplier == backoffMultiplier &&
        _intSetEquals(other.retryableStatusCodes, retryableStatusCodes) &&
        other.random == random;
  }

  @override
  int get hashCode => Object.hash(
    maxAttempts,
    initialBackoff,
    maxBackoff,
    backoffMultiplier,
    Object.hashAllUnordered(retryableStatusCodes),
    random,
  );

  @override
  String toString() =>
      'RetryPolicy(maxAttempts: $maxAttempts, '
      'initialBackoff: $initialBackoff, '
      'maxBackoff: $maxBackoff, '
      'backoffMultiplier: $backoffMultiplier, '
      'retryableStatusCodes: $retryableStatusCodes)';
}

bool _intSetEquals(Set<int> a, Set<int> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final element in a) {
    if (!b.contains(element)) return false;
  }
  return true;
}

/// Parsed result of a server's `grpc-retry-pushback-ms` trailer.
@visibleForTesting
sealed class RetryPushback {
  const RetryPushback();
}

/// No `grpc-retry-pushback-ms` trailer was present.
@visibleForTesting
final class RetryPushbackNone extends RetryPushback {
  const RetryPushbackNone();
}

/// A valid non-negative pushback delay was received from the server.
@visibleForTesting
final class RetryPushbackDelay extends RetryPushback {
  final Duration delay;
  const RetryPushbackDelay(this.delay);
}

/// A negative or unparseable pushback value was received, halting retries.
@visibleForTesting
final class RetryPushbackStop extends RetryPushback {
  const RetryPushbackStop();
}

/// Parses the `grpc-retry-pushback-ms` trailer according to gRFC A6.
@visibleForTesting
RetryPushback parseRetryPushback(Map<String, String>? trailers) {
  if (trailers == null || trailers.isEmpty) {
    return const RetryPushbackNone();
  }
  var raw = trailers[_retryPushbackHeader];
  if (raw == null) {
    for (final entry in trailers.entries) {
      if (entry.key.toLowerCase() == _retryPushbackHeader) {
        raw = entry.value;
        break;
      }
    }
  }
  if (raw == null) {
    return const RetryPushbackNone();
  }
  if (!_nonNegativeIntegerPattern.hasMatch(raw)) {
    return const RetryPushbackStop();
  }
  final ms = int.tryParse(raw);
  if (ms == null) {
    return const RetryPushbackStop();
  }
  final clampedMs = ms > _maxSafePushbackMs ? _maxSafePushbackMs : ms;
  return RetryPushbackDelay(Duration(milliseconds: clampedMs));
}

/// Creates a retrying [ClientCall] for a unary RPC.
ClientCall<Q, R> createRetryingUnaryCall<Q, R>(
  ClientChannel channel,
  ClientMethod<Q, R> method,
  Q request,
  CallOptions options,
  RetryPolicy policy,
) {
  return _RetryingClientCall<Q, R>(
    channel,
    method,
    () => Stream.value(request),
    options,
    policy,
  );
}

/// Creates a retrying [ClientCall] for a streaming RPC.
ClientCall<Q, R> createRetryingStreamingCall<Q, R>(
  ClientChannel channel,
  ClientMethod<Q, R> method,
  Stream<Q> requests,
  CallOptions options,
  RetryPolicy policy,
) {
  return _RetryingClientCall<Q, R>.streaming(
    channel,
    method,
    requests,
    options,
    policy,
  );
}

/// Buffers outgoing request messages from a single-subscription [Stream] so
/// they can be replayed across retry attempts until the RPC is committed.
class _RequestReplayBuffer<Q> {
  final Stream<Q> _source;
  final void Function() _onNonRetryable;

  List<Q>? _buffer = <Q>[];
  bool _sourceDone = false;
  Object? _sourceError;
  StackTrace? _sourceErrorStackTrace;
  StreamSubscription<Q>? _sourceSubscription;
  StreamController<Q>? _activeConsumer;
  bool _isCancelled = false;

  _RequestReplayBuffer(this._source, {required void Function() onNonRetryable})
    : _onNonRetryable = onNonRetryable;

  Stream<Q> nextStream() {
    _detachConsumer();

    final controller = StreamController<Q>();
    _activeConsumer = controller;

    if (_buffer != null) {
      for (final item in _buffer!) {
        controller.add(item);
      }
    }

    if (_sourceError != null) {
      controller.addError(_sourceError!, _sourceErrorStackTrace);
      unawaited(controller.close());
      _activeConsumer = null;
    } else if (_sourceDone) {
      unawaited(controller.close());
      _activeConsumer = null;
    } else if (_sourceSubscription == null) {
      controller.onListen = _ensureSourceSubscribed;
    } else if (_sourceSubscription!.isPaused) {
      _sourceSubscription!.resume();
    }

    return controller.stream;
  }

  void _ensureSourceSubscribed() {
    if (_isCancelled || _sourceSubscription != null || _sourceDone) return;
    _sourceSubscription = _source.listen(
      _onSourceData,
      onError: _onSourceError,
      onDone: _onSourceDone,
      cancelOnError: true,
    );
  }

  void _onSourceData(Q item) {
    if (_isCancelled) return;
    if (_buffer != null) {
      if (_buffer!.length >= _maxBufferedRequests) {
        _buffer = null;
        _onNonRetryable();
      } else {
        _buffer!.add(item);
      }
    }
    final consumer = _activeConsumer;
    if (consumer != null && !consumer.isClosed) {
      consumer.add(item);
    }
  }

  void _onSourceError(Object error, StackTrace stackTrace) {
    if (_isCancelled) return;
    _sourceError = error;
    _sourceErrorStackTrace = stackTrace;
    _buffer = null;
    _onNonRetryable();
    final consumer = _activeConsumer;
    _activeConsumer = null;
    if (consumer != null && !consumer.isClosed) {
      consumer.addError(error, stackTrace);
      unawaited(consumer.close());
    }
  }

  void _onSourceDone() {
    if (_isCancelled) return;
    _sourceDone = true;
    final consumer = _activeConsumer;
    _activeConsumer = null;
    if (consumer != null && !consumer.isClosed) {
      unawaited(consumer.close());
    }
  }

  void pauseForBackoff() {
    _detachConsumer();
    if (_sourceSubscription != null &&
        !_sourceDone &&
        !_sourceSubscription!.isPaused) {
      _sourceSubscription!.pause();
    }
  }

  void commit() {
    _buffer = null;
  }

  void _detachConsumer() {
    final previous = _activeConsumer;
    _activeConsumer = null;
    if (previous != null && !previous.isClosed) {
      unawaited(previous.close());
    }
  }

  Future<void> cancel() async {
    _isCancelled = true;
    _buffer = null;
    _detachConsumer();
    await _sourceSubscription?.cancel();
    _sourceSubscription = null;
  }
}

/// Orchestrates retry attempts for a logical gRPC call according to gRFC A6.
class _RetryingClientCall<Q, R> implements ClientCall<Q, R> {
  final ClientChannel _channel;
  final ClientMethod<Q, R> _method;
  late final Stream<Q> Function() _requestStreamFactory;
  _RequestReplayBuffer<Q>? _requestBuffer;

  @override
  final CallOptions options;

  final RetryPolicy _policy;
  final DateTime? _deadline;

  final _headers = Completer<Map<String, String>>();
  final _trailers = Completer<Map<String, String>>();
  final _responses = StreamController<R>();

  ClientCall<Q, R>? _currentAttempt;
  StreamSubscription<R>? _attemptSubscription;
  Timer? _overallTimeoutTimer;
  Timer? _backoffTimer;

  int _attemptCount = 0;
  int _backoffAttempt = 0;
  bool _committed = false;
  bool _isTerminated = false;

  @override
  bool isCancelled = false;

  _RetryingClientCall(
    this._channel,
    this._method,
    Stream<Q> Function() requestStreamFactory,
    this.options,
    this._policy,
  ) : _deadline = options.timeout != null
          ? clock.now().add(options.timeout!)
          : null {
    _requestStreamFactory = requestStreamFactory;
    _init();
  }

  _RetryingClientCall.streaming(
    this._channel,
    this._method,
    Stream<Q> requests,
    this.options,
    this._policy,
  ) : _deadline = options.timeout != null
          ? clock.now().add(options.timeout!)
          : null {
    final buffer = _RequestReplayBuffer<Q>(
      requests,
      onNonRetryable: _markCommitted,
    );
    _requestBuffer = buffer;
    _requestStreamFactory = buffer.nextStream;
    _init();
  }

  void _init() {
    _responses.onListen = _onResponseListen;
    if (options.timeout != null) {
      _overallTimeoutTimer = Timer(options.timeout!, _onTimedOut);
    }
    _startAttempt();
  }

  void _markCommitted() {
    _committed = true;
    _requestBuffer?.commit();
  }

  void _startAttempt() {
    if (_isTerminated) return;

    _attemptCount++;

    Duration? attemptTimeout;
    if (_deadline != null) {
      if (_attemptCount == 1) {
        attemptTimeout = options.timeout;
      } else {
        final remaining = _deadline.difference(clock.now());
        if (remaining <= Duration.zero) {
          _onTimedOut();
          return;
        }
        attemptTimeout = remaining;
      }
    }

    final attemptMetadata = Map<String, String>.of(options.metadata);
    if (_attemptCount > 1) {
      attemptMetadata[_previousAttemptsHeader] = '${_attemptCount - 1}';
    }

    final attemptOptions = copyCallOptionsForAttempt(
      options,
      metadata: attemptMetadata,
      timeout: attemptTimeout,
    );

    final attempt = _channel.createCall<Q, R>(
      _method,
      _requestStreamFactory(),
      attemptOptions,
    );
    _currentAttempt = attempt;
    setOnResponseHeadersCallback(
      attempt,
      (headers) => _onAttemptResponseHeaders(attempt, headers),
    );

    if (_responses.hasListener) {
      _listenToAttempt(attempt);
    }
  }

  void _onResponseListen() {
    if (_isTerminated) return;
    _responses.onPause = () => _attemptSubscription?.pause();
    _responses.onResume = () => _attemptSubscription?.resume();
    _responses.onCancel = _onResponseCancel;

    final attempt = _currentAttempt;
    if (attempt != null && _attemptSubscription == null) {
      _listenToAttempt(attempt);
    }
  }

  void _listenToAttempt(ClientCall<Q, R> attempt) {
    // Cancelled on error, done, or in [_terminateResources].
    // Use `cancelOnError: false` so [_onAttemptError] runs immediately without
    // waiting on [ClientCall.cancel]'s async teardown.
    // ignore: cancel_subscriptions
    final subscription = attempt.response.listen(
      (data) => _onAttemptData(attempt, data),
      onError: (Object error, StackTrace stackTrace) =>
          _onAttemptError(attempt, error, stackTrace),
      onDone: () => _onAttemptDone(attempt),
      cancelOnError: false,
    );
    if (_responses.isPaused) {
      subscription.pause();
    }
    _attemptSubscription = subscription;
  }

  void _onAttemptResponseHeaders(
    ClientCall<Q, R> attempt,
    Map<String, String> headers,
  ) {
    if (_isTerminated || !identical(attempt, _currentAttempt)) return;
    _markCommitted();
    if (!_headers.isCompleted) {
      _headers.complete(headers);
    }
  }

  void _onAttemptData(ClientCall<Q, R> attempt, R data) {
    if (_isTerminated || !identical(attempt, _currentAttempt)) return;
    _markCommitted();
    if (!_headers.isCompleted) {
      unawaited(
        attempt.headers.then((headers) {
          if (!_headers.isCompleted) {
            _headers.complete(headers);
          }
        }),
      );
    }
    _responses.add(data);
  }

  void _onAttemptDone(ClientCall<Q, R> attempt) {
    if (_isTerminated || !identical(attempt, _currentAttempt)) return;
    _markCommitted();
    _isTerminated = true;
    _overallTimeoutTimer?.cancel();
    _backoffTimer?.cancel();
    _backoffTimer = null;
    _attemptSubscription = null;
    _currentAttempt = null;
    _forwardFinalMetadata(attempt);
    unawaited(_responses.close());
  }

  void _onAttemptError(
    ClientCall<Q, R> attempt,
    Object error,
    StackTrace stackTrace,
  ) {
    if (_isTerminated || !identical(attempt, _currentAttempt)) return;
    final sub = _attemptSubscription;
    _attemptSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }

    if (_committed ||
        isCancelled ||
        error is! GrpcError ||
        _attemptCount >= _policy.maxAttempts ||
        !_policy.retryableStatusCodes.contains(error.code)) {
      _finishWithError(attempt, error, stackTrace);
      return;
    }

    final Duration retryDelay;
    switch (parseRetryPushback(error.trailers)) {
      case RetryPushbackStop():
        _finishWithError(attempt, error, stackTrace);
        return;
      case RetryPushbackDelay(:final delay):
        // Per gRFC A6, server pushback resets the exponential backoff timer.
        _backoffAttempt = 0;
        retryDelay = delay;
      case RetryPushbackNone():
        _backoffAttempt++;
        retryDelay = _policy.nextBackoff(_backoffAttempt);
    }

    if (_deadline != null) {
      final remaining = _deadline.difference(clock.now());
      if (remaining <= Duration.zero) {
        _onTimedOut();
        return;
      }
      if (retryDelay >= remaining) {
        // Do not sleep past the overall RPC deadline.
        _finishWithError(attempt, error, stackTrace);
        return;
      }
    }

    _currentAttempt = null;
    _requestBuffer?.pauseForBackoff();
    _backoffTimer = Timer(retryDelay, () {
      _backoffTimer = null;
      _startAttempt();
    });
  }

  void _finishWithError(
    ClientCall<Q, R> attempt,
    Object error,
    StackTrace stackTrace,
  ) {
    _markCommitted();
    _isTerminated = true;
    _overallTimeoutTimer?.cancel();
    _backoffTimer?.cancel();
    _backoffTimer = null;
    _currentAttempt = null;
    if (_requestBuffer != null) {
      unawaited(_requestBuffer!.cancel().catchError((_) {}));
    }
    _forwardFinalMetadata(attempt);
    if (!_responses.isClosed) {
      _responses.addError(error, stackTrace);
    }
    unawaited(_responses.close());
  }

  void _forwardFinalMetadata(ClientCall<Q, R> attempt) {
    if (!_headers.isCompleted) {
      unawaited(
        attempt.headers.then((headers) {
          if (!_headers.isCompleted) {
            _headers.complete(headers);
          }
        }),
      );
    }
    if (!_trailers.isCompleted) {
      unawaited(
        attempt.trailers.then((trailers) {
          if (!_trailers.isCompleted) {
            _trailers.complete(trailers);
          }
        }),
      );
    }
  }

  void _onTimedOut() {
    if (_isTerminated) return;
    _isTerminated = true;
    isCancelled = true;
    _overallTimeoutTimer?.cancel();
    _backoffTimer?.cancel();
    _backoffTimer = null;
    if (!_responses.isClosed) {
      _responses.addError(GrpcError.deadlineExceeded('Deadline exceeded'));
    }
    unawaited(_terminateResources());
  }

  Future<void> _onResponseCancel() => cancel();

  @override
  Stream<R> get response => _responses.stream;

  @override
  Future<Map<String, String>> get headers => _headers.future;

  @override
  Future<Map<String, String>> get trailers => _trailers.future;

  @override
  Future<void> cancel() {
    if (_isTerminated) return Future.value();
    _isTerminated = true;
    isCancelled = true;
    _overallTimeoutTimer?.cancel();
    _backoffTimer?.cancel();
    _backoffTimer = null;
    if (!_responses.isClosed) {
      _responses.addError(GrpcError.cancelled('Cancelled by client.'));
    }
    return _terminateResources();
  }

  Future<void> _terminateResources() async {
    unawaited(_responses.close());
    final attempt = _currentAttempt;
    _currentAttempt = null;
    final sub = _attemptSubscription;
    _attemptSubscription = null;

    final futures = <Future<void>>[];
    if (sub != null) {
      futures.add(sub.cancel().catchError((_) {}));
    }
    if (attempt != null) {
      futures.add(attempt.cancel().catchError((_) {}));
    }
    if (_requestBuffer != null) {
      futures.add(_requestBuffer!.cancel().catchError((_) {}));
    }
    if (!_headers.isCompleted) {
      _headers.complete({});
    }
    if (!_trailers.isCompleted) {
      _trailers.complete({});
    }
    await Future.wait(futures);
  }

  @override
  void onConnectionError(Object error) {
    throw UnsupportedError(
      'RetryingClientCall cannot be dispatched directly to a ClientConnection',
    );
  }

  @override
  void onConnectionReady(ClientConnection connection) {
    throw UnsupportedError(
      'RetryingClientCall cannot be dispatched directly to a ClientConnection',
    );
  }
}
