#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "voxscreen_bridge.h"
#include "voxscreen_internal.h"

#define VS_MAX_AUDIO_FRAMES 32768

// =========================================================================
// Audio PCM Extraction & Packaging Helpers
// =========================================================================

static CMAudioFormatDescriptionRef vs_create_canonical_audio_format(void) {
    AudioStreamBasicDescription asbd;
    memset(&asbd, 0, sizeof(asbd));
    asbd.mSampleRate = (Float64)VS_CANONICAL_SAMPLE_RATE;
    asbd.mFormatID = kAudioFormatLinearPCM;
    asbd.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    asbd.mFramesPerPacket = 1;
    asbd.mChannelsPerFrame = VS_CANONICAL_CHANNELS;
    asbd.mBitsPerChannel = 32;
    asbd.mBytesPerFrame = sizeof(float) * VS_CANONICAL_CHANNELS;
    asbd.mBytesPerPacket = asbd.mBytesPerFrame;

    CMAudioFormatDescriptionRef desc = NULL;
    OSStatus status = CMAudioFormatDescriptionCreate(
        kCFAllocatorDefault, &asbd, 0, NULL, 0, NULL, NULL, &desc
    );
    if (status != noErr) {
        return NULL;
    }
    return desc;
}

/// Converts any CoreAudio Linear PCM CMSampleBuffer (float32/int16/int32, mono/stereo/multi,
/// interleaved/non-interleaved) into interleaved stereo float32 frames.
static bool vs_extract_stereo_f32(
    CMSampleBufferRef sb,
    float *out_stereo,
    uint32_t cap_frames,
    uint32_t *out_frames,
    uint32_t *out_sample_rate
) {
    *out_frames = 0;
    *out_sample_rate = VS_CANONICAL_SAMPLE_RATE;

    if (!sb || !CMSampleBufferDataIsReady(sb)) {
        return false;
    }

    CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(sb);
    if (!fmt) {
        return false;
    }
    const AudioStreamBasicDescription *asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt);
    if (!asbd || asbd->mFormatID != kAudioFormatLinearPCM) {
        return false;
    }

    CMItemCount numSamples = CMSampleBufferGetNumSamples(sb);
    if (numSamples <= 0) {
        return false;
    }

    uint32_t frames = (uint32_t)numSamples;
    if (frames > cap_frames) {
        frames = cap_frames;
    }
    *out_sample_rate = (uint32_t)llround(asbd->mSampleRate > 0 ? asbd->mSampleRate : VS_CANONICAL_SAMPLE_RATE);

    size_t ablSizeNeeded = 0;
    OSStatus st = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
        sb, &ablSizeNeeded, NULL, 0, NULL, NULL, 0, NULL
    );
    if (st != noErr || ablSizeNeeded == 0) {
        return false;
    }

    uint8_t stackAblBuf[512];
    AudioBufferList *abl = NULL;
    bool ablOnHeap = false;
    if (ablSizeNeeded <= sizeof(stackAblBuf)) {
        abl = (AudioBufferList *)stackAblBuf;
    } else {
        abl = (AudioBufferList *)malloc(ablSizeNeeded);
        if (!abl) {
            return false;
        }
        ablOnHeap = true;
    }

    CMBlockBufferRef blockBuf = NULL;
    st = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
        sb,
        NULL,
        abl,
        ablSizeNeeded,
        kCFAllocatorDefault,
        kCFAllocatorDefault,
        kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
        &blockBuf
    );
    if (st != noErr || abl->mNumberBuffers == 0) {
        if (ablOnHeap) free(abl);
        if (blockBuf) CFRelease(blockBuf);
        return false;
    }

    bool isFloat = (asbd->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    bool isSignedInt = (asbd->mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0;
    bool isNonInterleaved = (asbd->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    uint32_t channels = asbd->mChannelsPerFrame > 0 ? asbd->mChannelsPerFrame : 1;
    uint32_t bits = asbd->mBitsPerChannel;

    if (isFloat && bits == 32) {
        if (isNonInterleaved) {
            const float *ch0 = (const float *)abl->mBuffers[0].mData;
            uint32_t avail0 = ch0 ? (uint32_t)(abl->mBuffers[0].mDataByteSize / sizeof(float)) : 0;
            if (frames > avail0) frames = avail0;
            bool hasCh1 = (abl->mNumberBuffers > 1 && abl->mBuffers[1].mData != NULL);
            const float *ch1 = hasCh1 ? (const float *)abl->mBuffers[1].mData : ch0;
            uint32_t avail1 = ch1 ? (uint32_t)(abl->mBuffers[hasCh1 ? 1 : 0].mDataByteSize / sizeof(float)) : 0;
            if (frames > avail1) frames = avail1;

            for (uint32_t i = 0; i < frames; i++) {
                out_stereo[i * 2] = ch0[i];
                out_stereo[i * 2 + 1] = ch1[i];
            }
        } else {
            const float *src = (const float *)abl->mBuffers[0].mData;
            uint32_t avail = src ? (uint32_t)(abl->mBuffers[0].mDataByteSize / (sizeof(float) * channels)) : 0;
            if (frames > avail) frames = avail;
            for (uint32_t i = 0; i < frames; i++) {
                float l = src[i * channels];
                float r = (channels > 1) ? src[i * channels + 1] : l;
                out_stereo[i * 2] = l;
                out_stereo[i * 2 + 1] = r;
            }
        }
    } else if (isSignedInt && bits == 16) {
        const float scale = 1.0f / 32768.0f;
        if (isNonInterleaved) {
            const int16_t *ch0 = (const int16_t *)abl->mBuffers[0].mData;
            uint32_t avail0 = ch0 ? (uint32_t)(abl->mBuffers[0].mDataByteSize / sizeof(int16_t)) : 0;
            if (frames > avail0) frames = avail0;
            bool hasCh1 = (abl->mNumberBuffers > 1 && abl->mBuffers[1].mData != NULL);
            const int16_t *ch1 = hasCh1 ? (const int16_t *)abl->mBuffers[1].mData : ch0;
            uint32_t avail1 = ch1 ? (uint32_t)(abl->mBuffers[hasCh1 ? 1 : 0].mDataByteSize / sizeof(int16_t)) : 0;
            if (frames > avail1) frames = avail1;
            for (uint32_t i = 0; i < frames; i++) {
                out_stereo[i * 2] = (float)ch0[i] * scale;
                out_stereo[i * 2 + 1] = (float)ch1[i] * scale;
            }
        } else {
            const int16_t *src = (const int16_t *)abl->mBuffers[0].mData;
            uint32_t avail = src ? (uint32_t)(abl->mBuffers[0].mDataByteSize / (sizeof(int16_t) * channels)) : 0;
            if (frames > avail) frames = avail;
            for (uint32_t i = 0; i < frames; i++) {
                float l = (float)src[i * channels] * scale;
                float r = (channels > 1) ? ((float)src[i * channels + 1] * scale) : l;
                out_stereo[i * 2] = l;
                out_stereo[i * 2 + 1] = r;
            }
        }
    } else if (isSignedInt && bits == 32) {
        const float scale = 1.0f / 2147483648.0f;
        if (isNonInterleaved) {
            const int32_t *ch0 = (const int32_t *)abl->mBuffers[0].mData;
            uint32_t avail0 = ch0 ? (uint32_t)(abl->mBuffers[0].mDataByteSize / sizeof(int32_t)) : 0;
            if (frames > avail0) frames = avail0;
            bool hasCh1 = (abl->mNumberBuffers > 1 && abl->mBuffers[1].mData != NULL);
            const int32_t *ch1 = hasCh1 ? (const int32_t *)abl->mBuffers[1].mData : ch0;
            uint32_t avail1 = ch1 ? (uint32_t)(abl->mBuffers[hasCh1 ? 1 : 0].mDataByteSize / sizeof(int32_t)) : 0;
            if (frames > avail1) frames = avail1;
            for (uint32_t i = 0; i < frames; i++) {
                out_stereo[i * 2] = (float)ch0[i] * scale;
                out_stereo[i * 2 + 1] = (float)ch1[i] * scale;
            }
        } else {
            const int32_t *src = (const int32_t *)abl->mBuffers[0].mData;
            uint32_t avail = src ? (uint32_t)(abl->mBuffers[0].mDataByteSize / (sizeof(int32_t) * channels)) : 0;
            if (frames > avail) frames = avail;
            for (uint32_t i = 0; i < frames; i++) {
                float l = (float)src[i * channels] * scale;
                float r = (channels > 1) ? ((float)src[i * channels + 1] * scale) : l;
                out_stereo[i * 2] = l;
                out_stereo[i * 2 + 1] = r;
            }
        }
    } else {
        frames = 0;
    }

    *out_frames = frames;
    if (ablOnHeap) free(abl);
    if (blockBuf) CFRelease(blockBuf);
    return frames > 0;
}

static CMSampleBufferRef vs_create_pcm_sample_buffer(
    const float *interleaved_stereo_48k,
    uint32_t frame_count,
    CMTime pts,
    CMAudioFormatDescriptionRef fmt_desc
) {
    if (!interleaved_stereo_48k || frame_count == 0 || !fmt_desc) {
        return NULL;
    }
    size_t dataBytes = (size_t)frame_count * VS_CANONICAL_CHANNELS * sizeof(float);
    CMBlockBufferRef blockBuf = NULL;
    OSStatus st = CMBlockBufferCreateWithMemoryBlock(
        kCFAllocatorDefault,
        NULL,
        dataBytes,
        kCFAllocatorDefault,
        NULL,
        0,
        dataBytes,
        0,
        &blockBuf
    );
    if (st != noErr || !blockBuf) {
        return NULL;
    }
    st = CMBlockBufferReplaceDataBytes(interleaved_stereo_48k, blockBuf, 0, dataBytes);
    if (st != noErr) {
        CFRelease(blockBuf);
        return NULL;
    }

    CMSampleBufferRef sampleBuf = NULL;
    st = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        kCFAllocatorDefault,
        blockBuf,
        fmt_desc,
        (CMItemCount)frame_count,
        pts,
        NULL,
        &sampleBuf
    );
    CFRelease(blockBuf);
    if (st != noErr) {
        return NULL;
    }
    return sampleBuf;
}

static CMSampleBufferRef vs_retime_video_sample_buffer(CMSampleBufferRef sb, CMTime newPTS) {
    CMItemCount count = 0;
    CMSampleBufferGetSampleTimingInfoArray(sb, 0, NULL, &count);
    if (count <= 0) {
        return NULL;
    }
    CMSampleTimingInfo *timings = (CMSampleTimingInfo *)malloc(sizeof(CMSampleTimingInfo) * (size_t)count);
    if (!timings) {
        return NULL;
    }
    OSStatus st = CMSampleBufferGetSampleTimingInfoArray(sb, count, timings, &count);
    if (st != noErr) {
        free(timings);
        return NULL;
    }
    CMTime origPTS = CMSampleBufferGetPresentationTimeStamp(sb);
    CMTime delta = CMTimeSubtract(origPTS, newPTS);
    for (CMItemCount i = 0; i < count; i++) {
        timings[i].presentationTimeStamp = CMTimeSubtract(timings[i].presentationTimeStamp, delta);
        if (CMTIME_IS_VALID(timings[i].decodeTimeStamp)) {
            timings[i].decodeTimeStamp = CMTimeSubtract(timings[i].decodeTimeStamp, delta);
        }
    }
    CMSampleBufferRef outSB = NULL;
    st = CMSampleBufferCreateCopyWithNewTiming(kCFAllocatorDefault, sb, count, timings, &outSB);
    free(timings);
    if (st != noErr) {
        return NULL;
    }
    return outSB;
}

static void vs_copy_nsstring(NSString *str, char *dst, size_t dstLen) {
    if (!dst || dstLen == 0) return;
    dst[0] = '\0';
    if (!str) return;
    const char *utf8 = [str UTF8String];
    if (!utf8) return;
    strncpy(dst, utf8, dstLen - 1);
    dst[dstLen - 1] = '\0';
}

// =========================================================================
// Idle Microphone Preview Monitor (feeds live mic meter before recording)
// =========================================================================

@interface VsMicMonitor : NSObject <AVCaptureAudioDataOutputSampleBufferDelegate>
@property (nonatomic, strong) AVCaptureSession *session;
@property (nonatomic, strong) dispatch_queue_t audioQueue;
@property (nonatomic, copy) NSString *currentDeviceId;
@end

@implementation VsMicMonitor {
    float _scratchIn[VS_MAX_AUDIO_FRAMES * 2];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _audioQueue = dispatch_queue_create("com.voxscreen.micmonitor", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)setEnabled:(BOOL)enabled deviceId:(NSString *)deviceId {
    NSString *targetId = deviceId ?: @"";
    dispatch_async(self.audioQueue, ^{
        if (!enabled) {
            [self stopLocked];
            return;
        }
        AVAuthorizationStatus auth = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (auth != AVAuthorizationStatusAuthorized) {
            [self stopLocked];
            return;
        }
        if (self.session && self.session.isRunning && [self.currentDeviceId isEqualToString:targetId]) {
            return;
        }
        [self stopLocked];

        AVCaptureDevice *device = nil;
        if (targetId.length > 0) {
            device = [AVCaptureDevice deviceWithUniqueID:targetId];
        }
        if (!device) {
            device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
        }
        if (!device) {
            return;
        }

        NSError *err = nil;
        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&err];
        if (!input || err) {
            return;
        }

        AVCaptureSession *session = [[AVCaptureSession alloc] init];
        AVCaptureAudioDataOutput *output = [[AVCaptureAudioDataOutput alloc] init];
        [output setSampleBufferDelegate:self queue:self.audioQueue];

        [session beginConfiguration];
        if ([session canAddInput:input]) {
            [session addInput:input];
        }
        if ([session canAddOutput:output]) {
            [session addOutput:output];
        }
        [session commitConfiguration];
        [session startRunning];

        self.session = session;
        self.currentDeviceId = targetId;
    });
}

- (void)stopLocked {
    if (self.session) {
        if (self.session.isRunning) {
            [self.session stopRunning];
        }
        self.session = nil;
        self.currentDeviceId = nil;
    }
}

- (void)captureOutput:(AVCaptureOutput *)output
didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
       fromConnection:(AVCaptureConnection *)connection {
    uint32_t frames = 0;
    uint32_t rate = VS_CANONICAL_SAMPLE_RATE;
    if (!vs_extract_stereo_f32(sampleBuffer, _scratchIn, VS_MAX_AUDIO_FRAMES, &frames, &rate)) {
        return;
    }
    uint32_t normFrames = 0;
    uint32_t mixedFrames = 0;
    int64_t mixedPts = 0;
    vs_rust_process_audio(
        VS_STREAM_MICROPHONE,
        _scratchIn,
        frames,
        rate,
        0,
        false,
        NULL,
        0,
        &normFrames,
        NULL,
        0,
        &mixedFrames,
        &mixedPts
    );
}

@end

// =========================================================================
// Main ScreenCaptureKit + AVAssetWriter Capture Engine
// =========================================================================

@interface VsCaptureEngine : NSObject <SCStreamOutput, SCStreamDelegate>
@property (nonatomic, strong) SCStream *stream;
@property (nonatomic, strong) AVAssetWriter *writer;
@property (nonatomic, strong) AVAssetWriterInput *videoInput;
@property (nonatomic, strong) AVAssetWriterInput *mixedAudioInput;
@property (nonatomic, strong) AVAssetWriterInput *sysAudioInput;
@property (nonatomic, strong) AVAssetWriterInput *micAudioInput;
@property (nonatomic, strong) dispatch_queue_t writerQueue;
@property (nonatomic, copy) NSString *outputPath;
@property (nonatomic, assign) VsStartConfig config;
@property (nonatomic, assign) BOOL starting;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) BOOL stopping;
@property (nonatomic, assign) BOOL sessionStarted;
@property (nonatomic, assign) BOOL paused;
@property (nonatomic, assign) BOOL resumePending;
@property (nonatomic, assign) CMTime sessionStartPTS;
@property (nonatomic, assign) CMTime totalPausedDuration;
@property (nonatomic, assign) CMTime pauseAnchorPTS;
@property (nonatomic, assign) CMTime lastRawPTS;
@property (nonatomic, assign) CMTime lastVideoPTS;
@property (nonatomic, assign) CMTime lastMixedAudioPTS;
@property (nonatomic, assign) CMTime lastSysAudioPTS;
@property (nonatomic, assign) CMTime lastMicAudioPTS;
@end

