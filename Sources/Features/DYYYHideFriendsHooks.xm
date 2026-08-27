//
//  DYYYHideFriendsHooks.xm
//  DYYY - 抖音密友（隐藏好友）Hook 模块
//
//  由独立 tweak HideFriends v1.4.0 并入 DYYY：
//  - 移除原 UIWindow 双指长按/悬浮入口（与 DYYY 手势冲突），
//    入口改为 DYYY 设置页「功能 → 抖音密友」。
//  - 保留好友推荐/消息入口/关注列表隐藏与黑名单精确隐藏逻辑。
//

#import <objc/runtime.h>

#import "AwemeHeaders.h"
#import "HFConstants.h"
#import "HFBlacklist.h"
#import "HFDiscovery.h"
#import "HFReporter.h"

// ============================================================
// %group 1：隐藏「好友推荐」卡片/标签/入口（AFD 系列）
// 策略：layoutSubviews 中强制 hidden
// ============================================================
%group HFHideFriendRecommendGroup

%hook AFDRecommendToFriendTagView

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%hook AFDRecommendToFriendEntranceLabel

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%hook AFDFriendRecommendTagView

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%hook AFDNewFastReplyView

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%end // HFHideFriendRecommendGroup

// ============================================================
// %group 2：隐藏「消息/私信」入口、推送横幅、侧边栏（AWEIM 系列）
// ============================================================
%group HFHideMessageEntryGroup

%hook AWEIMMessageTabOptPushBannerView

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_MESSAGE_ENTRY)) {
        self.hidden = YES;
    }
}

%end

%hook AWEIMMessageTabSideBarView

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_MESSAGE_ENTRY)) {
        self.hidden = YES;
    }
}

%end

%end // HFHideMessageEntryGroup

// ============================================================
// %group 3：隐藏「关注/粉丝」列表入口
// 注意：AWEUserTabListModel 是待实测区（空实现），保留开关保护
// ============================================================
%group HFHideFriendListGroup

%hook AWEUserTabListModel

- (NSString *)profileLandingTab {
    NSString *origin = %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_LIST)) {
        // TODO(实测): 抖音该字段的取值（如 @"post" 代表作品页）
    }
    return origin;
}

%end

%end // HFHideFriendListGroup

// ============================================================
// %group 4：按抖音号黑名单隐藏
// 思路：cell 即将显示时反射查找 AWEUserModel，对比黑名单命中则隐藏；
// 同时监听黑名单变更通知，触发已加载列表 reloadData。
// ============================================================
%group HFBlacklistGroup

%hook UICollectionView

- (void)collectionView:(UICollectionView *)collectionView
       willDisplayCell:(UICollectionViewCell *)cell
    forItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!HFGetBool(HF_KEY_BLACKLIST_ENABLED)) {
        return;
    }
    NSArray *ids = [HFBlacklist blockedIDs];
    dispatch_async(dispatch_get_main_queue(), ^{
        [HFBlacklist markMutualFollowCell:cell userObj:nil];
        if (ids.count == 0) {
            return;
        }
        [HFBlacklist matchAndHideCellIfBlocked:cell];
    });
}

%end

%hook UITableView

- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!HFGetBool(HF_KEY_BLACKLIST_ENABLED)) {
        return;
    }
    NSArray *ids = [HFBlacklist blockedIDs];
    dispatch_async(dispatch_get_main_queue(), ^{
        [HFBlacklist markMutualFollowCell:cell userObj:nil];
        if (ids.count == 0) {
            return;
        }
        [HFBlacklist matchAndHideCellIfBlocked:cell];
    });
}

%end

%end // HFBlacklistGroup

// ============================================================
// %group 5：隐藏「关注用户卡片」（BDP 系列）
// ============================================================
%group HFHideBDPFollowGroup

%hook BDPFollowUserView_HG

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%hook BDPFollowUserView

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%hook BDPFollowUserCard

- (void)layoutSubviews {
    %orig;
    if (HFShouldHide(HF_KEY_HIDE_FRIEND_RECOMMEND)) {
        self.hidden = YES;
    }
}

%end

%end // HFHideBDPFollowGroup

// ============================================================
// 构造：统一激活各分组
// ============================================================
%ctor {
    // 启动本地维护：定时补装注册表 hook + 主动扫描隐藏兜底（纯离线）
    [HFReporter start];

    // 自适应扫描：后台发现抖音用户模型类与字段
    [HFDiscovery scanAndLog];

    // 延迟等 AWEUserModel 类加载后安全 swizzle setter，建立 UID↔抖音号注册表
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [HFBlacklist setupUserRegistry];
    });

    // 黑名单变更通知：收到后遍历所有 keyWindow 视图层级 reload 列表
    [[NSNotificationCenter defaultCenter]
        addObserverForName:HF_BLACKLIST_CHANGED_NOTIFICATION
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *_Nonnull note) {
        [HFBlacklist scanAndHideVisibleCells];
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                UIViewController *root = window.rootViewController;
                if (root && root.view.window) {
                    [HFBlacklist reloadAllListsInView:root.view];
                }
            }
        }
    }];

    %init(HFHideFriendRecommendGroup);
    %init(HFHideMessageEntryGroup);
    %init(HFHideFriendListGroup);
    %init(HFBlacklistGroup);
    %init(HFHideBDPFollowGroup);
}
