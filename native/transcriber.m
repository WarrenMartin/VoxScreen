#import <Foundation/Foundation.h>
#import <Speech/Speech.h>

#include <stdlib.h>
#include <string.h>

#include "voxscreen_bridge.h"

static void vs_transcriber_copy_str(NSString *str, char *dst, size_t dstLen) {
    if (!dst || dstLen == 0) return;
    dst[0] = '\0';
    if (!str) return;
    const char *utf8 = [str UTF8String];
    if (!utf8) return;
    strncpy(dst, utf8, dstLen - 1);
    dst[dstLen - 1] = '\0';
}

@interface VsTranscriber : NSObject
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) SFSpeechRecognizer *recognizer;
@property (nonatomic, strong) SFSpeechRecognitionTask *activeTask;
@property (nonatomic, assign) BOOL busy;
@end

@implementation VsTranscriber

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("com.voxscreen.transcriber", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)transcribeFileAtPath:(NSString *)mediaPath {
    if (!mediaPath || mediaPath.length == 0) {
        vs_rust_on_transcription_finished(false, "", "", NULL, 0, "No recording path provided.");
        return;
    }

    dispatch_async(self.queue, ^{
        if (self.busy) {
            vs_rust_on_transcription_finished(
                false,
                [mediaPath UTF8String],
                "",
                NULL,
                0,
                "A transcription is already in progress."
            );
            return;
        }
        self.busy = YES;

        SFSpeechRecognizerAuthorizationStatus auth = [SFSpeechRecognizer authorizationStatus];
        if (auth == SFSpeechRecognizerAuthorizationStatusAuthorized) {
            [self beginRecognitionLocked:mediaPath];
            return;
        }
        if (auth == SFSpeechRecognizerAuthorizationStatusDenied ||
            auth == SFSpeechRecognizerAuthorizationStatusRestricted) {
            self.busy = NO;
            vs_rust_on_transcription_finished(
                false,
                [mediaPath UTF8String],
                "",
                NULL,
                0,
                "Allow Speech Recognition in System Settings to transcribe recordings."
            );
            return;
        }

        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            dispatch_async(self.queue, ^{
                if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                    self.busy = NO;
                    vs_rust_on_transcription_finished(
                        false,
                        [mediaPath UTF8String],
                        "",
                        NULL,
                        0,
                        "Allow Speech Recognition in System Settings to transcribe recordings."
                    );
                    return;
                }
                [self beginRecognitionLocked:mediaPath];
            });
        }];
    });
}

- (void)beginRecognitionLocked:(NSString *)mediaPath {
    if (![[NSFileManager defaultManager] fileExistsAtPath:mediaPath]) {
        self.busy = NO;
        vs_rust_on_transcription_finished(
            false,
            [mediaPath UTF8String],
            "",
            NULL,
            0,
            "Recording file not found on disk."
        );
        return;
    }

    SFSpeechRecognizer *recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale currentLocale]];
    if (!recognizer || !recognizer.isAvailable) {
        recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
    }
    if (!recognizer || !recognizer.isAvailable) {
        self.busy = NO;
        vs_rust_on_transcription_finished(
            false,
            [mediaPath UTF8String],
            "",
            NULL,
            0,
            "macOS Speech Recognition is currently unavailable for this locale."
        );
        return;
    }

    NSURL *fileURL = [NSURL fileURLWithPath:mediaPath];
    SFSpeechURLRecognitionRequest *request = [[SFSpeechURLRecognitionRequest alloc] initWithURL:fileURL];
    request.shouldReportPartialResults = NO;
    request.taskHint = SFSpeechRecognitionTaskHintDictation;
    if (@available(macOS 13.0, *)) {
        request.addsPunctuation = YES;
    }
    if (recognizer.supportsOnDeviceRecognition) {
        request.requiresOnDeviceRecognition = YES;
    }

    self.recognizer = recognizer;
    __block BOOL completed = NO;

    self.activeTask = [recognizer recognitionTaskWithRequest:request
                                               resultHandler:^(SFSpeechRecognitionResult * _Nullable result,
                                                               NSError * _Nullable error) {
        dispatch_async(self.queue, ^{
            if (completed) {
                return;
            }
            if (error) {
                completed = YES;
                self.activeTask = nil;
                self.recognizer = nil;
                self.busy = NO;
                NSString *msg = error.localizedDescription ?: @"Speech recognition failed.";
                vs_rust_on_transcription_finished(
                    false,
                    [mediaPath UTF8String],
                    "",
                    NULL,
                    0,
                    [msg UTF8String]
                );
                return;
            }
            if (!result || !result.isFinal) {
                return;
            }

            completed = YES;
            self.activeTask = nil;
            self.recognizer = nil;
            self.busy = NO;

            SFTranscription *tx = result.bestTranscription;
            NSString *fullText = tx.formattedString ?: @"";
            NSArray<SFTranscriptionSegment *> *sfSegs = tx.segments ?: @[];
            uint32_t segCount = (uint32_t)sfSegs.count;

            VsTranscriptSegment *cSegs = NULL;
            if (segCount > 0) {
                cSegs = (VsTranscriptSegment *)calloc(segCount, sizeof(VsTranscriptSegment));
                if (cSegs) {
                    for (uint32_t i = 0; i < segCount; i++) {
                        SFTranscriptionSegment *s = sfSegs[i];
                        cSegs[i].start_sec = (double)s.timestamp;
                        cSegs[i].duration_sec = (double)s.duration;
                        vs_transcriber_copy_str(s.substring, cSegs[i].text, sizeof(cSegs[i].text));
                    }
                } else {
                    segCount = 0;
                }
            }

            vs_rust_on_transcription_finished(
                true,
                [mediaPath UTF8String],
                [fullText UTF8String],
                cSegs,
                segCount,
                ""
            );

            if (cSegs) {
                free(cSegs);
            }
        });
    }];
}

@end

static VsTranscriber *vs_transcriber(void) {
    static VsTranscriber *g_transcriber = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        g_transcriber = [[VsTranscriber alloc] init];
    });
    return g_transcriber;
}

void vs_transcribe_recording(const char *media_path) {
    NSString *path = media_path ? [NSString stringWithUTF8String:media_path] : @"";
    [vs_transcriber() transcribeFileAtPath:path];
}

int vs_check_speech_permission(bool prompt) {
    SFSpeechRecognizerAuthorizationStatus st = [SFSpeechRecognizer authorizationStatus];
    if (st == SFSpeechRecognizerAuthorizationStatusAuthorized) {
        return VS_SPEECH_PERM_AUTHORIZED;
    }
    if (st == SFSpeechRecognizerAuthorizationStatusDenied ||
        st == SFSpeechRecognizerAuthorizationStatusRestricted) {
        return VS_SPEECH_PERM_DENIED;
    }
    if (prompt) {
        [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
            (void)status;
            vs_ui_notify_state_changed();
        }];
    }
    return VS_SPEECH_PERM_NOT_DETERMINED;
}
