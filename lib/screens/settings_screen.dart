import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:intl/intl.dart';

import '../database/app_database.dart';
import '../database/providers.dart';
import '../l10n/app_localizations.dart';
import '../providers/developer_options_provider.dart';
import '../providers/offline_asr_settings_provider.dart';
import '../providers/tts/tts_settings_provider.dart';
import '../services/tts/tts_engine.dart';
import '../providers/package_info_provider.dart';
import '../providers/reminder_settings_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/audio_library_provider.dart';
import '../providers/collection_provider.dart';
import '../providers/learning_progress_provider.dart';
import '../providers/new_user_guide_provider.dart';
import '../providers/tag_provider.dart';
import '../analytics/analytics_providers.dart';
import '../analytics/models/event_names.dart';
import '../config/client_distribution.dart';
import '../features/rating_prompt/presentation/rating_prompt_status_dialog.dart';
import '../features/user_region/user_region_override.dart';
import '../features/user_region/widgets/user_region_override_tile.dart';
import '../features/onboarding_survey/providers/onboarding_survey_provider.dart';
import '../services/demo_data_seeder.dart';
import '../models/dict_entry.dart';
import '../services/app_logger.dart';
import '../services/dictionary_service.dart';
import '../theme/app_theme.dart';
import '../providers/dictionary/dictionary_registry.dart';
import '../providers/dictionary/visible_sources_provider.dart';
import '../widgets/dictionary/dict_source_presentation.dart';
import 'asr_settings_screen.dart';
import 'dictionary_settings_screen.dart';
import 'display_settings_screen.dart';
import 'toast_debug_screen.dart';
import 'tts_settings_screen.dart';
import 'learning_settings_screen.dart';
import 'log_viewer_screen.dart';
import 'playback_settings_screen.dart';
import 'sound_settings_screen.dart';
import 'preferences_viewer_screen.dart';
import 'storage_browser_screen.dart';
import 'download_tasks_screen.dart';
import 'reminder_settings_screen.dart';
import '../widgets/common/svg_action_icon.dart';

const double _settingsLeadingIconExtent = 32;
const double _settingsSvgIconExtent = 26;