@implementation VsCaptureEngine {
    CMAudioFormatDescriptionRef _canonicalAudioFmt;
    float _scratchIn[VS_MAX_AUDIO_FRAMES * 2];
    float _scratchNorm[VS_MAX_AUDIO_FRAMES * 2];
    float _scratchMixed[VS_MAX_AUDIO_FRAMES * 2];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _writerQueue = dispatch_queue_create("com.voxscreen.writer", DISPATCH_QUEUE_SERIAL);
        _canonicalAudioFmt = vs_create_canonical_audio_format();
    }
    return self;
}

- (void)dealloc {
    if (_canonicalAudioFmt) {
        CFRelease(_canonicalAudioFmt);
        _canonicalAudioFmt = NULL;
    }
}

- (BOOL)startWithConfig:(VsStartConfig)cfg errorOut:(NSString **)errorOut {
    __block BOOL alreadyActive = NO;
    dispatch_sync(self.writerQueue, ^{
        alreadyActive = self.starting || self.active || self.stopping;
        if (!alreadyActive) {
            self.starting = YES;
            self.config = cfg;
            self.outputPath = [NSString stringWithUTF8String:cfg.output_path];
        }
    });
    if (alreadyActive) {
        if (errorOut) *errorOut = @"A recording is already in progress.";
        return NO;
    }

    [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                               onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent *content, NSError *error) {
        if (error || !content) {
            NSString *msg;
            if (error && error.code == -3801) {
                msg = @"Screen Recording needs refresh: remove (-) & re-add VoxScreen in System Settings, then reopen.";
            } else {
                msg = error ? error.localizedDescription : @"Could not query screen content.";
            }
            dispatch_async(self.writerQueue, ^{
                self.starting = NO;
                vs_rust_on_capture_stopped(false, "", [msg UTF8String]);
            });
            return;
        }
        dispatch_async(self.writerQueue, ^{
            [self beginStreamWithShareableContent:content];
        });
    }];

    return YES;
}

