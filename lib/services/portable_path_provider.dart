import 'dart:io';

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
  /// 未设置环境变量时什么都不做，保持原行为（开发机、测试、其他平台不受影响）。
  static void installFromEnvironment({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final root = env[envVar]?.trim();
    if (root == null || root.isEmpty) return;
    install(root);
  }

  /// 直接把应用支持目录指向 [root]。
  static void install(String root) {
    final dir = Directory(root);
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
