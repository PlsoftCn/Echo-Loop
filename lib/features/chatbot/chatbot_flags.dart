/// 通用 Chatbot 组件的编译期开关。
///
/// 编译期开关保留硬停能力；运行期全球显隐由 remote config
/// （RemoteFeature.aiChatAssistant）控制。
library;

/// 是否对用户暴露 chatbot 入口（句子讲解页 / 学习任务页 AppBar AI 按钮等）。
///
/// 当前 **false**：AI 助教整体屏蔽（2026-12-05 按用户要求下线）。关闭后所有入口
/// 一律自隐藏：逐句精听/跟读/复述/收藏复习等页面的「问 AI」按钮、句子讲解页与
/// 文本选区的「问 AI」动作都不会渲染，聊天面板无法打开。
/// 需要恢复时改回 true 即可（面板、会话状态、后端链路代码均原样保留）。
const bool kChatbotEnabled = false;

/// 是否使用 debug 假流实现（[FakeChatApiClient]）替代真实网络客户端。
///
/// 默认 **false**（走真实后端）。仅本地联调 / 手动验收（后端未就绪时跑通流式/停止/
/// markdown/多轮）时临时置 true；不进 release 逻辑分支。
const bool kChatbotUseFakeApi = false;