- (void)beginStreamWithShareableContent:(SCShareableContent *)content {
    if (!self.starting || self.stopping) {
        return;
    }

    VsStartConfig cfg = self.config;
    SCContentFilter *filter = nil;
    NSInteger pixelWidth = 1920;
    NSInteger pixelHeight = 1080;

    if (cfg.source_kind == VS_SOURCE_WINDOW && cfg.source_id != 0) {
        SCWindow *targetWindow = nil;
        for (SCWindow *w in content.windows) {
            if (w.windowID == cfg.source_id) {
                targetWindow = w;
                break;
            }
        }
        if (!targetWindow) {
            self.starting = NO;
            vs_rust_on_capture_stopped(false, "", "Selected window is no longer available.");
            return;
        }
        filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:targetWindow];
        CGFloat scale = 2.0;
        if (@available(macOS 14.0, *)) {
            SCShareableContentInfo *info = [SCShareableContent infoForFilter:filter];
            if (info && info.pointPixelScale > 0) {
                scale = info.pointPixelScale;
            }
        }
        pixelWidth = (NSInteger)llround(targetWindow.frame.size.width * scale);
        pixelHeight = (NSInteger)llround(targetWindow.frame.size.height * scale);
    } else {
        SCDisplay *targetDisplay = nil;
        for (SCDisplay *d in content.displays) {
            if (cfg.source_id == 0 || d.displayID == cfg.source_id) {
                targetDisplay = d;
                break;
            }
        }
        if (!targetDisplay) {
            targetDisplay = content.displays.firstObject;
        }
        if (!targetDisplay) {
            self.starting = NO;
            vs_rust_on_capture_stopped(false, "", "No display available to capture.");
            return;
        }

        // Exclude VoxScreen's own HUD windows from the captured display
        pid_t myPid = [[NSProcessInfo processInfo] processIdentifier];
        NSMutableArray<SCWindow *> *excluded = [NSMutableArray array];
        for (SCWindow *w in content.windows) {
            if (w.owningApplication && w.owningApplication.processID == myPid) {
                [excluded addObject:w];
            }
        }

        filter = [[SCContentFilter alloc] initWithDisplay:targetDisplay excludingWindows:excluded];

        // Thread-safe hardware pixel scale via CoreGraphics (avoids calling AppKit NSScreen off main thread)
        CGFloat scale = 2.0;
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(targetDisplay.displayID);
        if (mode) {
            size_t modeW = CGDisplayModeGetWidth(mode);
            size_t modePixelW = CGDisplayModeGetPixelWidth(mode);
            if (modeW > 0 && modePixelW > 0) {
                scale = (CGFloat)modePixelW / (CGFloat)modeW;
            }
            CGDisplayModeRelease(mode);
        }
        pixelWidth = (NSInteger)llround((double)targetDisplay.width * scale);
        pixelHeight = (NSInteger)llround((double)targetDisplay.height * scale);
    }

    // Clamp to sensible Retina/4K bounds and ensure even dimensions for H.264
    if (pixelWidth > 3840) {
        double ratio = 3840.0 / (double)pixelWidth;
        pixelWidth = 3840;
        pixelHeight = (NSInteger)llround((double)pixelHeight * ratio);
    }
    if (pixelHeight > 2160) {
        double ratio = 2160.0 / (double)pixelHeight;
        pixelHeight = 2160;
        pixelWidth = (NSInteger)llround((double)pixelWidth * ratio);
    }
    pixelWidth = MAX(64, pixelWidth & ~1);
    pixelHeight = MAX(64, pixelHeight & ~1);

    // Prepare output file
    NSURL *outURL = [NSURL fileURLWithPath:self.outputPath];
    [[NSFileManager defaultManager] removeItemAtURL:outURL error:nil];

    AVFileType fileType = (cfg.audio_mode == VS_AUDIO_MODE_SEPARATE)
        ? AVFileTypeQuickTimeMovie
        : AVFileTypeMPEG4;

    NSError *writerErr = nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:outURL fileType:fileType error:&writerErr];
    if (!writer || writerErr) {
        self.starting = NO;
        NSString *msg = writerErr ? writerErr.localizedDescription : @"Failed to create AVAssetWriter.";
        vs_rust_on_capture_stopped(false, "", [msg UTF8String]);
        return;
    }

    // Video input (Hardware H.264)
    uint32_t fps = (cfg.fps == 30) ? 30 : 60;
    double pixelsPerSec = (double)pixelWidth * (double)pixelHeight * (double)fps;
    NSInteger bitrate = (NSInteger)fmin(fmax(pixelsPerSec * 0.08, 4500000.0), 22000000.0);

    NSDictionary *videoSettings = @{
        AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(pixelWidth),
        AVVideoHeightKey: @(pixelHeight),
        AVVideoCompressionPropertiesKey: @{
            AVVideoAverageBitRateKey: @(bitrate),
            AVVideoMaxKeyFrameIntervalKey: @(fps * 2),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoExpectedSourceFrameRateKey: @(fps),
        }
    };

    AVAssetWriterInput *videoInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                        outputSettings:videoSettings];
    videoInput.expectsMediaDataInRealTime = YES;
    if (![writer canAddInput:videoInput]) {
        self.starting = NO;
        vs_rust_on_capture_stopped(false, "", "Cannot add video encoder input to AVAssetWriter.");
        return;
    }
    [writer addInput:videoInput];

    // Audio inputs
    AVAssetWriterInput *mixedInput = nil;
    AVAssetWriterInput *sysInput = nil;
    AVAssetWriterInput *micInput = nil;

    BOOL anyAudio = cfg.capture_system_audio || cfg.capture_microphone;
    if (anyAudio) {
        if (cfg.audio_mode == VS_AUDIO_MODE_MIXED) {
            NSDictionary *audioSettings = @{
                AVFormatIDKey: @(kAudioFormatMPEG4AAC),
                AVSampleRateKey: @(VS_CANONICAL_SAMPLE_RATE),
                AVNumberOfChannelsKey: @(VS_CANONICAL_CHANNELS),
                AVEncoderBitRateKey: @(192000),
            };
            mixedInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                            outputSettings:audioSettings];
            mixedInput.expectsMediaDataInRealTime = YES;
            if ([writer canAddInput:mixedInput]) {
                [writer addInput:mixedInput];
            }
        } else {
            if (cfg.capture_system_audio) {
                NSDictionary *sysSettings = @{
                    AVFormatIDKey: @(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: @(VS_CANONICAL_SAMPLE_RATE),
                    AVNumberOfChannelsKey: @(VS_CANONICAL_CHANNELS),
                    AVEncoderBitRateKey: @(192000),
                };
                sysInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                              outputSettings:sysSettings];
                sysInput.expectsMediaDataInRealTime = YES;
                AVMutableMetadataItem *titleItem = [AVMutableMetadataItem metadataItem];
                titleItem.keySpace = AVMetadataKeySpaceQuickTimeUserData;
                titleItem.key = AVMetadataQuickTimeUserDataKeyTrackName;
                titleItem.value = @"System Audio";
                sysInput.metadata = @[titleItem];
                if ([writer canAddInput:sysInput]) {
                    [writer addInput:sysInput];
                }
            }
            if (cfg.capture_microphone) {
                NSDictionary *micSettings = @{
                    AVFormatIDKey: @(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: @(VS_CANONICAL_SAMPLE_RATE),
                    AVNumberOfChannelsKey: @(VS_CANONICAL_CHANNELS),
                    AVEncoderBitRateKey: @(128000),
                };
                micInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                              outputSettings:micSettings];
                micInput.expectsMediaDataInRealTime = YES;
                AVMutableMetadataItem *titleItem = [AVMutableMetadataItem metadataItem];
                titleItem.keySpace = AVMetadataKeySpaceQuickTimeUserData;
                titleItem.key = AVMetadataQuickTimeUserDataKeyTrackName;
                titleItem.value = @"Microphone";
                micInput.metadata = @[titleItem];
                if ([writer canAddInput:micInput]) {
                    [writer addInput:micInput];
                }
            }
        }
    }

    if (![writer startWriting]) {
        self.starting = NO;
        NSString *msg = writer.error ? writer.error.localizedDescription : @"AVAssetWriter failed to start writing.";
        vs_rust_on_capture_stopped(false, "", [msg UTF8String]);
        return;
    }

    // Configure SCStream
    SCStreamConfiguration *scCfg = [[SCStreamConfiguration alloc] init];
    scCfg.width = pixelWidth;
    scCfg.height = pixelHeight;
    scCfg.minimumFrameInterval = CMTimeMake(1, (int32_t)fps);
    scCfg.pixelFormat = kCVPixelFormatType_32BGRA;
    scCfg.showsCursor = YES;
    scCfg.queueDepth = 6;
    scCfg.capturesAudio = cfg.capture_system_audio ? YES : NO;
    scCfg.excludesCurrentProcessAudio = YES;
    scCfg.sampleRate = VS_CANONICAL_SAMPLE_RATE;
    scCfg.channelCount = VS_CANONICAL_CHANNELS;

    if (@available(macOS 15.0, *)) {
        scCfg.captureMicrophone = cfg.capture_microphone ? YES : NO;
        if (cfg.capture_microphone && cfg.mic_device_id[0] != '\0') {
            scCfg.microphoneCaptureDeviceID = [NSString stringWithUTF8String:cfg.mic_device_id];
        }
    }

    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:scCfg delegate:self];
    NSError *addErr = nil;
    [stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:self.writerQueue error:&addErr];
    if (addErr) {
        self.starting = NO;
        [writer cancelWriting];
        vs_rust_on_capture_stopped(false, "", [addErr.localizedDescription UTF8String]);
        return;
    }
    if (cfg.capture_system_audio) {
        [stream addStreamOutput:self type:SCStreamOutputTypeAudio sampleHandlerQueue:self.writerQueue error:&addErr];
        if (addErr) {
            self.starting = NO;
            [writer cancelWriting];
            vs_rust_on_capture_stopped(false, "", [addErr.localizedDescription UTF8String]);
            return;
        }
    }
    if (cfg.capture_microphone) {
        if (@available(macOS 15.0, *)) {
            [stream addStreamOutput:self type:SCStreamOutputTypeMicrophone sampleHandlerQueue:self.writerQueue error:&addErr];
            if (addErr) {
                self.starting = NO;
                [writer cancelWriting];
                vs_rust_on_capture_stopped(false, "", [addErr.localizedDescription UTF8String]);
                return;
            }
        }
    }

    // Reset session timing state
    self.writer = writer;
    self.videoInput = videoInput;
    self.mixedAudioInput = mixedInput;
    self.sysAudioInput = sysInput;
    self.micAudioInput = micInput;
    self.stream = stream;
    self.starting = NO;
    self.active = YES;
    self.stopping = NO;
    self.sessionStarted = NO;
    self.paused = NO;
    self.resumePending = NO;
    self.sessionStartPTS = kCMTimeInvalid;
    self.totalPausedDuration = kCMTimeZero;
    self.pauseAnchorPTS = kCMTimeInvalid;
    self.lastRawPTS = kCMTimeInvalid;
    self.lastVideoPTS = kCMTimeInvalid;
    self.lastMixedAudioPTS = kCMTimeInvalid;
    self.lastSysAudioPTS = kCMTimeInvalid;
    self.lastMicAudioPTS = kCMTimeInvalid;

    [stream startCaptureWithCompletionHandler:^(NSError *startErr) {
        if (startErr) {
            dispatch_async(self.writerQueue, ^{
                [self.writer cancelWriting];
                [self resetStateLocked];
                vs_rust_on_capture_stopped(false, "", [startErr.localizedDescription UTF8String]);
            });
            return;
        }
        vs_rust_on_capture_started();
    }];
}

