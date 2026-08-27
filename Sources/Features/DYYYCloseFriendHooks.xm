//
//  DYYYCloseFriendHooks.xm
//  DYYY - 抖音密友（按好友粒度精确隐藏）Hook 模块
//
//  需求：只隐藏「选择隐藏好友」中选中的好友，不隐藏整个控件。
//  覆盖范围（基于 Aweme v39.9 二进制扫描验证的类名）：
//    - 好友推荐：推荐流/搜索中的好友推荐卡片与标签（随 cell 隐藏）
//    - 消息入口：AWEIMMessageTabOptPushBannerView / AWEIMMessageTabSideBarView
//    - 关注/粉丝/朋友列表：个人主页互关/关注/粉丝/朋友列表 cell
//
//  实现：hook UICollectionView/UITableView 的 willDisplayCell，
//        从 cell 中轻量提取用户 uid（白名单 key，最多两级），
//        命中选中好友列表则隐藏该 cell；消息横幅/侧边栏单独 hook。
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

// 安全 KVC：对象无该 key 或取值异常时返回 nil，避免 NSUnknownKeyException
static id DYYYCFSafeKV(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    if (![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *e) {
        return nil;
    }
}

// 选中隐藏好友的 uid 集合（DYYYCloseFriendList 为续火花好友池字典数组，取 uid 字段）
static NSSet *DYYYCFSelectedUids(void) {
    NSArray *list = [[NSUserDefaults standardUserDefaults] objectForKey:kDYYYCloseFriendListKey];
    if (![list isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *uids = [NSMutableSet set];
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

// 从用户对象提取 uid（白名单 key）
static NSString *DYYYCFUidOf(id obj) {
    if (!obj) return nil;
    for (NSString *k in @[@"uid", @"userId", @"userID"]) {
        id v = DYYYCFSafeKV(obj, k);
        if ([v isKindOfClass:[NSString class]] && [v length] > 0) return v;
        if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    }
    return nil;
}

// 在 cell/控件中查找用户对象（白名单 key，最多两级）
static id DYYYCFUserInView(UIView *view) {
    if (!view) return nil;
    // 直接持有用户对象
    for (NSString *k in @[@"user", @"userModel", @"targetUser", @"author", @"toUser",
                          @"userInfo", @"authorUser", @"friend", @"friendModel",
                          @"relationUser", @"momentUser", @"storyUser"]) {
        id v = DYYYCFSafeKV(view, k);
        if (v && v != view && DYYYCFUidOf(v)) return v;
    }
    // 作品/动态/故事模型 → 作者/用户
    for (NSString *k in @[@"aweme", @"awemeModel", @"feed", @"feedModel", @"video", @"videoModel",
                          @"moment", @"momentModel", @"story", @"storyModel"]) {
        id v = DYYYCFSafeKV(view, k);
        if (!v || v == view) continue;
        for (NSString *ik in @[@"author", @"user", @"creator", @"owner"]) {
            id inner = DYYYCFSafeKV(v, ik);
            if (inner && inner != v && DYYYCFUidOf(inner)) return inner;
        }
    }
    // 会话模型 → 对端用户
    for (NSString *k in @[@"conversation", @"chat", @"chatModel", @"session", @"dialog"]) {
        id v = DYYYCFSafeKV(view, k);
        if (!v || v == view) continue;
        for (NSString *ik in @[@"toUser", @"user", @"targetUser", @"peerUser", @"otherUser"]) {
            id inner = DYYYCFSafeKV(v, ik);
            if (inner && inner != v && DYYYCFUidOf(inner)) return inner;
        }
    }
    // 评论模型 → 评论者
    for (NSString *k in @[@"comment", @"commentModel", @"reply", @"replyModel"]) {
        id v = DYYYCFSafeKV(view, k);
        if (!v || v == view) continue;
        for (NSString *ik in @[@"user", @"author", @"commentUser"]) {
            id inner = DYYYCFSafeKV(v, ik);
            if (inner && inner != v && DYYYCFUidOf(inner)) return inner;
        }
    }
    return nil;
}

// 隐藏视图（alpha=0 + hidden + 禁用交互 + contentView 隐藏，与 HFBlacklist 一致）
static void DYYYCFHideView(UIView *view) {
    if (!view) return;
    view.alpha = 0.0;
    view.hidden = YES;
    view.userInteractionEnabled = NO;
    UIView *content = DYYYCFSafeKV(view, @"contentView");
    if ([content isKindOfClass:[UIView class]]) content.hidden = YES;
}

// 命中选中好友则隐藏 cell/控件
static BOOL DYYYCFHideIfSelected(UIView *view) {
    if (!DYYYCFHideEnabled()) return NO;
    NSSet *uids = DYYYCFSelectedUids();
    if (uids.count == 0) return NO;
    id user = DYYYCFUserInView(view);
    NSString *uid = DYYYCFUidOf(user);
    if (uid.length > 0 && [uids containsObject:uid]) {
        DYYYCFHideView(view);
        return YES;
    }
    return NO;
}

// ============================================================
// 通用：列表 cell 精确隐藏（覆盖好友推荐卡片/标签、关注/粉丝/朋友列表）
// ============================================================

%hook UICollectionView
- (void)collectionView:(UICollectionView *)collectionView
       willDisplayCell:(UICollectionViewCell *)cell
    forItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    DYYYCFHideIfSelected(cell);
}
%end

%hook UITableView
- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    DYYYCFHideIfSelected(cell);
}
%end

// ============================================================
// 消息入口：私信 Tab 推送横幅与侧边栏（按会话对端用户精确隐藏）
// ============================================================

%hook AWEIMMessageTabOptPushBannerView
- (void)layoutSubviews {
    %orig;
    DYYYCFHideIfSelected(self);
}
%end

%hook AWEIMMessageTabSideBarView
- (void)layoutSubviews {
    %orig;
    DYYYCFHideIfSelected(self);
}
%end

// ============================================================
// 播放页关注提示（"XX 关注了你"等，按对应用户精确隐藏）
// ============================================================

%hook AWEPlayInteractionFollowPromptView
- (void)layoutSubviews {
    %orig;
    DYYYCFHideIfSelected(self);
}
%end

// ============================================================
// 构造
// ============================================================
%ctor {
    // 直接激活所有 hook（内部由 DYYYCFHideEnabled() 开关 + 选中列表控制是否生效）
}
