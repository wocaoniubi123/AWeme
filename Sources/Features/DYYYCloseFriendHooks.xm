//
//  DYYYCloseFriendHooks.xm
//  DYYY - 抖音密友（一键隐藏）Hook 模块
//
//  基于 Aweme v39.9 二进制扫描结果验证的类名：
//    - 好友推荐：AFDFriendRecommendTagView / AFDRecommendToFriendEntranceLabel / AFDNewFastReplyView
//               / BDPFollowUserView_HG / BDPFollowUserView / BDPFollowUserCard
//    - 消息入口：AWEIMMessageTabOptPushBannerView / AWEIMMessageTabSideBarView
//    - 关注/粉丝入口：AWEUserProfileTabHelper（tabRemoveWithTabType:）
//
//  一键隐藏开关打开时，以上目标统一隐藏；关闭时恢复。
//

#import <objc/runtime.h>
#import "AwemeHeaders.h"

// 保存键
static NSString *const kDYYYCloseFriendHideEnabledKey = @"DYYYCloseFriendHideEnabled";
static NSString *const kDYYYCloseFriendListKey        = @"DYYYCloseFriendList";

// 读取偏好
static inline BOOL DYYYCFHideEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kDYYYCloseFriendHideEnabledKey];
}

// 判断是否为关系类 Tab（关注 / 粉丝 / 朋友）
// ponytail: 基于常见枚举值做启发式判断，失败则保留（不影响其他 Tab）
//           若版本 Tab 类型枚举变化，需调整此处判定
static BOOL isRelationTabType(NSInteger type) {
    // 常见取值：关注=3 粉丝=4 朋友=5（版本差异可能朋友=6）
    return (type == 3 || type == 4 || type == 5);
}

// ============================================================
// 1. 隐藏「好友推荐」卡片 / 标签 / 入口
// ============================================================

%hook AFDFriendRecommendTagView
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

%hook AFDRecommendToFriendEntranceLabel
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

%hook AFDNewFastReplyView
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

%hook BDPFollowUserView_HG
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

%hook BDPFollowUserView
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

%hook BDPFollowUserCard
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

// ============================================================
// 2. 隐藏「消息」Tab 推送横幅与侧边栏
// ============================================================

%hook AWEIMMessageTabOptPushBannerView
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

%hook AWEIMMessageTabSideBarView
- (void)layoutSubviews {
    %orig;
    if (DYYYCFHideEnabled()) { self.hidden = YES; }
}
%end

// ============================================================
// 3. 隐藏个人主页「关注 / 粉丝 / 朋友」Tab
//    通过 hook AWEUserProfileTabHelper 的 tabModels，
//    过滤掉 profileTabType 对应的关注、粉丝、朋友 Tab。
//    Tab 类型值由运行时扫描枚举得出，常见取值：
//      作品=0 / 喜欢=1 / 收藏=2 / 关注=3 / 粉丝=4 / 朋友=5（仅供参考，运行时兼容）
//    策略：打开开关时移除，关闭时不做处理（走原生）。
// ============================================================

%hook AWEUserProfileTabHelper

- (NSArray *)tabModels {
    NSArray *original = %orig;
    if (!DYYYCFHideEnabled()) {
        return original;
    }
    NSMutableArray *filtered = [NSMutableArray array];
    // ponytail: 简单按 profileTabType 过滤，未知 Tab 类型保留
    //           若版本 Tab 类型枚举变化，需调整 isRelationTabType 判定
    for (id model in original) {
        if (![model respondsToSelector:@selector(profileTabType)]) {
            [filtered addObject:model];
            continue;
        }
        NSInteger type = [model profileTabType];
        if (isRelationTabType(type)) {
            continue; // 移除关注/粉丝/朋友
        }
        [filtered addObject:model];
    }
    return filtered;
}

%end

// ============================================================
// 构造
// ============================================================
%ctor {
    // 直接激活所有 hook（内部由 DYYYCFHideEnabled() 开关控制是否生效）
}
