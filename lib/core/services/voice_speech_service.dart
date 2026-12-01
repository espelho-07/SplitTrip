import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'permission_service.dart';

enum VoiceDiagnosticStatus {
  idle,
  initializing,
  ready,
  listening,
  processing,
  timeout,
  noMatch,
  permissionDenied,
  micUnavailable,
  error,
}

enum VoiceInputState {
  idle,
  requestingPermission,
  listening,
  processing,
  understanding,
  confirmation,
  saving,
  success,
  error,
  cancelled,
}

/// Real functional speech-to-text service for hands-free voice expense logging.
class VoiceSpeechService {
  /// Automatically stops listening after 2 seconds of silence.
  static const Duration defaultPauseFor = Duration(seconds: 2);
  static const Duration defaultListenFor = Duration(seconds: 25);
  static const Duration defaultFinalTimeout = Duration(milliseconds: 1200);

  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isInitialized = false;
  bool _isListening = false;
  String _lastWords = '';
  VoiceDiagnosticStatus _diagnosticStatus = VoiceDiagnosticStatus.idle;
  VoiceInputState _voiceState = VoiceInputState.idle;
  String? _userFacingError;
  Function(String status)? _activeOnStatus;
  Function(SpeechRecognitionError error)? _activeOnError;

  final StreamController<double> _soundLevelController = StreamController<double>.broadcast();
  bool _hasDetectedVoice = false;
  double _noiseFloor = 0.05;

  bool get isListening => _isListening;
  bool get isAvailable => _isInitialized;
  String get lastWords => _lastWords;
  VoiceDiagnosticStatus get diagnosticStatus => _diagnosticStatus;
  VoiceInputState get voiceState => _voiceState;
  String? get userFacingError => _userFacingError;
  Stream<double> get soundLevelStream => _soundLevelController.stream;
  bool get hasDetectedVoice => _hasDetectedVoice;

  /// Returns list of available speech recognition locales on this device.
  Future<List<String>> getAvailableLocales() async {
    try {
      if (!_isInitialized) await initialize();
      final locales = await _speech.locales();
      return locales.map((l) => l.localeId).toList();
    } catch (_) {
      return const ['en-IN', 'hi-IN', 'gu-IN'];
    }
  }

  /// Normalizes hardware sound levels (-100 to 0 dB or 0 to 10.0) into smooth 0.0 to 1.0 values.
  double _normalizeSoundLevel(double rawLevel) {
    double normalized = 0.0;
    if (rawLevel <= 0.0 && rawLevel >= -100.0) {
      // dB scale: -60 dB (silence) to 0 dB (loud peak)
      normalized = ((rawLevel + 60.0) / 60.0).clamp(0.0, 1.0);
    } else if (rawLevel > 0.0) {
      // Positive scale (0 to 10 or 0 to 100)
      final maxVal = rawLevel > 10.0 ? 100.0 : 10.0;
      normalized = (rawLevel / maxVal).clamp(0.0, 1.0);
    }

    // Adaptive noise floor tracking
    if (normalized < _noiseFloor) {
      _noiseFloor = (_noiseFloor * 0.95) + (normalized * 0.05);
    } else {
      _noiseFloor = (_noiseFloor * 0.99) + (normalized * 0.01);
    }

    if (normalized > (_noiseFloor + 0.15)) {
      _hasDetectedVoice = true;
    }

    return normalized;
  }

  Future<bool> initialize({
    Function(String status)? onStatus,
    Function(SpeechRecognitionError error)? onError,
  }) async {
    if (_isInitialized) return true;

    try {
      _diagnosticStatus = VoiceDiagnosticStatus.initializing;
      _voiceState = VoiceInputState.requestingPermission;
      _userFacingError = null;

      final hasPermission = await PermissionService.requestMicrophonePermission();
      if (!hasPermission) {
        _diagnosticStatus = VoiceDiagnosticStatus.permissionDenied;
        _voiceState = VoiceInputState.error;
        _userFacingError = 'Microphone permission is required to use voice entry.';
        debugPrint('[VoiceSpeechService] Microphone permission not granted');
        return false;
      }

      _isInitialized = await _speech.initialize(
        finalTimeout: defaultFinalTimeout,
        onStatus: (status) {
          _isListening = _speech.isListening;
          if (_isListening) {
            _diagnosticStatus = VoiceDiagnosticStatus.listening;
            _voiceState = VoiceInputState.listening;
          } else if (status == 'done' || status == 'notListening') {
            _isListening = false;
            _diagnosticStatus = VoiceDiagnosticStatus.ready;
            _voiceState = VoiceInputState.confirmation;
          }
          _activeOnStatus?.call(status);
          onStatus?.call(status);
        },
        onError: (error) {
          _isListening = false;
          _voiceState = VoiceInputState.error;
          _handleSpeechError(error);
          _activeOnError?.call(error);
          onError?.call(error);
        },
        debugLogging: false,
      );

      if (_isInitialized) {
        _diagnosticStatus = VoiceDiagnosticStatus.ready;
        _voiceState = VoiceInputState.idle;
      } else {
        _diagnosticStatus = VoiceDiagnosticStatus.micUnavailable;
        _voiceState = VoiceInputState.error;
        _userFacingError = 'Speech recognition service is unavailable on this device.';
      }

      return _isInitialized;
    } catch (e) {
      _diagnosticStatus = VoiceDiagnosticStatus.error;
      _voiceState = VoiceInputState.error;
      _userFacingError = 'Could not start voice recognition. Please type instead.';
      debugPrint('[VoiceSpeechService] SpeechToText initialization exception: $e');
      return false;
    }
  }

