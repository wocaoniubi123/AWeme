#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DYYYOptionsSelectionView : NSObject

/**
 * 显示居中的选项选择视图（屏幕中间卡片样式，选择后自动关闭），返回当前选中值。
 * @param preferenceKey 存储选择结果的 NSUserDefaults 键
 * @param defaultSelectedValue 未保存过时的默认选中值（不在 optionsArray 中则不勾选任何项）
 */
+ (NSString *)showCenteredWithPreferenceKey:(NSString *)preferenceKey
                               optionsArray:(NSArray<NSString *> *)optionsArray
                                 headerText:(NSString *)headerText
                          defaultSelectedValue:(nullable NSString *)defaultSelectedValue
                             onPresentingVC:(UIViewController *)presentingVC
                           selectionChanged:(nullable void (^)(NSString *selectedValue))callback;

@end

NS_ASSUME_NONNULL_END
