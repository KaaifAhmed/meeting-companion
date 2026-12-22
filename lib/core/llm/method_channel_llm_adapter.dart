import 'dart:async';

import 'package:flutter/services.dart';

import 'local_llm_adapter.dart';

/// [LocalLlmAdapter] backed by a Flutter [MethodChannel] bridging to
/// Google LiteRT-LM on Android (Kotlin).
class MethodChannelLlmAdapter implements LocalLlmAdapter {
  static const String channelName = 'com.meetingcompanion/local_llm';

  final MethodChannel _channel;
  bool _isLoaded = false;
  Future<void>? _activeCall;

  MethodChannelLlmAdapter({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  @override
  bool get isLoaded => _isLoaded;

  /// Returns the app-private directory on Android where `.litertlm` bundles
  /// are stored for offline use.
  Future<String> getModelDir() async {
    final dir = await _channel.invokeMethod<String>('getModelDir');
    if (dir == null || dir.isEmpty) {
      throw StateError('Native getModelDir() returned an empty path.');
    }
    return dir;
  }

  @override
  Future<void> loadModel({
    required String modelPath,
    required int maxNumTokens,
    double temperature = 0.0,
  }) async {
    await _runSerialized(() async {
      await _channel.invokeMethod<void>('loadModel', {
        'modelPath': modelPath,
        'maxNumTokens': maxNumTokens,
        'temperature': temperature,
      });
      _isLoaded = true;
    });
  }

  @override
  Future<String> generate(String prompt) {
    if (!_isLoaded) {
      throw StateError(
        'LocalLlmAdapter.generate called before loadModel() succeeded.',
      );
    }
    return _runSerialized(() async {
      final result = await _channel.invokeMethod<String>('generate', {
        'prompt': prompt,
      });
      return result ?? '';
    });
  }

  @override
  Future<void> unloadModel() async {
    await _runSerialized(() async {
      await _channel.invokeMethod<void>('unloadModel');
      _isLoaded = false;
    });
  }

  /// Ensures only one native LLM call is in flight at a time.
  Future<T> _runSerialized<T>(Future<T> Function() action) async {
    final previous = _activeCall;
    final completer = Completer<void>();
    _activeCall = completer.future;

    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // Proceed even if the previous call failed.
      }
    }

    try {
      return await action();
    } finally {
      completer.complete();
      if (identical(_activeCall, completer.future)) {
        _activeCall = null;
      }
    }
  }
}