- (void)flushMixerLocked {
    if (self.config.audio_mode != VS_AUDIO_MODE_MIXED || !self.mixedAudioInput || !self.sessionStarted) {
        return;
    }
    for (int iter = 0; iter < 64; iter++) {
        uint32_t flushedFrames = 0;
        int64_t flushedPtsUs = 0;
        vs_rust_flush_mixer(_scratchMixed, VS_MAX_AUDIO_FRAMES, &flushedFrames, &flushedPtsUs);
        if (flushedFrames == 0) {
            break;
        }
        if (self.mixedAudioInput.readyForMoreMediaData) {
            CMTime pts = CMTimeMake(flushedPtsUs, 1000000);
            if (CMTIME_IS_VALID(self.lastMixedAudioPTS) && CMTimeCompare(pts, self.lastMixedAudioPTS) <= 0) {
                pts = CMTimeAdd(self.lastMixedAudioPTS, CMTimeMake(1, VS_CANONICAL_SAMPLE_RATE));
            }
            CMSampleBufferRef sb = vs_create_pcm_sample_buffer(_scratchMixed, flushedFrames, pts, _canonicalAudioFmt);
            if (sb) {
                if ([self.mixedAudioInput appendSampleBuffer:sb]) {
                    self.lastMixedAudioPTS = pts;
                }
                CFRelease(sb);
            }
        }
    }
}

