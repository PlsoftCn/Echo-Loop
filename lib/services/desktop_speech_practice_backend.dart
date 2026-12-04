/// Windows / Linux 桌面端录音后端。
///
/// 原生桥（`top.echo-loop/speech_practice`）只实现了 iOS / macOS / Android，
/// 桌面端此前一律返回「当前平台不支持录音」，难句跟读 / 复述在 PC 上直接不可用。
///
/// 这里用 `record` 插件补一个纯 Dart 后端：只录音、不做语音识别。
/// 事件流仍按 [SpeechPracticeEvent] 的协议发（speechStarted / silenceProgress /
/// finalTranscriptReady），所以 [RecordingService] 与上层控制器无需改动：
/// - 录音照常落盘，可回放
/// - stopSession 后回一个空转录（`finalTranscriptReady` 空字符串），
///   上层走「无转录结果，保留录音」分支，跟读评级显示为未评分
///
/// 要真正拿到逐词评分，得再接离线 ASR（whisper.cpp 等），不在本后端范围内。
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../models/speech_practice_models.dart';
import '../utils/app_data_dir.dart';
import 'app_logger.dart';
import 'speech_practice_platform.dart';

class DesktopSpeechPracticeBackend implements SpeechPracticeBackend {
  DesktopSpeechPracticeBackend._();

  /// 全局单例（与原生 [SpeechPracticePlatform.instance] 对齐）。
  static final DesktopSpeechPracticeBackend instance =
      DesktopSpeechPracticeBackend._();

  static const String _tag = 'DesktopSpeech';

  /// 依次尝试的编码格式：WAV 兼容性最好，失败再退 AAC。
  static const List<(AudioEncoder, String)> _formats = [
    (AudioEncoder.wav, 'wav'),
    (AudioEncoder.aacLc, 'm4a'),
  ];

  final AudioRecorder _recorder = AudioRecorder();
  final StreamController<SpeechPracticeEvent> _eventController =
      StreamController<SpeechPracticeEvent>.broadcast();

  Timer? _amplitudeTimer;
  String? _promptId;
  String? _currentPath;
  bool _recognitionEnabled = false;
  bool _speechStarted = false;
  bool _disposed = false;

  /// 当前振幅阈值（dBFS）：低于它算静音。
  static const double _speechThresholdDb = -38;

  @override
  bool get isSupported => Platform.isWindows || Platform.isLinux;

  @override
  Stream<SpeechPracticeEvent> get events => _eventController.stream;

  @override
  Future<SpeechPracticePermissionState> getPermissionStatus() async {
    final granted = await _hasPermission();
    return SpeechPracticePermissionState(
      microphone: granted
          ? SpeechPracticePermissionStatus.granted
          : SpeechPracticePermissionStatus.notDetermined,
      // 桌面端不做语音识别，识别权限按已授权处理，避免 dialog 卡在「未授权」。
      speech: SpeechPracticePermissionStatus.granted,
    );
  }

  @override
  Future<SpeechPracticePermissionState> requestPermissions({
    bool onlyMic = false,
  }) async {
    final granted = await _hasPermission();
    return SpeechPracticePermissionState(
      microphone: granted
          ? SpeechPracticePermissionStatus.granted
          : SpeechPracticePermissionStatus.denied,
      speech: SpeechPracticePermissionStatus.granted,
    );
  }

  Future<bool> _hasPermission() async {
    try {
      return await _recorder.hasPermission();
    } on Object catch (error) {
      AppLogger.log(_tag, '● hasPermission failed: $error');
      return false;
    }
  }

  @override
  Future<int> getDeviceRamBytes() async => 0;

  @override
  Future<void> setRecognitionEnabled(bool enabled) async {
    // 桌面端没有平台 ASR，保留开关供上层记录，不做实际动作。
    _recognitionEnabled = enabled;
    AppLogger.log(_tag, '● setRecognitionEnabled=$enabled (桌面端仅录音)');
  }

  @override
  Future<void> warmup({String locale = 'en-US'}) async {
    // record 在 start 时才真正初始化，这里只确认可用性。
    final ok = await _hasPermission();
    AppLogger.log(_tag, '┌ warmup locale=$locale mic=$ok');
  }

