// Same ImageIO and AVFoundation thumbnail path as Fenn Files.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#include <stdbool.h>
#include <string.h>

static NSData *harness_thumbnail_png(CGImageRef image) {
    if (!image) return nil;
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
    return [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static NSData *harness_image_thumbnail(NSURL *url, NSUInteger size) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(size),
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    NSData *png = harness_thumbnail_png(image);
    if (image) CGImageRelease(image);
    CFRelease(source);
    return png;
}

static NSData *harness_video_thumbnail(NSURL *url, NSUInteger size) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{
        AVURLAssetReferenceRestrictionsKey: @(AVAssetReferenceRestrictionForbidAll),
    }];
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(size, size);
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    __block NSData *png = nil;
    [generator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:kCMTimeZero]]
        completionHandler:^(CMTime __unused requested, CGImageRef image, CMTime __unused actual,
                            AVAssetImageGeneratorResult result, NSError * __unused error) {
            if (result == AVAssetImageGeneratorSucceeded) png = harness_thumbnail_png(image);
            dispatch_semaphore_signal(finished);
        }];
    if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC))) {
        [generator cancelAllCGImageGeneration];
        return nil;
    }
    return png;
}

char *harness_media_thumbnail(const char *path, bool video) {
    @autoreleasepool {
        NSString *name = [NSString stringWithUTF8String:path];
        if (!name) return NULL;
        NSURL *url = [NSURL fileURLWithPath:name];
        const NSUInteger size = 192;
        NSData *png = video ? harness_video_thumbnail(url, size) : harness_image_thumbnail(url, size);
        return png.length ? strdup([png base64EncodedStringWithOptions:0].UTF8String) : NULL;
    }
}
