import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// 把 path_provider 的「Application Support」重定向到可配置目录，让数据跟着项目文件夹走。
///
/// 默认（Windows）是 `%APPDATA%\<公司>\<应用>`，机器相关、和项目目录脱钩：
/// 换电脑要单独搬，清 AppData 就全丢。设定环境变量 [envVar] 后，应用数据
/// 落到该目录下，整个 `GtHbProj\` 拷贝即完成迁移。
///
/// 只影响「应用支持目录」这一个入口。缓存、临时目录等仍走系统默认，
/// 因为它们本来就该是机器本地的、可丢弃的。
class PortablePathProvider extends PathProviderPlatform {
  PortablePathProvider(this._inner, this._supportDir);

  /// 真正干活的平台实现（Windows 上是 PathProviderWindows）。
  final PathProviderPlatform _inner;

  /// 重定向后的应用支持目录（绝对路径）。
  final String _supportDir;

  /// 环境变量名：设置后启用重定向，值为数据根目录。
  static const envVar = 'ECHO_LOOP_DATA_DIR';

  /// 在 `WidgetsFlutterBinding.ensureInitialized()` 之后、任何路径读取之前调用。
  ///
  /// 优先级：环境变量 > 可执行文件位置推断 > 平台默认。
  /// 推断这一层是为了「直接双击 exe」也能落在项目目录里——不经过启动脚本时
  /// 没有环境变量，若不做推断，数据又会散回 %APPDATA%。
  static void installFromEnvironment({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final fromEnv = env[envVar]?.trim();
    if (fromEnv != null && fromEnv.isNotEmpty) {
      install(fromEnv);
      return;
    }
    final detected = detectPortableRoot();
    if (detected != null) install(p.join(detected, 'appdata'));
  }

  /// 便携包的根标记文件名。发布包（无 .git、无 pubspec.yaml）靠它认根。
  static const portableMarker = 'echo-loop-portable';

  /// 环境变量名：设为 1 时，本次启动自动把素材目录里的音频入库。
  ///
  /// 由 `导入数据.bat` 在拉起 exe 前设置，日常双击启动不会触发。
  static const autoImportEnvVar = 'ECHO_LOOP_IMPORT_MATERIALS';

  static bool _autoImportPending =
      (Platform.environment[autoImportEnvVar] ?? '').trim() == '1';

  /// 本次启动是否要求自动导入素材（读一次即视为已消费，见 [consumeAutoImportRequest]）。
  static bool autoImportRequested() => _autoImportPending;

  /// 导入跑完后清掉请求标记，避免同一进程内重复执行。
  static void consumeAutoImportRequest() => _autoImportPending = false;

  /// 从可执行文件所在目录逐级上溯，找到项目根。
  ///
  /// 两种认法，满足其一即可：
  ///  - 便携发布包：目录里有 [portableMarker] 标记文件；
  ///  - 源码目录：同时有 pubspec.yaml 和 .git（两个都要，避免误判）。
  /// 最多上溯 8 层，找不到返回 null，调用方回落到平台默认行为。
  static String? detectPortableRoot() {
    Directory dir;
    try {
      dir = File(Platform.resolvedExecutable).parent;
    } catch (_) {
      return null;
    }
    for (var depth = 0; depth < 8; depth++) {
      if (File(p.join(dir.path, portableMarker)).existsSync()) return dir.path;
      final hasPubspec = File(p.join(dir.path, 'pubspec.yaml')).existsSync();
      final hasGit = Directory(p.join(dir.path, '.git')).existsSync();
      if (hasPubspec && hasGit) return dir.path;
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    return null;
  }

  /// 素材目录（相对项目根）：`我的补充\素材\生成`。
  ///
  /// 导入弹窗默认从这个目录开始，省得每次手动翻路径。
  /// 便携发布包里没有这个目录，就现建一个，反正里面就是放 mp3/srt。
  static String? materialsDir() {
    final root = detectPortableRoot();
    if (root == null) return null;
    final candidates = <String>[
      p.join(root, '我的补充', '素材', '生成'),
      p.join(p.dirname(root), '我的补充', '素材', '生成'),
    ];
    for (final c in candidates) {
      if (Directory(c).existsSync()) return c;
    }
    try {
      Directory(candidates.first).createSync(recursive: true);
      return candidates.first;
    } catch (_) {
      return null;
    }
  }

  /// 直接把应用支持目录指向 [root]。
  static void install(String root) {    final dir = Directory(root);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    PathProviderPlatform.instance = PortablePathProvider(
      PathProviderPlatform.instance,
      dir.path,
    );
  }

  @override
  Future<String?> getApplicationSupportPath() async => _supportDir;

  // 其余路径维持平台默认实现，避免无意中改变缓存/临时目录语义。

  @override
  Future<String?> getTemporaryPath() => _inner.getTemporaryPath();

  @override
  Future<String?> getApplicationCachePath() => _inner.getApplicationCachePath();

  @override
  Future<String?> getApplicationDocumentsPath() =>
      _inner.getApplicationDocumentsPath();

  @override
  Future<String?> getLibraryPath() => _inner.getLibraryPath();

  @override
  Future<String?> getDownloadsPath() => _inner.getDownloadsPath();

  @override
  Future<String?> getExternalStoragePath() => _inner.getExternalStoragePath();

  @override
  Future<List<String>?> getExternalCachePaths() =>
      _inner.getExternalCachePaths();

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) => _inner.getExternalStoragePaths(type: type);
}
