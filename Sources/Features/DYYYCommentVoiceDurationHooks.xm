#import <UIKit/UIKit.h>

// 评论区语音秒数：hook 录音器 currentTime，在时长源头伪造。
// 录音过程与结束生成语音消息都读该 getter，消息携带的 duration 即为配置值，
// 因此自己与对方（无需任何插件）看到的是同一秒数。留空则透传真实时长。
%group DYYYCommentVoiceDurationGroup

%hook AWECommentAudioRecorder

- (NSTimeInterval)currentTime {
    NSInteger configuredSeconds = [NSUserDefaults.standardUserDefaults integerForKey:@"DYYYCommentVoiceDuration"];
    if (configuredSeconds > 0) {
        return (NSTimeInterval)configuredSeconds;
    }
    return %orig;
}

%end

%end

%ctor {
    %init(DYYYCommentVoiceDurationGroup);
}
