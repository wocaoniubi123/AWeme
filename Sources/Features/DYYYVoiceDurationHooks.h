#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装语音时长统一/伪造 Hook（设置 key: `DYYYVoiceDuration`，秒数，0=关闭）。
/// 显示层：拦截 UILabel 显示 `N"` 格式的语音秒数文本，统一替换为配置值（覆盖所有语音显示位置）。
/// 数据层：运行时探测语音消息模型（候选类 + duration 属性名），swizzle getter 伪造时长（对方也看到配置值）。
FOUNDATION_EXPORT void DYYYStartVoiceDurationHooks(void);

NS_ASSUME_NONNULL_END
