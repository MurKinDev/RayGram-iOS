#import <RGCallFrameBridge/RGCallFrameBridge.h>

#import <os/lock.h>

static os_unfair_lock rgCallFrameLock = OS_UNFAIR_LOCK_INIT;
static RGCallFrameProcessorBlock rgCallFrameProcessor = nil;

@implementation RGCallFrameBridge

+ (void)setProcessor:(RGCallFrameProcessorBlock _Nullable)processor {
    RGCallFrameProcessorBlock copied = [processor copy];
    os_unfair_lock_lock(&rgCallFrameLock);
    rgCallFrameProcessor = copied;
    os_unfair_lock_unlock(&rgCallFrameLock);
}

+ (BOOL)hasProcessor {
    os_unfair_lock_lock(&rgCallFrameLock);
    BOOL result = rgCallFrameProcessor != nil;
    os_unfair_lock_unlock(&rgCallFrameLock);
    return result;
}

+ (CVPixelBufferRef _Nullable)copyProcessedPixelBuffer:(CVPixelBufferRef)pixelBuffer isFrontCamera:(BOOL)isFrontCamera rotation:(int)rotation {
    os_unfair_lock_lock(&rgCallFrameLock);
    RGCallFrameProcessorBlock processor = rgCallFrameProcessor;
    os_unfair_lock_unlock(&rgCallFrameLock);
    if (processor == nil) {
        return NULL;
    }
    CVPixelBufferRef result = processor(pixelBuffer, isFrontCamera, rotation);
    if (result == NULL) {
        return NULL;
    }
    if (CVPixelBufferGetWidth(result) != CVPixelBufferGetWidth(pixelBuffer) || CVPixelBufferGetHeight(result) != CVPixelBufferGetHeight(pixelBuffer) || CVPixelBufferGetPixelFormatType(result) != CVPixelBufferGetPixelFormatType(pixelBuffer)) {
        CVPixelBufferRelease(result);
        return NULL;
    }
    return result;
}

@end
