// Windows 本地构建用空实现。
//
// 背景：Google 的 Firebase C++ SDK（12.7.0）预编译库是基于 VS2022 的 STL 构建的，
// 链接阶段会要求 __std_find_trivial_* 等只有 VS2022 运行时库才提供的符号。
// 本机只有 VS2019，无法链接；而 Echo-Loop 在 Windows 上本来也不初始化 Firebase
// （lib/firebase_options.dart 对 windows 直接抛 UnsupportedError，调用处有 try/catch），
// 所以这里用空实现替换插件本体，仅满足插件注册符号，避免引入 Firebase 静态库。

#include "include/firebase_core/firebase_core_plugin_c_api.h"

void FirebaseCorePluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  (void)registrar;
}
