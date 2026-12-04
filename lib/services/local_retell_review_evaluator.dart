/// 复述评估的本地实现：录音 → 本地 ASR 转录 → 本地评分。
///
/// 云端评估必须带登录令牌（无令牌直接 401），本地实现让「AI 评估」在没有账号、
/// 没有网络的情况下也能给出可用的反馈。整条链路复用 App 已有的 FFmpeg 转码与
/// sherpa-onnx 离线识别，不引入新依赖。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../features/audio_import/audio_transcode_service.dart';
import '../models/retell_review_evaluation.dart';
import 'app_logger.dart';
import 'asr/asr_model_manager.dart';
import 'asr/offline_asr_engine.dart';
import 'retell_review_local_scorer.dart';

/// 本地评估不可用的原因。
///
/// [code] 会进入 `RetellReviewEvaluationState.errorCode`，由 UI 映射文案：
/// - `local_model_missing`：还没有下载离线识别模型
/// - `local_decode_failed`：录音解码成 16k WAV 失败
/// - `local_transcribe_failed`：识别引擎初始化或推理失败
/// - `local_empty_transcript`：识别结果为空（没说话 / 太吵）
class LocalRetellReviewException implements Exception {
  final String code;
  final String message;

  const LocalRetellReviewException(this.code, this.message);

  @override
  String toString() => 'LocalRetellReviewException($code, $message)';
}

class LocalRetellReviewEvaluator {
  static const _tag = 'RetellLocal';

  final AudioTranscodeService transcode;
  final AsrModelManager modelManager;
  final OfflineAsrEngine Function() engineFactory;
  final Uuid uuid;

  LocalRetellReviewEvaluator({
    required this.transcode,
    required this.modelManager,
    required this.engineFactory,
    Uuid? uuid,
  }) : uuid = uuid ?? const Uuid();

  /// 跑一次本地评估。
  ///
  /// [model] 是设置里当前选中的离线识别模型；未下载时直接抛
  /// [LocalRetellReviewException]（`local_model_missing`），不去解音频。
  Future<RetellReviewEvaluation> evaluate({
    required File audio,
    required String originalText,
    required AsrModelInfo model,
    String languageCode = 'zh',
  }) async {
    if (!await modelManager.isModelDownloaded(model.id)) {
      throw const LocalRetellReviewException(
        'local_model_missing',
        'offline ASR model not downloaded',
      );
    }

    final tempDir = await getTemporaryDirectory();
    final wav = File(p.join(tempDir.path, 'retell_local_${uuid.v4()}.wav'));
    OfflineAsrEngine? engine;
    try {
      final decoded = await transcode.transcodeToPcmWav16k(
        source: audio,
        output: wav,
      );
      if (!decoded) {
        throw const LocalRetellReviewException(
          'local_decode_failed',
          'transcode to 16k wav failed',
        );
      }

      final modelDir = await modelManager.modelDir(model.id);
      String? vadPath;
      if (await modelManager.isModelDownloaded(vadModelId)) {
        vadPath = p.join(
          await modelManager.modelDir(vadModelId),
          'silero_vad.onnx',
        );
      }

      engine = engineFactory();
      await engine.initialize(
        AsrModelConfig(
          model: model,
          modelDir: modelDir,
          numThreads: AsrModelConfig.recommendedThreads(),
          vadModelPath: vadPath,
        ),
      );

      final segments = await engine.transcribeSegments(wav.path);
      final transcript = segments
          .map((s) => s.text.trim())
          .where((t) => t.isNotEmpty)
          .join(' ')
          .trim();
      if (transcript.isEmpty) {
        throw const LocalRetellReviewException(
          'local_empty_transcript',
          'no speech recognized',
        );
      }

      final duration = _wavDuration(wav);
      AppLogger.log(
        _tag,
        '本地评分 model=${model.id} chars=${transcript.length} '
            'duration=${duration?.inMilliseconds}ms',
      );
      return scoreRetellReviewLocal(
        reference: originalText,
        hypothesis: transcript,
        audioDuration: duration,
        languageCode: languageCode,
      );
    } on LocalRetellReviewException {
      rethrow;
    } on Object catch (error, stackTrace) {
      AppLogger.log(_tag, '本地评估失败: error=$error stack=$stackTrace');
      throw LocalRetellReviewException('local_transcribe_failed', '$error');
    } finally {
      try {
        await engine?.dispose();
      } catch (_) {}
      try {
        if (await wav.exists()) await wav.delete();
      } catch (_) {}
    }
  }

  /// 16 kHz / 单声道 / PCM16 的 WAV：按字节数反推时长。
  Duration? _wavDuration(File wav) {
    try {
      final bytes = wav.lengthSync();
      const headerBytes = 44;
      const bytesPerSecond = 16000 * 2;
      if (bytes <= headerBytes) return null;
      return Duration(
        milliseconds:
            ((bytes - headerBytes) * 1000 / bytesPerSecond).round(),
      );
    } catch (_) {
      return null;
    }
  }
}