  @override
  Future<String> startSession({
    required String promptId,
    String locale = 'en-US',
  }) async {
    if (!await _hasPermission()) {
      throw const SpeechPracticePlatformException(
        'permissionDenied',
        'Microphone permission denied.',
      );
    }

    final dir = await getAppDataDirectory();
    final tempDir = Directory(p.join(dir.path, 'tmp', 'speech'));
    await tempDir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;

    Object? lastError;
    for (final (encoder, ext) in _formats) {
      final path = p.join(tempDir.path, 'mic_$stamp.$ext');
      try {
        await _recorder.start(
          RecordConfig(
            encoder: encoder,
            sampleRate: 16000,
            numChannels: 1,
          ),
          path: path,
        );
        _promptId = promptId;
        _currentPath = path;
        _speechStarted = false;
        _startAmplitudeWatch(promptId);
        AppLogger.log(_tag, '└ startSession ok file=$path encoder=$encoder');
        return path;
      } on Object catch (error) {
        lastError = error;
        AppLogger.log(_tag, 'start $encoder failed: $error');
        try {
          await _recorder.cancel();
        } on Object catch (_) {}
      }
    }

    throw SpeechPracticePlatformException(
      'startFailed',
      'Cannot start recording: $lastError',
    );
  }

  void _startAmplitudeWatch(String promptId) {
    _amplitudeTimer?.cancel();
    var silentMs = 0;
    _amplitudeTimer = Timer.periodic(const Duration(milliseconds: 150), (
      timer,
    ) async {
      if (_promptId != promptId) return;
      try {
        final amp = await _recorder.getAmplitude();
        final db = amp.current;
        final speaking = db > _speechThresholdDb;
        if (speaking) {
          silentMs = 0;
          if (!_speechStarted) {
            _speechStarted = true;
            _emit(
              SpeechPracticeEvent(
                type: SpeechPracticeEventType.speechStarted,
                promptId: promptId,
              ),
            );
          }
        } else {
          silentMs += 150;
          _emit(
            SpeechPracticeEvent(
              type: SpeechPracticeEventType.silenceProgress,
              promptId: promptId,
              silenceDuration: Duration(milliseconds: silentMs),
            ),
          );
        }
      } on Object catch (_) {
        // 部分设备拿不到振幅，VAD 失效但不影响录音本身。
        timer.cancel();
      }
    });
  }

  @override
  Future<SpeechPracticeStopResult> stopSession() async {
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
    final promptId = _promptId;
    String? path;
    try {
      path = await _recorder.stop();
    } on Object catch (error) {
      AppLogger.log(_tag, '● stop failed: $error');
    }
    path ??= _currentPath;
    _promptId = null;
    _currentPath = null;

    if (promptId != null) {
      // 桌面端没有转录，回空串让上层走「保留录音、不做评分」分支。
      _emit(
        SpeechPracticeEvent(
          type: SpeechPracticeEventType.finalTranscriptReady,
          promptId: promptId,
          transcript: '',
        ),
      );
    }
    AppLogger.log(_tag, '└ stopSession file=$path');
    return SpeechPracticeStopResult(
      filePath: path,
      diagnostics: 'desktop-recorder recognition=$_recognitionEnabled',
    );
  }

  @override
  Future<void> cancelSession() async {
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
    _promptId = null;
    _currentPath = null;
    try {
      await _recorder.cancel();
    } on Object catch (error) {
      AppLogger.log(_tag, '● cancel failed: $error');
    }
  }

  @override
  Future<void> deleteRecording(String filePath) async {
    try {
      final f = File(filePath);
      if (f.existsSync()) await f.delete();
    } on Object catch (error) {
      AppLogger.log(_tag, '● deleteRecording failed: $error');
    }
  }

  @override
  Future<void> shutdown() async {
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
    if (_disposed) return;
    try {
      if (await _recorder.isRecording()) await _recorder.stop();
    } on Object catch (_) {}
  }

  /// 释放插件资源（App 退出时可调用，正常流程不用）。
  Future<void> dispose() async {
    _disposed = true;
    _amplitudeTimer?.cancel();
    await _recorder.dispose();
    await _eventController.close();
  }

  void _emit(SpeechPracticeEvent event) {
    if (_eventController.isClosed) return;
    _eventController.add(event);
  }
}