- (void)setPaused:(BOOL)paused {
    dispatch_async(self.writerQueue, ^{
        if (!self.active || self.stopping) return;
        if (paused && !self->_paused) {
            // Flush any buffered pre-pause mixed audio before pausing so resume starts cleanly
            [self flushMixerLocked];
            self->_paused = YES;
            self.resumePending = NO;
            self.pauseAnchorPTS = CMTIME_IS_VALID(self.lastRawPTS) ? self.lastRawPTS : kCMTimeInvalid;
        } else if (!paused && self->_paused) {
            self->_paused = NO;
            self.resumePending = YES;
        }
    });
}

- (void)stopRecording {
    dispatch_async(self.writerQueue, ^{
        if (self.starting && !self.active) {
            self.starting = NO;
            self.stopping = NO;
            vs_rust_on_capture_stopped(false, "", "Recording cancelled.");
            return;
        }
        if (!self.active || self.stopping) {
            return;
        }
        self.stopping = YES;
        self.active = NO;

        SCStream *streamToStop = self.stream;
        self.stream = nil;

        if (streamToStop) {
            [streamToStop stopCaptureWithCompletionHandler:^(NSError *stopErr) {
                dispatch_async(self.writerQueue, ^{
                    [self finalizeWriterLocked];
                });
            }];
        } else {
            [self finalizeWriterLocked];
        }
    });
}

