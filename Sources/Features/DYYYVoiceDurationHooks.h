#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装语音时长伪造 Hook（设置 key: `DYYYVoiceDuration`，秒数，0=关闭）。
/// 仅对「自己发送的」语音消息生效：运行时探测语音消息模型（候选类 + duration 属性名），
/// 对 isSelf/isOutgoing/isMine 的消息 swizzle duration getter 返回配置值——
/// 自己显示配置秒数、发送携带配置时长、对方也看到配置秒数；他人语音保持真实时长。
FOUNDATION_EXPORT void DYYYStartVoiceDurationHooks(void);

NS_ASSUME_NONNULL_END