/// 设置页“评价我们”入口是否展示。
///
/// iOS 保持原行为；Android 仅 Google Play 包展示，直装 APK 没有商店评价页。
/// 渠道未注入（`null`）时同样隐藏，避免非商店构建误导用户去商店评价。
@visibleForTesting
bool showsRatingEntry(
  TargetPlatform platform,
  ClientDistribution? distribution,
) {
  return switch (platform) {
    TargetPlatform.iOS => true,
    TargetPlatform.android => distribution == ClientDistribution.play,
    _ => false,
  };
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// 连续点击版本号解锁开发者选项的计数器
  int _devTapCount = 0;
  DateTime? _lastDevTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(appSettingsProvider);
    final showDeveloperOptions = ref.watch(showDeveloperOptionsProvider);
    final settingsController = ref.read(appSettingsProvider.notifier);

    // 本地精简版：不展示「账户」「关于」「其它（存储）」三个分组，
    // 只保留外观、学习与版本号。
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.m),
        children: [
          _buildSection(
            context,
            title: l10n.appearance,
            children: [
              _buildThemeModeTile(context, l10n, settings, settingsController),
              _buildLanguageTile(context, l10n, settings, settingsController),
              _buildDisplaySettingsTile(context, l10n),
              _buildSoundSettingsTile(context, l10n),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          _buildStudySection(context, ref, l10n),
          const SizedBox(height: AppSpacing.m),
          _buildVersionLabel(context, ref, l10n),
          if (showDeveloperOptions) ...[
            const SizedBox(height: AppSpacing.m),
            _buildDeveloperSection(
              context,
              ref,
              l10n,
              settings,
              settingsController,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSection(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.m,
            AppSpacing.s,
            AppSpacing.m,
            AppSpacing.s,
          ),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Card(child: Column(children: _intersperseDividers(children))),
      ],
    );
  }

  /// 构建「学习」分组：提醒、学习、语音识别、语音合成、播放、词典等入口合并到同一张卡片中。
  Widget _buildStudySection(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    final reminderSettings = ref.watch(reminderSettingsProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final showAsr = ref.watch(showOfflineAsrSectionProvider);
    final settings = ref.watch(appSettingsProvider);
    final settingsController = ref.read(appSettingsProvider.notifier);

    return _buildSection(
      context,
      title: l10n.learningSection,
      children: [
        ListTile(
          leading: _settingsSvgIcon('assets/icon/bell.svg'),
          title: Text(l10n.reminderSettings),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (reminderSettings.savedReviewReminderEnabled)
                Text(
                  reminderSettings.formattedTime,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
              const SizedBox(width: AppSpacing.xs),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const ReminderSettingsScreen(),
            ),
          ),
        ),
        ListTile(
          leading: _settingsSvgIcon('assets/icon/book-shelf.svg'),
          title: Text(l10n.learningSettings),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const LearningSettingsScreen(),
            ),
          ),
        ),
        if (showAsr)
          ListTile(
            leading: _settingsThemedSvgIcon(
              context,
              'assets/icon/microphone.svg',
            ),
            title: Text(l10n.speechRecognition),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ref.watch(offlineAsrSettingsProvider).backend ==
                          AsrBackend.platform
                      ? l10n.asrBackendPlatform
                      : l10n.asrBackendOffline,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
                const SizedBox(width: AppSpacing.xs),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AsrSettingsScreen(),
              ),
            ),
          ),
        ListTile(
          leading: _settingsSvgIcon('assets/icon/speaker.svg'),
          title: Text(l10n.ttsSettings),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _ttsEngineSummary(l10n, ref.watch(ttsSettingsProvider).engine),
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
              const SizedBox(width: AppSpacing.xs),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const TtsSettingsScreen()),
          ),
        ),
        ListTile(
          leading: _settingsThemedSvgIcon(
            context,
            'assets/icon/play-pause.svg',
          ),
          title: Text(l10n.playbackSettings),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const PlaybackSettingsScreen(),
            ),
          ),
        ),
        _buildNativeLanguageTile(context, l10n, settings, settingsController),
        ListTile(
          leading: _settingsSvgIcon('assets/icon/locale-1.svg'),
          title: Text(l10n.dictionarySettings),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                dictSourceLabel(
                  l10n,
                  ref.watch(resolvedDefaultSourceIdProvider),
                ),
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
              const SizedBox(width: AppSpacing.xs),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const DictionarySettingsScreen(),
            ),
          ),
        ),
      ],
    );
  }

  /// 设置首页仅展示当前语音引擎品牌，口音和音色留在语音合成详情页展示。
  String _ttsEngineSummary(AppLocalizations l10n, TtsEngineKind engine) {
    return switch (engine) {
      TtsEngineKind.platform => platformSpeechEngineName(l10n),
      TtsEngineKind.edge => l10n.ttsEngineEdge,
      TtsEngineKind.kokoro || TtsEngineKind.piper => l10n.asrBackendOffline,
    };
  }

  /// 版本号标签，置于设置页最底部。
  /// 连续点击可解锁开发者选项。
  Widget _buildVersionLabel(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    final versionDisplay = ref.watch(packageInfoProvider).version;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _handleVersionTap(context, ref, l10n),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: Text(
            kReleaseMode
                ? 'Version $versionDisplay'
                : 'Version $versionDisplay (Debug)',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  /// 连续点击版本号解锁开发者选项。
  ///
  /// 两次点击间隔超过 1 秒重置计数。
  /// 第 4 次起显示剩余次数提示，第 7 次解锁。
  /// 已解锁时点击提示"已开启"。
  void _handleVersionTap(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    if (ref.read(showDeveloperOptionsProvider)) return;

    final now = DateTime.now();
    if (_lastDevTap != null &&
        now.difference(_lastDevTap!) > const Duration(seconds: 1)) {
      _devTapCount = 0;
    }
    _lastDevTap = now;
    _devTapCount++;

    if (_devTapCount >= 7) {
      _devTapCount = 0;
      ref.read(showDeveloperOptionsProvider.notifier).setEnabled(true);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(l10n.developerOptionsEnabled)));
    }
  }

  /// 构建开发者选项区域
  Widget _buildDeveloperSection(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    final formattedTimeMachine = _formatTimeMachineDateTime(
      context,
      settings.timeMachineDateTime,
    );
    return _buildSection(
      context,
      title: l10n.developer,
      children: [
        // 关闭开发者选项的开关（所有构建模式下均可见）
        SwitchListTile(
          secondary: _emojiIcon('🛠️'),
          title: Text(l10n.developerOptionsDisable),
          value: true,
          onChanged: (value) {
            if (!value) {
              ref.read(showDeveloperOptionsProvider.notifier).setEnabled(false);
              // 关闭开发者选项后入口不可见，恢复自动地区，避免强制地区残留。
              unawaited(
                ref
                    .read(userRegionOverrideStoreProvider)
                    .save(UserRegionOverride.auto),
              );
            }
          },
        ),
        UserRegionOverrideTile(leading: _emojiIcon('🌏')),
        ListTile(
          leading: _emojiIcon('🔧'),
          title: Text(l10n.timeMachine),
          trailing: _trailingValue(
            context,
            formattedTimeMachine ?? l10n.timeMachineUseSystemTime,
          ),
          onTap: () => _showTimeMachineDialog(
            context,
            l10n,
            controller,
            settings.timeMachineDateTime,
          ),
        ),
        ListTile(
          leading: _emojiIcon('📋'),
          title: const Text('日志'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const LogViewerScreen()),
          ),
        ),
        ListTile(
          leading: _emojiIcon('🧭'),
          title: Text(l10n.resetNewUserGuide),
          onTap: () => _resetNewUserGuide(context, ref, l10n),
        ),
        ListTile(
          leading: _emojiIcon('📝'),
          title: Text(l10n.resetOnboarding),
          onTap: () => _resetOnboarding(context, ref, l10n),
        ),
        ListTile(
          leading: _emojiIcon('🎭'),
          title: Text(l10n.demoMode),
          trailing: settings.isDemoModeLoading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Switch(
                  value: settings.isDemoMode,
                  onChanged: (value) =>
                      _toggleDemoMode(context, ref, controller, value),
                ),
        ),
        ListTile(
          leading: _emojiIcon('📖'),
          title: const Text('词典查询'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _showDictionaryLookupDialog(context),
        ),
        ListTile(
          leading: _emojiIcon('⭐'),
          title: const Text('评价提醒状态'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => const RatingPromptStatusDialog(),
          ),
        ),
        ListTile(
          leading: _emojiIcon('⚙️'),
          title: const Text('偏好设置'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const PreferencesViewerScreen(),
            ),
          ),
        ),
        ListTile(
          leading: _emojiIcon('💾'),
          title: const Text('内部存储'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const StorageBrowserScreen(),
            ),
          ),
        ),
        ListTile(
          leading: _emojiIcon('⬇️'),
          title: const Text('下载任务'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const DownloadTasksScreen(),
            ),
          ),
        ),
        ListTile(
          leading: _emojiIcon('🍞'),
          title: const Text('Toast 样式'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ToastDebugScreen()),
          ),
        ),
        // 仅 macOS：插件桌面端客户端不读取系统代理，开启后把系统代理写入下载插件。
        if (defaultTargetPlatform == TargetPlatform.macOS)
          SwitchListTile(
            secondary: _emojiIcon('🌐'),
            title: const Text('下载使用系统代理'),
            subtitle: const Text('默认开启；读取 macOS 系统代理，对之后开始的下载生效。无系统代理时直连'),
            value: ref.watch(useSystemProxyForDownloadsProvider),
            onChanged: (value) => ref
                .read(useSystemProxyForDownloadsProvider.notifier)
                .setEnabled(value),
          ),
      ],
    );
  }

  /// 重置页面级新用户引导状态，便于开发调试重复验证引导流程。
  Future<void> _resetNewUserGuide(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    await ref.read(guideControllerProvider.notifier).resetAll();

    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.resetNewUserGuideDone)));
  }

  /// 重置 Onboarding 问卷状态：清空问卷答案 SP key，便于开发调试。
  ///
  /// 故意**不动**用户的界面语言（`locale` SP key）和其它设置——老用户
  /// 已经选过中文，重置 onboarding 不应把他们的偏好一起抹掉，否则热重启后
  /// 会回退到"跟随系统"。
  ///
  /// `initialOnboardingCompletedProvider` 在 `main()` 通过
  /// `overrideWithValue` 注入，运行期不可改写，因此重置后必须重启 App
  /// 才能再次进入问卷。
  Future<void> _resetOnboarding(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final storage = ref.read(onboardingStorageProvider);
    await storage.clear();

    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.resetOnboardingDone)));
  }

  /// 显示词典查询对话框
  void _showDictionaryLookupDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) =>
          _DictionaryLookupDialog(service: ref.read(dictionaryServiceProvider)),
    );
  }

  /// 切换演示模式。
  ///
  /// 切库 3 步：准备目标库 → 切换指向 → 重新加载数据。
  /// 开启时创建演示数据库并 seed，关闭时切回生产数据库并清理文件。
  Future<void> _toggleDemoMode(
    BuildContext context,
    WidgetRef ref,
    AppSettings controller,
    bool enabled,
  ) async {
    controller.setDemoModeLoading(true);

    // 记住当前数据库名称，异常时用于恢复连接
    final currentDbName = enabled ? 'echo_loop.db' : 'echo_loop_demo.db';

    try {
      // Step 1: 关闭旧数据库（避免 Drift "multiple databases" 警告）
      await closeCurrentDatabase(
        studyTimeService: ref.read(studyTimeServiceProvider),
      );

      if (enabled) {
        // Step 2a: 创建并 seed demo 库（幂等）
        final demoDb = AppDatabase(openConnectionWithName('echo_loop_demo.db'));
        await DemoDataSeeder(demoDb).seedIfEmpty();
        // Step 3a: 切换指向
        switchAppDatabase(demoDb, (p) => ref.invalidate(p));
      } else {
        // Step 2b: 创建 prod 库
        final prodDb = AppDatabase(openConnectionWithName('echo_loop.db'));
        // Step 3b: 切换指向
        switchAppDatabase(prodDb, (p) => ref.invalidate(p));
        // 清理演示文件（demo 数据库已关闭）
        await DemoDataSeeder.cleanupFiles();
      }

      // Step 4: 重新加载数据（与 MainShell.initState 一致）
      await ref.read(audioLibraryProvider.notifier).loadLibrary();
      ref.read(collectionListProvider.notifier).loadCollections();
      ref.read(tagListProvider.notifier).loadTags();
      await ref.read(learningProgressProvider.notifier).loadAll();

      await controller.setDemoMode(enabled);
    } catch (e) {
      // 恢复数据库连接，防止 app 处于无数据库状态
      final fallbackDb = AppDatabase(openConnectionWithName(currentDbName));
      switchAppDatabase(fallbackDb, (p) => ref.invalidate(p));
      await ref.read(audioLibraryProvider.notifier).loadLibrary();
      ref.read(collectionListProvider.notifier).loadCollections();
      ref.read(tagListProvider.notifier).loadTags();
      await ref.read(learningProgressProvider.notifier).loadAll();

      controller.setDemoModeLoading(false);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Demo mode error: $e')));
    }
  }

  /// 显示时光机设置对话框。
  ///
  /// 对话框内允许分别选择日期与时间，并支持恢复系统时间。
  Future<void> _showTimeMachineDialog(
    BuildContext context,
    AppLocalizations l10n,
    AppSettings controller,
    DateTime? initialDateTime,
  ) async {
    DateTime? selectedDateTime = initialDateTime;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            final formattedDateTime = _formatTimeMachineDateTime(
              context,
              selectedDateTime,
            );
            return AlertDialog(
              title: Text(l10n.timeMachine),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formattedDateTime == null
                        ? l10n.timeMachineUseSystemTime
                        : '${l10n.timeMachineCurrentTime}: $formattedDateTime',
                  ),
                  const SizedBox(height: AppSpacing.m),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final nextDateTime = await _pickDate(
                              dialogContext,
                              selectedDateTime,
                            );
                            if (nextDateTime == null) return;
                            setState(() {
                              selectedDateTime = nextDateTime;
                            });
                          },
                          child: Text(l10n.timeMachineSelectDate),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final nextDateTime = await _pickTime(
                              dialogContext,
                              selectedDateTime,
                            );
                            if (nextDateTime == null) return;
                            setState(() {
                              selectedDateTime = nextDateTime;
                            });
                          },
                          child: Text(l10n.timeMachineSelectTime),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () {
                        setState(() {
                          selectedDateTime = null;
                        });
                      },
                      child: Text(l10n.timeMachineReset),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: () async {
                    await controller.setTimeMachineDateTime(selectedDateTime);
                    if (!dialogContext.mounted) return;
                    Navigator.of(dialogContext).pop();
                  },
                  child: Text(l10n.save),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// 选择时光机日期，并保留已有时间部分。
  Future<DateTime?> _pickDate(
    BuildContext context,
    DateTime? currentDateTime,
  ) async {
    final minimumDateTime = minimumTimeMachineDateTime(DateTime.now());
    final baseDateTime = _normalizedPickerBaseDateTime(
      currentDateTime,
      minimumDateTime: minimumDateTime,
    );
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: baseDateTime,
      firstDate: DateTime(
        minimumDateTime.year,
        minimumDateTime.month,
        minimumDateTime.day,
      ),
      lastDate: DateTime(2100, 12, 31),
    );
    if (pickedDate == null) return null;

    return normalizedFutureTimeMachineDateTime(
      DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        baseDateTime.hour,
        baseDateTime.minute,
      ),
      DateTime.now(),
    );
  }

  /// 选择时光机时间，并保留已有日期部分。
  Future<DateTime?> _pickTime(
    BuildContext context,
    DateTime? currentDateTime,
  ) async {
    final baseDateTime = _normalizedPickerBaseDateTime(
      currentDateTime,
      minimumDateTime: minimumTimeMachineDateTime(DateTime.now()),
    );
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: baseDateTime.hour,
        minute: baseDateTime.minute,
      ),
    );
    if (pickedTime == null) return null;

    return normalizedFutureTimeMachineDateTime(
      DateTime(
        baseDateTime.year,
        baseDateTime.month,
        baseDateTime.day,
        pickedTime.hour,
        pickedTime.minute,
      ),
      DateTime.now(),
    );
  }

  /// 为 picker 提供分钟精度的默认时间。
  DateTime _normalizedPickerBaseDateTime(
    DateTime? currentDateTime, {
    required DateTime minimumDateTime,
  }) {
    final baseDateTime = currentDateTime == null
        ? minimumDateTime
        : normalizedFutureTimeMachineDateTime(
            currentDateTime,
            minimumDateTime.subtract(const Duration(minutes: 1)),
          );
    return DateTime(
      baseDateTime.year,
      baseDateTime.month,
      baseDateTime.day,
      baseDateTime.hour,
      baseDateTime.minute,
    );
  }

  String? _formatTimeMachineDateTime(BuildContext context, DateTime? dateTime) {
    if (dateTime == null) return null;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return DateFormat('yyyy-MM-dd HH:mm', locale).format(dateTime);
  }

  /// 构建 emoji 图标（Learna AI 风格）
  Widget _emojiIcon(String emoji) {
    return SizedBox(
      width: 32,
      height: 32,
      child: Center(child: Text(emoji, style: const TextStyle(fontSize: 22))),
    );
  }

  /// 构建设置列表 SVG 图标，统一约束尺寸，避免资源原始尺寸影响行高。
  Widget _settingsSvgIcon(String assetName) {
    return SizedBox(
      width: _settingsLeadingIconExtent,
      height: _settingsLeadingIconExtent,
      child: Center(
        child: SvgPicture.asset(
          assetName,
          width: _settingsSvgIconExtent,
          height: _settingsSvgIconExtent,
        ),
      ),
    );
  }

  /// 构建随主题切换前景色的单色 SVG，保证深色卡面上的图标对比度。
  Widget _settingsThemedSvgIcon(BuildContext context, String assetName) {
    return SizedBox(
      width: _settingsLeadingIconExtent,
      height: _settingsLeadingIconExtent,
      child: Center(
        child: SvgPicture.asset(
          assetName,
          width: _settingsSvgIconExtent,
          height: _settingsSvgIconExtent,
          colorFilter: ColorFilter.mode(
            Theme.of(context).colorScheme.onSurfaceVariant,
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }

  /// 在 children 之间插入浅灰分割线
  List<Widget> _intersperseDividers(List<Widget> children) {
    if (children.length <= 1) return children;
    final result = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      result.add(children[i]);
      if (i < children.length - 1) {
        result.add(const Divider(height: 1, indent: 56));
      }
    }
    return result;
  }

  /// 开发者选项中显示「当前值 + chevron」的 trailing，保持与普通设置项一致的视觉。
  Widget _trailingValue(BuildContext context, String value) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: TextStyle(color: colorScheme.onSurfaceVariant)),
        const SizedBox(width: AppSpacing.xs),
        const Icon(Icons.chevron_right),
      ],
    );
  }

  Widget _buildThemeModeTile(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: _settingsSvgIcon('assets/icon/artist-palette.svg'),
      title: Text(l10n.themeMode),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _getThemeModeName(l10n, settings.themeMode),
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: AppSpacing.xs),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () => _showThemeModeDialog(context, l10n, settings, controller),
    );
  }

  /// 「声效」入口：音效等声音类设置。
  Widget _buildSoundSettingsTile(BuildContext context, AppLocalizations l10n) {
    return ListTile(
      leading: _settingsThemedSvgIcon(context, 'assets/icon/waveform.svg'),
      title: Text(l10n.soundSettings),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SoundSettingsScreen()),
      ),
    );
  }

  Widget _buildDisplaySettingsTile(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    return ListTile(
      leading: _settingsThemedSvgIcon(context, 'assets/icon/eye.svg'),
      title: Text(l10n.displaySettings),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const DisplaySettingsScreen(),
        ),
      ),
    );
  }

  Widget _buildLanguageTile(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: _settingsSvgIcon('assets/icon/locale.svg'),
      title: Text(l10n.language),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _getLanguageName(l10n, settings.locale),
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: AppSpacing.xs),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () => _showLanguageDialog(context, l10n, settings, controller),
    );
  }

  Widget _buildNativeLanguageTile(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final displayName =
        supportedNativeLanguages[settings.nativeLanguage] ??
        settings.nativeLanguage;
    return ListTile(
      leading: _settingsThemedSvgIcon(context, 'assets/icon/speak.svg'),
      title: Text(l10n.nativeLanguage),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            displayName,
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: AppSpacing.xs),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () =>
          _showNativeLanguageDialog(context, l10n, settings, controller),
    );
  }

  void _showNativeLanguageDialog(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.nativeLanguage),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.s),
              child: Text(
                l10n.nativeLanguageDescription,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final entry in supportedNativeLanguages.entries)
              _buildNativeLanguageOption(
                context,
                settings,
                controller,
                entry.key,
                entry.value,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNativeLanguageOption(
    BuildContext context,
    AppSettingsState settings,
    AppSettings controller,
    String code,
    String label,
  ) {
    final isSelected = settings.nativeLanguage == code;
    return ListTile(
      leading: isSelected
          ? SvgActionIcon(
              assetName: 'assets/icon/check-circle-3.svg',
              color: Theme.of(context).colorScheme.primary,
            )
          : Icon(
              Icons.circle_outlined,
              color: Theme.of(context).colorScheme.outline,
            ),
      title: Text(label),
      selected: isSelected,
      onTap: () {
        if (!isSelected) {
          ref.read(analyticsServiceProvider).track(
            Events.nativeLanguageChanged,
            {
              EventParams.previousLanguage: settings.nativeLanguage,
              EventParams.newLanguage: code,
            },
          );
        }
        controller.setNativeLanguage(code);
        Navigator.pop(context);
      },
    );
  }

  String _getThemeModeName(AppLocalizations l10n, ThemeMode mode) {
    return switch (mode) {
      ThemeMode.light => l10n.themeModeLight,
      ThemeMode.dark => l10n.themeModeDark,
      ThemeMode.system => l10n.themeModeSystem,
    };
  }

  String _getLanguageName(AppLocalizations l10n, Locale? locale) {
    if (locale == null) return l10n.languageSystem;
    if (locale.languageCode == 'zh') return l10n.languageChinese;
    if (locale.languageCode == 'en') return l10n.languageEnglish;
    return l10n.languageSystem;
  }

  void _showThemeModeDialog(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.themeMode),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildThemeOption(
              context,
              l10n,
              settings,
              controller,
              ThemeMode.system,
              Icons.brightness_auto_rounded,
              l10n.themeModeSystem,
            ),
            _buildThemeOption(
              context,
              l10n,
              settings,
              controller,
              ThemeMode.light,
              Icons.light_mode_rounded,
              l10n.themeModeLight,
            ),
            _buildThemeOption(
              context,
              l10n,
              settings,
              controller,
              ThemeMode.dark,
              Icons.dark_mode_rounded,
              l10n.themeModeDark,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeOption(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
    ThemeMode mode,
    IconData themeIcon,
    String label,
  ) {
    final isSelected = settings.themeMode == mode;
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: isSelected
          ? SvgActionIcon(
              assetName: 'assets/icon/check-circle-3.svg',
              color: colorScheme.primary,
            )
          : Icon(Icons.circle_outlined, color: colorScheme.outline),
      title: Row(
        children: [
          Icon(
            themeIcon,
            size: 22,
            color: isSelected ? colorScheme.primary : colorScheme.onSurface,
          ),
          const SizedBox(width: 12),
          Text(label),
        ],
      ),
      selected: isSelected,
      onTap: () {
        if (!isSelected) {
          ref.read(analyticsServiceProvider).track(Events.themeModeChanged, {
            EventParams.previousMode: settings.themeMode.name,
            EventParams.newMode: mode.name,
          });
        }
        controller.setThemeMode(mode);
        Navigator.pop(context);
      },
    );
  }

  void _showLanguageDialog(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
  ) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.language),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.s),
              child: Text(
                l10n.languageDescription,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            _buildLanguageOption(
              context,
              l10n,
              settings,
              controller,
              null,
              '⚙️',
              l10n.languageSystem,
            ),
            _buildLanguageOption(
              context,
              l10n,
              settings,
              controller,
              const Locale('en'),
              '🇺🇸',
              l10n.languageEnglish,
            ),
            _buildLanguageOption(
              context,
              l10n,
              settings,
              controller,
              const Locale('zh', 'CN'),
              '🇨🇳',
              l10n.languageChinese,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLanguageOption(
    BuildContext context,
    AppLocalizations l10n,
    AppSettingsState settings,
    AppSettings controller,
    Locale? locale,
    String emoji,
    String label,
  ) {
    final isSelected = settings.locale == locale;
    return ListTile(
      leading: isSelected
          ? SvgActionIcon(
              assetName: 'assets/icon/check-circle-3.svg',
              color: Theme.of(context).colorScheme.primary,
            )
          : Icon(
              Icons.circle_outlined,
              color: Theme.of(context).colorScheme.outline,
            ),
      title: Row(
        children: [
          Text(emoji, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 12),
          Text(label),
        ],
      ),
      selected: isSelected,
      onTap: () {
        if (!isSelected) {
          ref.read(analyticsServiceProvider).track(Events.appLocaleChanged, {
            EventParams.previousLocale:
                settings.locale?.languageCode ?? 'system',
            EventParams.newLocale: locale?.languageCode ?? 'system',
          });
        }
        controller.setLocale(locale);
        Navigator.pop(context);
      },
    );
  }
}

/// 词典查询对话框
///
/// 输入单词后调用 [DictionaryService.lookup] 查询，
/// 显示音标、释义、柯林斯星级和考试标签，未收录或查询失败时提示。
class _DictionaryLookupDialog extends StatefulWidget {
  const _DictionaryLookupDialog({required this.service});

  final DictionaryService service;

  @override
  State<_DictionaryLookupDialog> createState() =>
      _DictionaryLookupDialogState();
}

class _DictionaryLookupDialogState extends State<_DictionaryLookupDialog> {
  final _controller = TextEditingController();
  DictEntry? _result;
  bool _searched = false;
  bool _loading = false;
  bool _failed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final word = _controller.text.trim();
    if (word.isEmpty) return;

    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final entry = await widget.service.lookup(word);
      if (!mounted) return;
      setState(() {
        _result = entry;
        _searched = true;
        _loading = false;
      });
    } on DioException catch (error) {
      AppLogger.log('Dict', '开发者查词失败 type=${error.type}');
      if (!mounted) return;
      setState(() {
        _result = null;
        _searched = true;
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('词典查询'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                hintText: '输入单词...',
                suffixIcon: IconButton(
                  icon: const SvgActionIcon(
                    assetName: 'assets/icon/search.svg',
                  ),
                  onPressed: _lookup,
                ),
              ),
              onSubmitted: (_) => _lookup(),
            ),
            const SizedBox(height: 16),
            if (_loading)
              const CircularProgressIndicator()
            else if (_searched)
              _buildResult(),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  /// 构建查询结果展示
  Widget _buildResult() {
    if (_failed) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('查询失败', style: TextStyle(color: Colors.red, fontSize: 16)),
      );
    }
    if (_result == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('未收录', style: TextStyle(color: Colors.red, fontSize: 16)),
      );
    }

    final entry = _result!;
    return Flexible(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 单词 + 音标
            SelectableText(
              '${entry.word}  ${entry.phonetic}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),

            // 柯林斯星级
            if (entry.collins > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '柯林斯: ${'★' * entry.collins}${'☆' * (5 - entry.collins)}',
                  style: TextStyle(color: Colors.orange[700]),
                ),
              ),

            // 考试标签
            if (entry.examTags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 6,
                  children: entry.examTags
                      .map(
                        (tag) => Chip(
                          label: Text(
                            tag,
                            style: const TextStyle(fontSize: 12),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      )
                      .toList(),
                ),
              ),

            // 释义
            if (entry.translation != null)
              SelectableText(
                entry.translation!,
                style: const TextStyle(fontSize: 15),
              ),
          ],
        ),
      ),
    );
  }
}