- (void)finalizeWriterLocked {
    AVAssetWriter *writer = self.writer;
    NSString *outPath = self.outputPath ?: @"";

    if (!writer) {
        [self resetStateLocked];
        vs_rust_on_capture_stopped(false, "", "Writer was not initialized.");
        return;
    }

    if (!self.sessionStarted) {
        [writer cancelWriting];
        [self resetStateLocked];
        vs_rust_on_capture_stopped(false, "", "No video frames were captured.");
        return;
    }

    // Flush any remaining mixed audio samples from Rust mixer before closing tracks
    [self flushMixerLocked];

    [self.videoInput markAsFinished];
    [self.mixedAudioInput markAsFinished];
    [self.sysAudioInput markAsFinished];
    [self.micAudioInput markAsFinished];

    [writer finishWritingWithCompletionHandler:^{
        BOOL ok = (writer.status == AVAssetWriterStatusCompleted);
        NSString *errMsg = writer.error ? writer.error.localizedDescription : @"";
        dispatch_async(self.writerQueue, ^{
            [self resetStateLocked];
            vs_rust_on_capture_stopped(ok, [outPath UTF8String], [errMsg UTF8String]);
        });
    }];
}

- (void)resetStateLocked {
    self.stream = nil;
    self.writer = nil;
    self.videoInput = nil;
    self.mixedAudioInput = nil;
    self.sysAudioInput = nil;
    self.micAudioInput = nil;
    self.starting = NO;
    self.active = NO;
    self.stopping = NO;
    self.sessionStarted = NO;
    self->_paused = NO;
    self.resumePending = NO;
}

- (CMTime)adjustedPTSForRawPTS:(CMTime)rawPTS {
    if (self.resumePending) {
        if (CMTIME_IS_VALID(self.pauseAnchorPTS)) {
            CMTime pausedDelta = CMTimeSubtract(rawPTS, self.pauseAnchorPTS);
            if (CMTimeCompare(pausedDelta, kCMTimeZero) > 0) {
                self.totalPausedDuration = CMTimeAdd(self.totalPausedDuration, pausedDelta);
            }
        }
        self.pauseAnchorPTS = kCMTimeInvalid;
        self.resumePending = NO;
    }
    CMTime rel = CMTimeSubtract(rawPTS, self.sessionStartPTS);
    CMTime adj = CMTimeSubtract(rel, self.totalPausedDuration);
    if (CMTimeCompare(adj, kCMTimeZero) < 0) {
        adj = kCMTimeZero;
    }
    return adj;
}

// =========================================================================
// SCStreamOutput & SCStreamDelegate
// =========================================================================

- (void)stream:(SCStream *)stream
didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
        ofType:(SCStreamOutputType)type {
    if (!self.active || self.stopping || !sampleBuffer || !CMSampleBufferDataIsReady(sampleBuffer)) {
        return;
    }

    if (type == SCStreamOutputTypeScreen) {
        [self handleVideoSampleBuffer:sampleBuffer];
        return;
    }

    BOOL isMic = NO;
    if (@available(macOS 15.0, *)) {
        if (type == SCStreamOutputTypeMicrophone) {
            isMic = YES;
        }
    }
    if (type == SCStreamOutputTypeAudio || isMic) {
        [self handleAudioSampleBuffer:sampleBuffer isMic:isMic];
    }
}

- (void)handleVideoSampleBuffer:(CMSampleBufferRef)sampleBuffer {
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFDictionaryRef dict = CFArrayGetValueAtIndex(attachments, 0);
        CFNumberRef statusNum = CFDictionaryGetValue(dict, (__bridge const void *)SCStreamFrameInfoStatus);
        if (statusNum) {
            NSInteger frameStatus = 0;
            CFNumberGetValue(statusNum, kCFNumberNSIntegerType, &frameStatus);
            if (frameStatus != SCFrameStatusComplete) {
                return;
            }
        }
    }

    if (!CMSampleBufferGetImageBuffer(sampleBuffer)) {
        return;
    }

    CMTime rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
    if (!CMTIME_IS_VALID(rawPTS)) {
        return;
    }

    if (self->_paused) {
        if (!CMTIME_IS_VALID(self.pauseAnchorPTS)) {
            self.pauseAnchorPTS = rawPTS;
        }
        return;
    }

    if (!CMTIME_IS_VALID(self.lastRawPTS) || CMTimeCompare(rawPTS, self.lastRawPTS) > 0) {
        self.lastRawPTS = rawPTS;
    }

    if (!self.sessionStarted) {
        self.sessionStartPTS = rawPTS;
        self.totalPausedDuration = kCMTimeZero;
        [self.writer startSessionAtSourceTime:kCMTimeZero];
        self.sessionStarted = YES;
    }

    if (!self.videoInput.readyForMoreMediaData) {
        return;
    }

    CMTime adjPTS = [self adjustedPTSForRawPTS:rawPTS];
    if (CMTIME_IS_VALID(self.lastVideoPTS) && CMTimeCompare(adjPTS, self.lastVideoPTS) <= 0) {
        return;
    }

    CMSampleBufferRef retimed = vs_retime_video_sample_buffer(sampleBuffer, adjPTS);
    if (retimed) {
        if ([self.videoInput appendSampleBuffer:retimed]) {
            self.lastVideoPTS = adjPTS;
        }
        CFRelease(retimed);
    }
}

