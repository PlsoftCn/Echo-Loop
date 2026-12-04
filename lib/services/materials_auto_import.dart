import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../features/audio_import/audio_finalization_service.dart';
import '../features/audio_import/audio_registration_service.dart';
import '../features/audio_import/subtitle_pairing.dart';
import '../models/audio_item.dart';
import '../providers/audio_library_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/app_data_dir.dart';
import '../utils/transcript_picker.dart'
    show decodeTranscriptBytes, importLocalSubtitle;
import 'app_logger.dart';
import 'portable_path_provider.dart';

/// 启动期把「素材目录」（`我的补充\素材\生成`）里的音频一次性入库。
///
/// 触发条件：进程环境变量 `ECHO_LOOP_IMPORT_MATERIALS=1`，由 `导入数据.bat`
/// 在拉起 exe 前设置；平时双击启动不受影响。
///
/// 走的是和导入弹窗完全相同的链路（指纹落盘 → 注册入库 → 同名字幕入库），
/// 因此内容重复的文件会被自动跳过，重复运行不会产生重复条目。
/// 中文结果写 `<项目根>\素材导入日志.txt`，控制台/系统日志里只留英文。
Future<void> runMaterialsAutoImportIfRequested(WidgetRef ref) async {
  const tag = 'MaterialsAutoImport';
  if (!PortablePathProvider.autoImportRequested()) return;

  final dirPath = PortablePathProvider.materialsDir();
  final report = <String>[];
  void line(String text) {
    report.add(text);
    AppLogger.log(tag, text);
  }

  line('开始自动导入素材：${dirPath ?? '(未找到素材目录)'}');
  if (dirPath == null) {
    await _writeReport(report);
    return;
  }
  final dir = Directory(dirPath);
  if (!dir.existsSync()) {
    line('素材目录不存在，跳过。');
    await _writeReport(report);
    return;
  }

  final allowed = {
    ...audioImportExtensions,
    ...videoFileExtensions,
    ...subtitleImportExtensions,
  };
  final files = <File>[];
  for (final entity in dir.listSync(followLinks: false)) {
    if (entity is! File) continue;
    final ext = p.extension(entity.path).replaceFirst('.', '').toLowerCase();
    if (!allowed.contains(ext)) continue;
    files.add(entity);
  }
  if (files.isEmpty) {
    line('素材目录里没有可导入的文件。');
    await _writeReport(report);
    return;
  }

  final byName = <String, File>{for (final f in files) p.basename(f.path): f};
  final classification = classifyImportFiles(byName.keys);
  final pairing = matchSubtitlesForAudios(byName.keys);
  final audioNames = [
    ...classification.audioNames,
    ...classification.videoNames,
  ];
  if (audioNames.isEmpty) {
    line('目录里只有字幕、没有音频，跳过。');
    await _writeReport(report);
    return;
  }

  // 入库前确保音频库已加载，否则同名/同内容去重拿不到库内数据。
  final library = ref.read(audioLibraryProvider.notifier);
  if (ref.read(audioLibraryProvider).audioItems.isEmpty) {
    await library.loadLibrary();
  }

  // 素材库首页是「合集」列表：不建合集的话，导入的素材在界面里根本无处可见。
  // 这里保证有一个固定合集，把本次导入（含已存在的重复项）全部挂进去。
  final collectionList = ref.read(collectionListProvider.notifier);
  if (ref.read(collectionListProvider).collections.isEmpty) {
    await collectionList.loadCollections();
  }
  final collectionId = await _ensureMaterialsCollection(ref, collectionList, line);

  final dataDir = await getAppDataDirectory();
  final tmpDir = Directory(p.join(dataDir.path, 'tmp', 'audio_import'));
  await tmpDir.create(recursive: true);
  final registrationService = AudioRegistrationService();

  var added = 0;
  var skipped = 0;
  var failed = 0;
  final touchedIds = <String>[];

  for (final name in audioNames) {
    final file = byName[name]!;
    final displayName = p.basename(name);
    final itemName = p.basenameWithoutExtension(name);
    final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
    final subdir = isVideoImportExtension(ext) ? 'videos' : 'audios';

    try {
      final tmpPath = p.join(
        tmpDir.path,
        '${DateTime.now().microsecondsSinceEpoch}-$displayName',
      );
      await file.copy(tmpPath);
      final finalized = await AudioFinalizationService().finalize(
        dataDir: dataDir,
        tempRelativePath: p.join('tmp', 'audio_import', p.basename(tmpPath)),
        targetSubdir: subdir,
      );

      final result = await registrationService.registerSandboxedAudio(
        input: SandboxedAudioRegistrationInput(
          name: itemName,
          relativePath: finalized.relativePath,
          importSourceType: AudioImportSourceType.local,
          audioSha256: finalized.sha256,
          originalAudioSha256: finalized.originalSha256,
        ),
        audioLibrary: library,
        audioLibraryState: ref.read(audioLibraryProvider),
        collectionList: collectionList,
        collectionState: ref.read(collectionListProvider),
        collectionId: collectionId,
      );

      switch (result) {
        case AudioRegistrationAdded(:final item):
          added++;
          touchedIds.add(item.id);
          line('已导入：$displayName');
          await _attachSubtitle(ref, item, byName, pairing[name], line);
        case AudioRegistrationDuplicate(:final existingName):
          skipped++;
          final existing = ref
              .read(audioLibraryProvider)
              .audioItems
              .where((a) => a.name == existingName)
              .firstOrNull;
          if (existing != null) touchedIds.add(existing.id);
          line('已存在，跳过：$displayName（库中：$existingName）');
      }
    } catch (error) {
      failed++;
      line('导入失败：$displayName -> $error');
    }
  }

  // 重复项也要补齐合集归属，否则界面里依旧找不到。
  if (collectionId != null && touchedIds.isNotEmpty) {
    await collectionList.addAudiosToCollection(collectionId, touchedIds);
  }

  line('完成：新增 $added 个，重复跳过 $skipped 个，失败 $failed 个。');
  if (collectionId != null) line('已归入合集：$_materialsCollectionName');
  await _writeReport(report);

  // 标记已处理，避免同一次启动里再次触发。
  PortablePathProvider.consumeAutoImportRequest();
}

