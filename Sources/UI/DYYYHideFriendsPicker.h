//
//  DYYYHideFriendsPicker.h
//  DYYY - 抖音密友黑名单好友选择器
//
//  样式对齐 DYYY 好友选择弹窗：居中卡片 + 半透明遮罩，主题色自适应。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DYYYHideFriendsPicker : NSObject

/// 打开「选择隐藏好友」居中卡片弹窗（互关好友多选，操作 HFBlacklist 黑名单）
+ (void)present;

@end

NS_ASSUME_NONNULL_END