- (void)handleAudioSampleBuffer:(CMSampleBufferRef)sampleBuffer isMic:(BOOL)isMic {
    uint32_t inFrames = 0;
    uint32_t inRate = VS_CANONICAL_SAMPLE_RATE;
    if (!vs_extract_stereo_f32(sampleBuffer, _scratchIn, VS_MAX_AUDIO_FRAMES, &inFrames, &inRate)) {
        return;
    }

    CMTime rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
    if (self->_paused && !CMTIME_IS_VALID(self.pauseAnchorPTS) && CMTIME_IS_VALID(rawPTS)) {
        self.pauseAnchorPTS = rawPTS;
    }

    BOOL canWrite = self.sessionStarted && !self->_paused && CMTIME_IS_VALID(rawPTS);
    CMTime adjPTS = kCMTimeZero;
    int64_t adjPtsUs = 0;
    if (canWrite) {
        if (!CMTIME_IS_VALID(self.lastRawPTS) || CMTimeCompare(rawPTS, self.lastRawPTS) > 0) {
            self.lastRawPTS = rawPTS;
        }
        adjPTS = [self adjustedPTSForRawPTS:rawPTS];
        adjPtsUs = (int64_t)llround(CMTimeGetSeconds(adjPTS) * 1000000.0);
        if (adjPtsUs < 0) adjPtsUs = 0;
    }

    uint32_t normFrames = 0;
    uint32_t mixedFrames = 0;
    int64_t mixedPtsUs = 0;

    vs_rust_process_audio(
        isMic ? VS_STREAM_MICROPHONE : VS_STREAM_SYSTEM_AUDIO,
        _scratchIn,
        inFrames,
        inRate,
        adjPtsUs,
        canWrite ? true : false,
        _scratchNorm,
        VS_MAX_AUDIO_FRAMES,
        &normFrames,
        _scratchMixed,
        VS_MAX_AUDIO_FRAMES,
        &mixedFrames,
        &mixedPtsUs
    );

    if (!canWrite) {
        return;
    }

    if (self.config.audio_mode == VS_AUDIO_MODE_MIXED) {
        if (mixedFrames > 0 && self.mixedAudioInput && self.mixedAudioInput.readyForMoreMediaData) {
            CMTime outPTS = CMTimeMake(mixedPtsUs, 1000000);
            if (CMTIME_IS_VALID(self.lastMixedAudioPTS) && CMTimeCompare(outPTS, self.lastMixedAudioPTS) <= 0) {
                outPTS = CMTimeAdd(self.lastMixedAudioPTS, CMTimeMake(1, VS_CANONICAL_SAMPLE_RATE));
            }
            CMSampleBufferRef sb = vs_create_pcm_sample_buffer(_scratchMixed, mixedFrames, outPTS, _canonicalAudioFmt);
            if (sb) {
                if ([self.mixedAudioInput appendSampleBuffer:sb]) {
                    self.lastMixedAudioPTS = outPTS;
                }
                CFRelease(sb);
            }
        }
    } else {
        AVAssetWriterInput *targetInput = isMic ? self.micAudioInput : self.sysAudioInput;
        if (normFrames > 0 && targetInput && targetInput.readyForMoreMediaData) {
            CMTime lastTrackPTS = isMic ? self.lastMicAudioPTS : self.lastSysAudioPTS;
            CMTime outPTS = adjPTS;
            if (CMTIME_IS_VALID(lastTrackPTS) && CMTimeCompare(outPTS, lastTrackPTS) <= 0) {
                outPTS = CMTimeAdd(lastTrackPTS, CMTimeMake(1, VS_CANONICAL_SAMPLE_RATE));
            }
            CMSampleBufferRef sb = vs_create_pcm_sample_buffer(_scratchNorm, normFrames, outPTS, _canonicalAudioFmt);
            if (sb) {
                if ([targetInput appendSampleBuffer:sb]) {
                    if (isMic) {
                        self.lastMicAudioPTS = outPTS;
                    } else {
                        self.lastSysAudioPTS = outPTS;
                    }
                }
                CFRelease(sb);
            }
        }
    }
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(self.writerQueue, ^{
        if (self.stopping) {
            return;
        }
        NSString *msg = error ? error.localizedDescription : @"Screen capture stream stopped.";
        if (self.writer && self.sessionStarted) {
            self.stopping = YES;
            self.active = NO;
            [self finalizeWriterLocked];
        } else {
            [self.writer cancelWriting];
            [self resetStateLocked];
            vs_rust_on_capture_error([msg UTF8String]);
        }
    });
}

@end

// =========================================================================
// Singleton & C Bridge Functions
// =========================================================================

static VsCaptureEngine *g_engine = nil;
static VsMicMonitor *g_mic_monitor = nil;

static VsCaptureEngine *vs_engine(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        g_engine = [[VsCaptureEngine alloc] init];
    });
    return g_engine;
}

static VsMicMonitor *vs_monitor(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        g_mic_monitor = [[VsMicMonitor alloc] init];
    });
    return g_mic_monitor;
}

bool vs_capture_start(const VsStartConfig *cfg, char *err_buf, size_t err_buf_len) {
    if (!cfg) return false;
    NSString *err = nil;
    BOOL ok = [vs_engine() startWithConfig:*cfg errorOut:&err];
    if (!ok && err && err_buf && err_buf_len > 0) {
        vs_copy_nsstring(err, err_buf, err_buf_len);
    }
    return ok ? true : false;
}

void vs_capture_set_paused(bool paused) {
    [vs_engine() setPaused:paused ? YES : NO];
}

void vs_capture_stop(void) {
    [vs_engine() stopRecording];
}

void vs_mic_monitor_set_enabled(bool enabled, const char *device_id) {
    NSString *devId = device_id ? [NSString stringWithUTF8String:device_id] : @"";
    [vs_monitor() setEnabled:(enabled ? YES : NO) deviceId:devId];
}