/// 素材合集名称：导入的素材统一归到这里，素材库首页才能看到。
const _materialsCollectionName = '我的素材';

/// 找到（没有就建）素材合集，返回其 id；失败返回 null（素材仍会入库，只是暂不归集）。
Future<String?> _ensureMaterialsCollection(
  WidgetRef ref,
  CollectionList collectionList,
  void Function(String) line,
) async {
  try {
    final existing = ref
        .read(collectionListProvider)
        .collections
        .where((c) => c.name == _materialsCollectionName)
        .firstOrNull;
    if (existing != null) return existing.id;
    await collectionList.createCollection(_materialsCollectionName);
    final created = ref
        .read(collectionListProvider)
        .collections
        .where((c) => c.name == _materialsCollectionName)
        .firstOrNull;
    if (created != null) {
      line('已创建合集：$_materialsCollectionName');
      return created.id;
    }
  } catch (error) {
    line('合集处理失败（素材仍会入库）：$error');
  }
  return null;
}

/// 同名（去扩展名）字幕一并入库；失败只记一行，不影响音频本身。
Future<void> _attachSubtitle(
  WidgetRef ref,
  AudioItem item,
  Map<String, File> byName,
  String? subtitleName,
  void Function(String) line,
) async {
  if (subtitleName == null) return;
  final subtitleFile = byName[subtitleName];
  if (subtitleFile == null) return;
  if (item.hasTranscript) return;
  final ext = p.extension(subtitleName).replaceFirst('.', '').toLowerCase();
  try {
    final decoded = await decodeTranscriptBytes(
      await subtitleFile.readAsBytes(),
    );
    await importLocalSubtitle(
      ref,
      item,
      text: decoded.text,
      ext: ext,
    );
    line('  已附字幕：$subtitleName');
  } catch (error) {
    line('  字幕未导入：$subtitleName -> $error');
  }
}

Future<void> _writeReport(List<String> lines) async {
  final root = PortablePathProvider.detectPortableRoot();
  if (root == null) return;
  try {
    final file = File(p.join(root, '素材导入日志.txt'));
    final stamp = DateTime.now().toString().substring(0, 19);
    await file.writeAsString(
      '[$stamp]\r\n${lines.join('\r\n')}\r\n\r\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {
    // 报告写不出来不影响导入结果，系统日志里已有同样内容。
  }
}
