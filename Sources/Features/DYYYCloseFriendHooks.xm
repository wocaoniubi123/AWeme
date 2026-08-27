//
//  DYYYCloseFriendHooks.xm
//  DYYY - 抖音密友（按好友粒度精确隐藏）Hook 模块
//
//  需求：只隐藏「选择隐藏好友」中选中的好友，不隐藏整个控件。
//  覆盖范围：
//    - 好友推荐：推荐流/搜索中的好友推荐卡片与标签（随 cell 隐藏）
//    - 消息入口：AWEIMMessageTabOptPushBannerView / AWEIMMessageTabSideBarView
//    - 关注/粉丝/朋友列表：个人主页互关/关注/粉丝/朋友列表 cell
//    - 朋友动态/好友圈、消息会话列表、关注 Tab、评论列表、播放页关注提示
//
//  实现：hook UICollectionView/UITableView 的 willDisplayCell，
//        先恢复 cell（处理复用），再从 cell 中提取用户 uid（静态白名单 key +
//        按类缓存的 ivar 遍历兜底），命中选中好友列表则隐藏该 cell。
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

// 从用户对象提取 uid（白名单 key，支持字符串/数字）
static NSString *DYYYCFUidOf(id obj) {
    if (!obj) return nil;
    for (NSString *k in @[@"uid", @"userId", @"userID"]) {
        id v = DYYYCFSafeKV(obj, k);
        if ([v isKindOfClass:[NSString class]] && [v length] > 0) return v;
        if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    }
    return nil;
}

// 按类缓存该类的对象类型 ivar 名（去掉下划线前缀），避免每次遍历
static NSArray<NSString *> *DYYYCFIvarKeysForClass(Class cls) {
    static NSMutableDictionary *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *clsName = NSStringFromClass(cls);
    if (!clsName) return @[];
    NSArray *cached = cache[clsName];
    if (cached) return cached;
    NSMutableArray *keys = [NSMutableArray array];
    unsigned int ivarCount = 0;
    Ivar *ivars = class_copyIvarList(cls, &ivarCount);
    for (unsigned j = 0; j < ivarCount; j++) {
        const char *type = ivar_getTypeEncoding(ivars[j]);
        if (type[0] != '@') continue; // 只关心对象类型
        NSString *key = [NSString stringWithUTF8String:ivar_getName(ivars[j])];
        if ([key hasPrefix:@"_"]) key = [key substringFromIndex:1];
        if (key.length > 0) [keys addObject:key];
    }
    free(ivars);
    cache[clsName] = [keys copy];
    return cache[clsName];
}

// 从对象中提取"作者/对端用户"（作品/动态/会话模型的二级字段）
static id DYYYCFInnerUserOf(id obj) {
    if (!obj) return nil;
    for (NSString *ik in @[@"author", @"user", @"toUser", @"targetUser",
                           @"creator", @"owner", @"peerUser", @"otherUser"]) {
        id inner = DYYYCFSafeKV(obj, ik);
        if (inner && inner != obj && DYYYCFUidOf(inner)) return inner;
    }
    return nil;
}

// 在 cell/控件中查找用户对象：
//   1) 静态白名单 key（快速路径）
//   2) 按类缓存的 ivar 遍历（可靠兜底，覆盖实际字段名）
static id DYYYCFUserInView(UIView *view) {
    if (!view) return nil;
    // 静态白名单 key（常见字段，快速命中）
    for (NSString *k in @[@"user", @"userModel", @"targetUser", @"author", @"toUser",
                          @"userInfo", @"authorUser", @"friend", @"friendModel",
                          @"relationUser", @"momentUser", @"storyUser",
                          @"aweme", @"awemeModel", @"feed", @"feedModel", @"video", @"videoModel",
                          @"moment", @"momentModel", @"story", @"storyModel",
                          @"conversation", @"chat", @"chatModel", @"session", @"dialog",
                          @"comment", @"commentModel", @"reply", @"replyModel"]) {
        id v = DYYYCFSafeKV(view, k);
        if (!v || v == view) continue;
        if (DYYYCFUidOf(v)) return v;
        id inner = DYYYCFInnerUserOf(v);
        if (inner) return inner;
    }
    // ivar 遍历兜底（按类缓存，覆盖未列入白名单的实际字段名）
    for (NSString *k in DYYYCFIvarKeysForClass([view class])) {
        id v = DYYYCFSafeKV(view, k);
        if (!v || v == view) continue;
        if (DYYYCFUidOf(v)) return v;
        id inner = DYYYCFInnerUserOf(v);
        if (inner) return inner;
    }
    return nil;
}

// 隐藏视图（alpha=0 + hidden + 禁用交互 + contentView 隐藏）
static void DYYYCFHideView(UIView *view) {
    if (!view) return;
    view.alpha = 0.0;
    view.hidden = YES;
    view.userInteractionEnabled = NO;
    UIView *content = DYYYCFSafeKV(view, @"contentView");
    if ([content isKindOfClass:[UIView class]]) content.hidden = YES;
}

// 恢复视图（处理 cell 复用，避免误隐藏）
static void DYYYCFRestoreView(UIView *view) {
    if (!view) return;
    view.alpha = 1.0;
    view.hidden = NO;
    view.userInteractionEnabled = YES;
    UIView *content = DYYYCFSafeKV(view, @"contentView");
    if ([content isKindOfClass:[UIView class]]) content.hidden = NO;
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
// 通用：列表 cell 精确隐藏（覆盖好友推荐、关注/粉丝/朋友、朋友动态、会话、关注 Tab、评论）
// ============================================================

%hook UICollectionView
- (void)collectionView:(UICollectionView *)collectionView
       willDisplayCell:(UICollectionViewCell *)cell
    forItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    DYYYCFRestoreView(cell);
    DYYYCFHideIfSelected(cell);
}
%end

%hook UITableView
- (void)tableView:(UITableView *)tableView
  willDisplayCell:(UITableViewCell *)cell
forRowAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    DYYYCFRestoreView(cell);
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