void vs_ui_refresh_sources_async(void) {
    // 1. Discover microphones
    NSMutableArray<AVCaptureDeviceType> *devTypes = [NSMutableArray arrayWithObject:AVCaptureDeviceTypeMicrophone];
    if (@available(macOS 14.0, *)) {
        [devTypes addObject:AVCaptureDeviceTypeExternal];
    }
    AVCaptureDeviceDiscoverySession *disc = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:devTypes
                              mediaType:AVMediaTypeAudio
                               position:AVCaptureDevicePositionUnspecified];

    NSArray<AVCaptureDevice *> *devices = disc.devices ?: @[];
    uint32_t micCount = (uint32_t)(devices.count + 1);
    VsMicItem *micItems = (VsMicItem *)calloc(micCount, sizeof(VsMicItem));
    vs_copy_nsstring(@"", micItems[0].device_id, sizeof(micItems[0].device_id));
    vs_copy_nsstring(@"System Default Microphone", micItems[0].name, sizeof(micItems[0].name));
    for (NSUInteger i = 0; i < devices.count; i++) {
        AVCaptureDevice *d = devices[i];
        vs_copy_nsstring(d.uniqueID, micItems[i + 1].device_id, sizeof(micItems[i + 1].device_id));
        vs_copy_nsstring(d.localizedName, micItems[i + 1].name, sizeof(micItems[i + 1].name));
    }
    vs_rust_set_mics(micItems, micCount);
    dispatch_async(dispatch_get_main_queue(), ^{
        vs_internal_ui_set_mics(micItems, micCount);
        free(micItems);
    });

    // 2. Discover displays & windows via ScreenCaptureKit
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                               onScreenWindowsOnly:YES
                                                 completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error || !content) {
                // Fallback display entry using NSScreen (called safely on main thread)
                NSArray<NSScreen *> *screens = [NSScreen screens];
                uint32_t count = (uint32_t)MAX(1, screens.count);
                VsSourceItem *items = (VsSourceItem *)calloc(count, sizeof(VsSourceItem));
                if (screens.count == 0) {
                    items[0].kind = VS_SOURCE_DISPLAY;
                    items[0].source_id = 0;
                    items[0].width = 1920;
                    items[0].height = 1080;
                    vs_copy_nsstring(@"Main Display", items[0].title, sizeof(items[0].title));
                    vs_copy_nsstring(@"Grant Screen Permission", items[0].subtitle, sizeof(items[0].subtitle));
                } else {
                    for (NSUInteger i = 0; i < screens.count; i++) {
                        NSScreen *s = screens[i];
                        NSNumber *num = s.deviceDescription[@"NSScreenNumber"];
                        items[i].kind = VS_SOURCE_DISPLAY;
                        items[i].source_id = num ? num.unsignedIntValue : 0;
                        items[i].width = (uint32_t)s.frame.size.width;
                        items[i].height = (uint32_t)s.frame.size.height;
                        NSString *name = s.localizedName ?: [NSString stringWithFormat:@"Display %lu", (unsigned long)(i + 1)];
                        vs_copy_nsstring([NSString stringWithFormat:@"Display: %@", name], items[i].title, sizeof(items[i].title));
                        vs_copy_nsstring([NSString stringWithFormat:@"%u x %u", items[i].width, items[i].height], items[i].subtitle, sizeof(items[i].subtitle));
                    }
                }
                vs_rust_set_sources(items, count);
                vs_internal_ui_set_sources(items, count);
                free(items);
                return;
            }

            pid_t myPid = [[NSProcessInfo processInfo] processIdentifier];
            NSMutableArray<NSValue *> *packed = [NSMutableArray array];
            NSArray<NSScreen *> *screens = [NSScreen screens];

            // Displays first
            NSUInteger dispIdx = 1;
            for (SCDisplay *d in content.displays) {
                VsSourceItem item;
                memset(&item, 0, sizeof(item));
                item.kind = VS_SOURCE_DISPLAY;
                item.source_id = d.displayID;
                item.width = (uint32_t)d.width;
                item.height = (uint32_t)d.height;
                NSString *screenName = nil;
                for (NSScreen *s in screens) {
                    NSNumber *num = s.deviceDescription[@"NSScreenNumber"];
                    if (num && num.unsignedIntValue == d.displayID) {
                        screenName = s.localizedName;
                        break;
                    }
                }
                NSString *title = screenName
                    ? [NSString stringWithFormat:@"Display %lu — %@", (unsigned long)dispIdx, screenName]
                    : [NSString stringWithFormat:@"Display %lu", (unsigned long)dispIdx];
                vs_copy_nsstring(title, item.title, sizeof(item.title));
                vs_copy_nsstring([NSString stringWithFormat:@"%ld x %ld", (long)d.width, (long)d.height], item.subtitle, sizeof(item.subtitle));
                [packed addObject:[NSValue valueWithBytes:&item objCType:@encode(VsSourceItem)]];
                dispIdx++;
            }

            // Standard on-screen app windows
            for (SCWindow *w in content.windows) {
                if (!w.isOnScreen) continue;
                if (w.windowLayer != 0) continue;
                if (w.frame.size.width < 120 || w.frame.size.height < 80) continue;
                if (w.owningApplication && w.owningApplication.processID == myPid) continue;
                NSString *appName = w.owningApplication.applicationName ?: @"";
                if ([appName isEqualToString:@"Window Server"] ||
                    [appName isEqualToString:@"Dock"] ||
                    [appName isEqualToString:@"Control Center"] ||
                    [appName isEqualToString:@"Notification Center"]) {
                    continue;
                }
                NSString *winTitle = w.title ?: @"";
                if (winTitle.length == 0 && appName.length == 0) continue;

                VsSourceItem item;
                memset(&item, 0, sizeof(item));
                item.kind = VS_SOURCE_WINDOW;
                item.source_id = w.windowID;
                item.width = (uint32_t)w.frame.size.width;
                item.height = (uint32_t)w.frame.size.height;
                NSString *displayTitle = winTitle.length > 0
                    ? [NSString stringWithFormat:@"Window: %@ — %@", appName, winTitle]
                    : [NSString stringWithFormat:@"Window: %@", appName];
                vs_copy_nsstring(displayTitle, item.title, sizeof(item.title));
                vs_copy_nsstring([NSString stringWithFormat:@"%u x %u", item.width, item.height], item.subtitle, sizeof(item.subtitle));
                [packed addObject:[NSValue valueWithBytes:&item objCType:@encode(VsSourceItem)]];
            }

            uint32_t total = (uint32_t)packed.count;
            VsSourceItem *items = (VsSourceItem *)calloc(MAX(1, total), sizeof(VsSourceItem));
            for (uint32_t i = 0; i < total; i++) {
                [packed[i] getValue:&items[i]];
            }

            vs_rust_set_sources(items, total);
            vs_internal_ui_set_sources(items, total);
            free(items);
        });
    }];
}

bool vs_check_screen_permission(bool prompt) {
    if (CGPreflightScreenCaptureAccess()) {
        return true;
    }
    if (prompt) {
        CGRequestScreenCaptureAccess();
    }
    return false;
}

int vs_check_mic_permission(bool prompt) {
    AVAuthorizationStatus st = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (st == AVAuthorizationStatusAuthorized) {
        return VS_MIC_PERM_AUTHORIZED;
    }
    if (st == AVAuthorizationStatusDenied || st == AVAuthorizationStatusRestricted) {
        return VS_MIC_PERM_DENIED;
    }
    if (prompt) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
            if (granted) {
                vs_ui_refresh_sources_async();
                vs_ui_notify_state_changed();
            }
        }];
    }
    return VS_MIC_PERM_NOT_DETERMINED;
}

void vs_open_path_in_finder(const char *path) {
    if (!path || path[0] == '\0') return;
    NSString *nsPath = [NSString stringWithUTF8String:path];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSURL *url = [NSURL fileURLWithPath:nsPath];
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
    });
}

void vs_open_folder_in_finder(const char *dir_path) {
    if (!dir_path || dir_path[0] == '\0') return;
    NSString *nsDir = [NSString stringWithUTF8String:dir_path];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:nsDir isDirectory:YES]];
    });
}

void vs_open_privacy_settings(int kind) {
    NSString *urlStr;
    if (kind == 1) {
        urlStr = @"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone";
    } else if (kind == 2) {
        urlStr = @"x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition";
    } else {
        urlStr = @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture";
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:urlStr]];
    });
}

void vs_choose_output_folder(const char *initial_dir) {
    NSString *initPath = (initial_dir && initial_dir[0] != '\0')
        ? [NSString stringWithUTF8String:initial_dir]
        : NSHomeDirectory();
    dispatch_async(dispatch_get_main_queue(), ^{
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseDirectories = YES;
        panel.canChooseFiles = NO;
        panel.canCreateDirectories = YES;
        panel.allowsMultipleSelection = NO;
        panel.prompt = @"Choose Recordings Folder";
        panel.directoryURL = [NSURL fileURLWithPath:initPath isDirectory:YES];
        [NSApp activateIgnoringOtherApps:YES];
        if ([panel runModal] == NSModalResponseOK && panel.URL) {
            vs_rust_action_set_output_dir([panel.URL.path UTF8String]);
        }
    });
}