  void _handleSpeechError(SpeechRecognitionError error) {
    final msg = error.errorMsg.toLowerCase();
    if (msg.contains('error_no_match') || msg.contains('no match')) {
      _diagnosticStatus = VoiceDiagnosticStatus.noMatch;
      _userFacingError = "Couldn't catch that. Tap microphone to try again.";
    } else if (msg.contains('error_speech_timeout') || msg.contains('timeout')) {
      _diagnosticStatus = VoiceDiagnosticStatus.timeout;
      _userFacingError = 'Listening timed out. Tap to speak again.';
    } else if (msg.contains('permission')) {
      _diagnosticStatus = VoiceDiagnosticStatus.permissionDenied;
      _userFacingError = 'Microphone permission denied. Please enable in Settings.';
    } else {
      _diagnosticStatus = VoiceDiagnosticStatus.error;
      _userFacingError = 'Speech recognition interrupted. Try again or type below.';
    }
  }

  Future<bool> startListening({
    required Function(String words, bool isFinal) onResult,
    Function(double soundLevel)? onSoundLevelChange,
    Function(String status)? onStatus,
    Function(SpeechRecognitionError error)? onError,
    String? localeId,
  }) async {
    _activeOnStatus = onStatus;
    _activeOnError = onError;
    final ok = await initialize();
    if (!ok) return false;

    unawaited(HapticFeedback.mediumImpact());
    _lastWords = '';
    _hasDetectedVoice = false;
    _isListening = true;
    _diagnosticStatus = VoiceDiagnosticStatus.listening;
    _voiceState = VoiceInputState.listening;
    _userFacingError = null;

    try {
      String? chosenLocale = localeId;
      if (chosenLocale == null) {
        final locales = await _speech.locales();
        if (locales.isNotEmpty) {
          final indianEng = locales.where((l) => l.localeId.toLowerCase().replaceAll('_', '-').contains('en-in')).firstOrNull;
          final hindi = locales.where((l) => l.localeId.toLowerCase().replaceAll('_', '-').contains('hi-in')).firstOrNull;
          final gujarati = locales.where((l) => l.localeId.toLowerCase().replaceAll('_', '-').contains('gu-in')).firstOrNull;

          chosenLocale = indianEng?.localeId ?? hindi?.localeId ?? gujarati?.localeId ?? locales.first.localeId;
        }
      } else {
        // If specific locale requested (e.g. 'gu-IN'), verify device support or fallback gracefully
        final locales = await _speech.locales();
        final requestedClean = chosenLocale.toLowerCase().replaceAll('_', '-');
        final isSupported = locales.any((l) => l.localeId.toLowerCase().replaceAll('_', '-').contains(requestedClean));
        if (!isSupported && locales.isNotEmpty) {
          final fallback = locales.where(
            (l) =>
                l.localeId.toLowerCase().replaceAll('_', '-').contains('hi-in') ||
                l.localeId.toLowerCase().replaceAll('_', '-').contains('en-in'),
          ).firstOrNull;
          chosenLocale = fallback?.localeId ?? locales.first.localeId;
        }
      }

      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          _lastWords = result.recognizedWords;
          if (result.finalResult) {
            _diagnosticStatus = VoiceDiagnosticStatus.processing;
          }
          onResult(result.recognizedWords, result.finalResult);
        },
        onSoundLevelChange: (level) {
          final normalized = _normalizeSoundLevel(level);
          if (!_soundLevelController.isClosed) {
            _soundLevelController.add(normalized);
          }
          onSoundLevelChange?.call(normalized);
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          cancelOnError: false,
          partialResults: true,
          localeId: chosenLocale,
          pauseFor: defaultPauseFor,
          listenFor: defaultListenFor,
        ),
      );

      return true;
    } catch (e) {
      debugPrint('[VoiceSpeechService] Error during startListening: $e');
      _isListening = false;
      _diagnosticStatus = VoiceDiagnosticStatus.error;
      _userFacingError = 'Failed to start listening. Tap to retry.';
      return false;
    }
  }

  Future<void> stopListening() async {
    try {
      if (_speech.isListening || _isListening) {
        await _speech.stop();
      }
    } catch (e) {
      debugPrint('[VoiceSpeechService] Error stopping listening: $e');
    } finally {
      _isListening = false;
      _voiceState = VoiceInputState.processing;
    }
  }

  Future<void> cancelListening() async {
    try {
      if (_speech.isListening || _isListening) {
        await _speech.cancel();
      }
    } catch (e) {
      debugPrint('[VoiceSpeechService] Error cancelling listening: $e');
    } finally {
      _isListening = false;
      _diagnosticStatus = VoiceDiagnosticStatus.ready;
      _voiceState = VoiceInputState.cancelled;
    }
  }

  void dispose() {
    if (!_soundLevelController.isClosed) {
      _soundLevelController.close();
    }
    _voiceState = VoiceInputState.idle;
  }
}
