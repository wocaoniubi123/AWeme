#import "DYYYPickerDelegates.h"
#import "DYYYUtils.h"

@implementation DYYYImagePickerDelegate
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    if (self.completionBlock) {
        self.completionBlock(info);
    }
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}
@end

@implementation DYYYPHPickerDelegate
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (results.count == 0 || !self.completionBlock) {
        return;
    }
    NSItemProvider *itemProvider = results.firstObject.itemProvider;
    NSString *typeIdentifier = @"public.image";
    if ([itemProvider hasItemConformingToTypeIdentifier:@"com.compuserve.gif"]) {
        typeIdentifier = @"com.compuserve.gif";
    }
    [itemProvider loadDataRepresentationForTypeIdentifier:typeIdentifier completionHandler:^(NSData *data, NSError *error) {
        if (data) {
            self.completionBlock(data);
            return;
        }
        [itemProvider loadObjectOfClass:[UIImage class] completionHandler:^(id<NSItemProviderReading> object, NSError *loadError) {
            UIImage *image = (UIImage *)object;
            if (image) {
                self.completionBlock(UIImagePNGRepresentation(image));
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [DYYYUtils showToast:@"读取图片数据失败"];
                });
            }
        }];
    }];
}
@end

@implementation DYYYSpeedColorPickerDelegate
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController {
    if (self.colorChangeBlock) {
        self.colorChangeBlock(viewController.selectedColor);
    }
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    if (self.completionBlock) {
        self.completionBlock(viewController.selectedColor);
    }
}
@end

@implementation DYYYBackupPickerDelegate
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.count > 0 && self.completionBlock) {
        self.completionBlock(urls.firstObject);
    }
    [self cleanupTempFile];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self cleanupTempFile];
}

- (void)cleanupTempFile {
    if (self.tempFilePath && [[NSFileManager defaultManager] fileExistsAtPath:self.tempFilePath]) {
        NSError *error = nil;
        [[NSFileManager defaultManager] removeItemAtPath:self.tempFilePath error:&error];
        if (error) {
            NSLog(@"[DYYY] \u6e05\u7406\u4e34\u65f6\u6587\u4ef6\u5931\u8d25: %@", error.localizedDescription);
        }
    }
}
@end
