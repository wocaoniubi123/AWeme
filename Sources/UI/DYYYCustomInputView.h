#import <UIKit/UIKit.h>
#import "DYYYManager.h"

// 自定义文本输入视图
@interface DYYYCustomInputView : UIView <UITextFieldDelegate, UITextViewDelegate>
@property(nonatomic, strong) UIVisualEffectView *blurView;
@property(nonatomic, strong) UIView *contentView;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UITextField *inputTextField;
@property(nonatomic, strong) UITextView *inputTextView;  // 多行模式编辑框（续火花消息内容）
@property(nonatomic, strong) UIButton *confirmButton;
@property(nonatomic, strong) UIButton *cancelButton;
@property(nonatomic, copy) void (^onConfirm)(NSString *text);
@property(nonatomic, copy) void (^onCancel)(void);
@property(nonatomic, assign) CGRect originalFrame;
@property(nonatomic, copy) NSString *defaultText;
@property(nonatomic, copy) NSString *placeholderText;
@property(nonatomic, assign) BOOL multiline;  // YES=多行编辑框模式（标题靠左、关闭/保存按钮）
@property(nonatomic, copy) NSString *confirmTitle;  // 确认按钮文案（默认"确定"）
@property(nonatomic, copy) NSString *cancelTitle;   // 取消按钮文案（默认"取消"）

- (instancetype)initWithTitle:(NSString *)title defaultText:(NSString *)defaultText;
- (instancetype)initWithTitle:(NSString *)title defaultText:(NSString *)defaultText placeholder:(NSString *)placeholder;
- (instancetype)initWithTitle:(NSString *)title;
- (instancetype)initWithTitle:(NSString *)title defaultText:(NSString *)defaultText placeholder:(NSString *)placeholder multiline:(BOOL)multiline;
- (void)show;
- (void)dismiss;
@end
