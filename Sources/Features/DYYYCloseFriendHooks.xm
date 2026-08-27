//
//  DYYYCloseFriendHooks.xm
//  DYYY - 抖音密友（按好友粒度精确隐藏）适配层
//
//  说明：实测「静态白名单 key + cell 直接 ivar 遍历」无法穿透抖音 ListKit 深层容器
//        （awelistkit_cellModel / cellViewModel / model 等），且 tableView:willDisplayCell:
//        是 delegate 方法，hook UITableView 类拦不到。因此复用经过验证的 HFBlacklist 体系：
//        - HFDiscovery：运行时扫描发现实际用户字段/容器 key
//        - HFBlacklist：delegate 动态 swizzle + 深层容器穿透 + 行高归零 + 复用恢复
//        - HFReporter：定时补装 + 主动扫描兜底
//  本文件只负责：把「选择隐藏好友」（DYYYCloseFriendList 的 uid）同步为 HFBlacklist 黑名单，
//        并保留消息横幅/侧边栏、播放页关注提示等非 cell 控件的按好友粒度隐藏。
//

#import <objc/runtime.h>
#import "AwemeHeaders.h"
#import "HFConstants.h"
#import "HFDiscovery.h"
#import "HFBlacklist.h"
#import "HFReporter.h"

// 保存键（与 DYYYAutoMessage.xm 一致）
static NSString *const kDYYYCloseFriendHideEnabledKey = @"DYYYCloseFriendHideEnabled";
static NSString *const kDYYYCloseFriendListKey        = @"DYYYCloseFriendList";

// 选中隐藏好友的 uid 列表（DYYYCloseFriendList 为续火花好友池字典数组，取 uid 字段）
static NSArray<NSString *> *DYYYCFSelectedUids(void) {
    NSArray *list = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYCloseFriendListKey];
    if (![list isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *uids = [NSMutableArray array];
    for (id item in list) {
        NSString *uid = nil;
        if ([item isKindOfClass:[NSDictionary class]]) {
            id v = item[@"uid"];
            uid = [v isKindOfClass:[NSString class]] ? v : nil;
        } else if ([item isKindOfClass:[NSString class]]) {
            uid = item;
        }
        if (uid.length > 0) [uids addObject:uid];
    }
    return uids;
}

// 同步选中好友到 HFBlacklist 黑名单（黑名单未变时不重复广播，避免频繁 reload）
static void DYYYCFSyncBlacklist(void) {
    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:kDYYYCloseFriendHideEnabledKey];
    NSArray *uids = DYYYCFSelectedUids();
    NSSet *target = [NSSet setWithArray:uids];
    NSSet *current = [NSSet setWithArray:[HFBlacklist blockedIDs]];
    if (![target isEqualToSet:current]) {
        for (NSString *uid in target) {
            if (![current containsObject:uid]) [HFBlacklist addBlockedID:uid];
        }
        for (NSString *uid in current) {
            if (![target containsObject:uid]) [HFBlacklist removeBlockedID:uid];
        }
        [HFBlacklist postBlacklistChangedNotification];
    }
    HFSetBool(HF_KEY_BLACKLIST_ENABLED, enabled);
}

// ============================================================
// 非 cell 控件：消息横幅/侧边栏、播放页关注提示（按好友粒度）
// 由 HFBlacklist 深层穿透匹配（findUserObjectInObject + isUserObjectBlocked）
// ============================================================

%hook AWEIMMessageTabOptPushBannerView
- (void)layoutSubviews {
    %orig;
    [HFBlacklist hideCellIfContainsBlockedUser:self];
}
%end

%hook AWEIMMessageTabSideBarView
- (void)layoutSubviews {
    %orig;
    [HFBlacklist hideCellIfContainsBlockedUser:self];
}
%end

%hook AWEPlayInteractionFollowPromptView
- (void)layoutSubviews {
    %orig;
    [HFBlacklist hideCellIfContainsBlockedUser:self];
}
%end

// ============================================================
// 构造：启动 HF 体系 + 同步黑名单
// ============================================================
%ctor {
    [HFDiscovery scanAndLog];
    [HFReporter start];
    DYYYCFSyncBlacklist();
    [HFBlacklist setupUserRegistry];
    // 监听设置/选择变化，同步黑名单（setObject 触发 NSUserDefaultsDidChangeNotification）
    [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                      object:nil queue:nil usingBlock:^(NSNotification *note) {
        DYYYCFSyncBlacklist();
    }];
}
