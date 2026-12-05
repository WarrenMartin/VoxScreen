#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <Carbon/Carbon.h>

#include <math.h>
#include <string.h>

#include "voxscreen_bridge.h"
#include "voxscreen_internal.h"

// =========================================================================
// Compact Smooth Audio Level Meter View
// =========================================================================

@interface VsLevelMeterView : NSView
@property (nonatomic, assign) CGFloat level;
@property (nonatomic, assign) CGFloat peak;
@property (nonatomic, assign) BOOL enabled;
@end

@implementation VsLevelMeterView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _enabled = YES;
    }
    return self;
}

- (void)setLevel:(CGFloat)level peak:(CGFloat)peak enabled:(BOOL)enabled {
    CGFloat clampedLevel = fmin(fmax(level, 0.0), 1.0);
    CGFloat clampedPeak = fmin(fmax(peak, 0.0), 1.0);
    if (fabs(_level - clampedLevel) > 0.004 || fabs(_peak - clampedPeak) > 0.004 || _enabled != enabled) {
        _level = clampedLevel;
        _peak = clampedPeak;
        _enabled = enabled;
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = self.bounds;
    CGFloat radius = bounds.size.height * 0.5;
    NSBezierPath *bgPath = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius];
    [[NSColor colorWithWhite:1.0 alpha:0.12] setFill];
    [bgPath fill];

    if (!_enabled) {
        return;
    }

    if (_level > 0.01) {
        CGFloat fillW = fmax(bounds.size.height, bounds.size.width * _level);
        [NSGraphicsContext saveGraphicsState];
        [bgPath addClip];

        NSGradient *grad = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithRed:0.20 green:0.84 blue:0.48 alpha:1.0], 0.0,
            [NSColor colorWithRed:0.96 green:0.78 blue:0.18 alpha:1.0], 0.72,
            [NSColor colorWithRed:0.98 green:0.28 blue:0.28 alpha:1.0], 1.0,
            nil];
        [grad drawInRect:bounds angle:0.0];

        if (fillW < bounds.size.width) {
            NSRect emptyRect = NSMakeRect(fillW, 0, bounds.size.width - fillW, bounds.size.height);
            [[NSColor colorWithCalibratedRed:0.14 green:0.15 blue:0.18 alpha:1.0] setFill];
            NSRectFill(emptyRect);
        }
        [NSGraphicsContext restoreGraphicsState];
    }

    if (_peak > 0.02) {
        CGFloat peakX = fmin(bounds.size.width - 2.0, bounds.size.width * _peak);
        NSRect peakRect = NSMakeRect(peakX, 1.0, 2.0, bounds.size.height - 2.0);
        [[NSColor colorWithWhite:1.0 alpha:0.85] setFill];
        NSRectFill(peakRect);
    }
}

@end

// =========================================================================
// Main Application Controller (Menu-Bar-First + Minimal Settings Window)
// =========================================================================

@interface VsAppController : NSObject <NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSMenu *statusMenu;
@property (nonatomic, strong) NSMenuItem *menuStartItem;
@property (nonatomic, strong) NSMenuItem *menuStopItem;
@property (nonatomic, strong) NSMenuItem *menuPauseItem;
@property (nonatomic, strong) NSMenuItem *menuSysAudioItem;
@property (nonatomic, strong) NSMenuItem *menuMicAudioItem;
@property (nonatomic, strong) NSMenuItem *menuAutoTranscribeItem;
@property (nonatomic, strong) NSMenuItem *menuSourcesHolder;
@property (nonatomic, strong) NSMenu *menuSourcesSub;
@property (nonatomic, strong) NSMenuItem *menuLastRecItem;
@property (nonatomic, strong) NSMenuItem *menuTranscribeLastItem;
@property (nonatomic, strong) NSMenuItem *menuLastTranscriptItem;
@property (nonatomic, strong) NSMenuItem *menuSettingsItem;
@property (nonatomic, strong) NSMenuItem *menuPermHolder;

@property (nonatomic, strong) NSWindow *settingsWindow;
@property (nonatomic, strong) NSPopUpButton *sourcePopup;
@property (nonatomic, strong) NSButton *refreshSourcesBtn;
@property (nonatomic, strong) NSButton *sysAudioCheckbox;
@property (nonatomic, strong) VsLevelMeterView *sysMeter;
@property (nonatomic, strong) NSButton *micCheckbox;
@property (nonatomic, strong) VsLevelMeterView *micMeter;
@property (nonatomic, strong) NSButton *recordBtn;
@property (nonatomic, strong) NSButton *moreToggleBtn;
@property (nonatomic, strong) NSView *advancedBox;
@property (nonatomic, strong) NSPopUpButton *micPopup;
@property (nonatomic, strong) NSSegmentedControl *audioModeSeg;
@property (nonatomic, strong) NSSegmentedControl *fpsSeg;
@property (nonatomic, strong) NSButton *autoTranscribeCheckbox;
@property (nonatomic, strong) NSTextField *outputDirLabel;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSButton *fixPermBtn;

@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, strong) NSMutableArray<NSValue *> *sources;
@property (nonatomic, strong) NSMutableArray<NSValue *> *mics;
@property (nonatomic, assign) uint32_t lastStatus;
@property (nonatomic, assign) BOOL advancedExpanded;
@property (nonatomic, strong) NSDate *savedBadgeUntil;

- (void)actionStartFromMenu:(id)sender;
- (void)actionTogglePause:(id)sender;
@end

static VsAppController *g_app_controller = nil;
static EventHotKeyRef g_start_hotkey = NULL;
static EventHotKeyRef g_pause_hotkey = NULL;

static OSStatus vs_global_hotkey_handler(EventHandlerCallRef next_handler, EventRef event, void *user_data) {
    EventHotKeyID hotkey_id;
    OSStatus status = GetEventParameter(
        event,
        kEventParamDirectObject,
        typeEventHotKeyID,
        NULL,
        sizeof(hotkey_id),
        NULL,
        &hotkey_id
    );
    if (status != noErr) return status;

    if (hotkey_id.id == 1) {
        [g_app_controller actionStartFromMenu:nil];
    } else if (hotkey_id.id == 2) {
        [g_app_controller actionTogglePause:nil];
    }
    return noErr;
}

static void vs_install_global_hotkeys(void) {
    if (!vs_rust_global_hotkeys_enabled()) return;

    EventTypeSpec event_type = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallEventHandler(
        GetApplicationEventTarget(),
        vs_global_hotkey_handler,
        1,
        &event_type,
        NULL,
        NULL
    );

    EventHotKeyID start_id = {'VOXH', 1};
    EventHotKeyID pause_id = {'VOXH', 2};
    RegisterEventHotKey(
        kVK_ANSI_R,
        cmdKey | shiftKey,
        start_id,
        GetApplicationEventTarget(),
        0,
        &g_start_hotkey
    );
    RegisterEventHotKey(
        kVK_ANSI_P,
        cmdKey | shiftKey,
        pause_id,
        GetApplicationEventTarget(),
        0,
        &g_pause_hotkey
    );
}

static NSString *vs_format_short_duration(uint64_t elapsed_ms) {
    uint64_t total_sec = elapsed_ms / 1000;
    uint64_t mins = total_sec / 60;
    uint64_t secs = total_sec % 60;
    return [NSString stringWithFormat:@"%02llu:%02llu", mins, secs];
}

@implementation VsAppController

- (instancetype)init {
    self = [super init];
    if (self) {
        _sources = [NSMutableArray array];
        _mics = [NSMutableArray array];
        _lastStatus = 999;
        _advancedExpanded = NO;
    }
    return self;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

    vs_rust_init();

    [self setupStatusItem];
    [self setupSettingsWindow];
    vs_install_global_hotkeys();

    // Show the clean minimal launcher once on app open; it auto-hides the moment recording starts.
    [self showSettingsWindow];

    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0 / 20.0)
                                                      target:self
                                                    selector:@selector(refreshUiFromRust)
                                                    userInfo:nil
                                                     repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.pollTimer forMode:NSRunLoopCommonModes];
    [self refreshUiFromRust];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self.pollTimer invalidate];
    vs_rust_set_preview_monitor(false);
    vs_capture_stop();
}

// =========================================================================
// Top Menu Bar (Primary Start / Pause / Stop Control)
// =========================================================================

- (void)setupStatusItem {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    if (self.statusItem.button) {
        NSImage *img = [NSImage imageWithSystemSymbolName:@"record.circle" accessibilityDescription:@"VoxScreen"];
        [img setTemplate:YES];
        self.statusItem.button.image = img;
        self.statusItem.button.imagePosition = NSImageLeft;
        self.statusItem.button.toolTip = @"VoxScreen — Click to Start or Stop Recording";
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"VoxScreen"];
    menu.delegate = self;

    // Recording actions right at the very top
    self.menuStartItem = [[NSMenuItem alloc] initWithTitle:@"Start/Stop Recording  ⌘⇧R"
                                                    action:@selector(actionStartFromMenu:)
                                             keyEquivalent:@""];
    self.menuStartItem.image = [NSImage imageWithSystemSymbolName:@"record.circle.fill" accessibilityDescription:nil];
    self.menuStartItem.target = self;
    [menu addItem:self.menuStartItem];

    self.menuStopItem = [[NSMenuItem alloc] initWithTitle:@"Stop Recording  ⌘⇧R"
                                                   action:@selector(actionStop:)
                                            keyEquivalent:@""];
    self.menuStopItem.image = [NSImage imageWithSystemSymbolName:@"stop.circle.fill" accessibilityDescription:nil];
    self.menuStopItem.target = self;
    self.menuStopItem.hidden = YES;
    [menu addItem:self.menuStopItem];

    self.menuPauseItem = [[NSMenuItem alloc] initWithTitle:@"Pause Recording  ⌘⇧P"
                                                    action:@selector(actionTogglePause:)
                                             keyEquivalent:@""];
    self.menuPauseItem.image = [NSImage imageWithSystemSymbolName:@"pause.circle" accessibilityDescription:nil];
    self.menuPauseItem.target = self;
    self.menuPauseItem.hidden = YES;
    [menu addItem:self.menuPauseItem];

    [menu addItem:[NSMenuItem separatorItem]];

    // Quick toggles directly in menu bar
    self.menuSysAudioItem = [[NSMenuItem alloc] initWithTitle:@"Internal / Meeting Audio"
                                                       action:@selector(actionMenuToggleSysAudio:)
                                                keyEquivalent:@""];
    self.menuSysAudioItem.target = self;
    [menu addItem:self.menuSysAudioItem];

    self.menuMicAudioItem = [[NSMenuItem alloc] initWithTitle:@"External Microphone"
                                                       action:@selector(actionMenuToggleMicAudio:)
                                                keyEquivalent:@""];
    self.menuMicAudioItem.target = self;
    [menu addItem:self.menuMicAudioItem];

    self.menuAutoTranscribeItem = [[NSMenuItem alloc] initWithTitle:@"Auto-Transcribe (.txt & .srt)"
                                                             action:@selector(actionMenuToggleAutoTranscribe:)
                                                      keyEquivalent:@""];
    self.menuAutoTranscribeItem.target = self;
    [menu addItem:self.menuAutoTranscribeItem];

    self.menuSourcesHolder = [[NSMenuItem alloc] initWithTitle:@"Capture Source" action:nil keyEquivalent:@""];
    self.menuSourcesSub = [[NSMenu alloc] initWithTitle:@"Capture Source"];
    self.menuSourcesHolder.submenu = self.menuSourcesSub;
    [menu addItem:self.menuSourcesHolder];

    [menu addItem:[NSMenuItem separatorItem]];

    self.menuLastRecItem = [[NSMenuItem alloc] initWithTitle:@"Reveal Last Recording in Finder"
                                                      action:@selector(actionOpenLastRecording:)
                                               keyEquivalent:@""];
    self.menuLastRecItem.target = self;
    self.menuLastRecItem.enabled = NO;
    [menu addItem:self.menuLastRecItem];

    self.menuTranscribeLastItem = [[NSMenuItem alloc] initWithTitle:@"Transcribe Last Recording"
                                                             action:@selector(actionTranscribeLast:)
                                                      keyEquivalent:@""];
    self.menuTranscribeLastItem.target = self;
    self.menuTranscribeLastItem.enabled = NO;
    [menu addItem:self.menuTranscribeLastItem];

    self.menuLastTranscriptItem = [[NSMenuItem alloc] initWithTitle:@"Reveal Last Transcript in Finder"
                                                             action:@selector(actionOpenLastTranscript:)
                                                      keyEquivalent:@""];
    self.menuLastTranscriptItem.target = self;
    self.menuLastTranscriptItem.enabled = NO;
    [menu addItem:self.menuLastTranscriptItem];

    NSMenuItem *openFolderItem = [[NSMenuItem alloc] initWithTitle:@"Open Recordings Folder"
                                                            action:@selector(actionOpenFolder:)
                                                     keyEquivalent:@""];
    openFolderItem.target = self;
    [menu addItem:openFolderItem];

    self.menuSettingsItem = [[NSMenuItem alloc] initWithTitle:@"Settings & Options..."
                                                       action:@selector(actionToggleSettingsWindow:)
                                                keyEquivalent:@","];
    self.menuSettingsItem.target = self;
    [menu addItem:self.menuSettingsItem];

    self.menuPermHolder = [[NSMenuItem alloc] initWithTitle:@"Permissions" action:nil keyEquivalent:@""];
    NSMenu *permSub = [[NSMenu alloc] initWithTitle:@"Permissions"];
    NSMenuItem *scrPerm = [[NSMenuItem alloc] initWithTitle:@"Screen Recording Settings..."
                                                     action:@selector(actionOpenScreenPrivacy:)
                                              keyEquivalent:@""];
    scrPerm.target = self;
    [permSub addItem:scrPerm];
    NSMenuItem *micPerm = [[NSMenuItem alloc] initWithTitle:@"Microphone Settings..."
                                                     action:@selector(actionOpenMicPrivacy:)
                                              keyEquivalent:@""];
    micPerm.target = self;
    [permSub addItem:micPerm];
    NSMenuItem *speechPerm = [[NSMenuItem alloc] initWithTitle:@"Speech Recognition Settings..."
                                                        action:@selector(actionOpenSpeechPrivacy:)
                                                 keyEquivalent:@""];
    speechPerm.target = self;
    [permSub addItem:speechPerm];
    self.menuPermHolder.submenu = permSub;
    [menu addItem:self.menuPermHolder];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit VoxScreen"
                                                      action:@selector(actionQuit:)
                                               keyEquivalent:@"q"];
    quitItem.target = self;
    [menu addItem:quitItem];

    self.statusMenu = menu;
    self.statusItem.menu = menu;
}

- (void)menuWillOpen:(NSMenu *)menu {
    if (menu == self.statusMenu) {
        [self refreshUiFromRust];
    }
}

- (void)rebuildSourcesMenu {
    [self.menuSourcesSub removeAllItems];
    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);

    for (NSUInteger i = 0; i < self.sources.count; i++) {
        VsSourceItem item;
        [self.sources[i] getValue:&item];
        NSString *title = [NSString stringWithUTF8String:item.title];
        NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:title
                                                    action:@selector(actionMenuSelectSource:)
                                             keyEquivalent:@""];
        mi.target = self;
        mi.tag = (NSInteger)i;
        BOOL selected = (item.kind == snap.selected_source_kind && item.source_id == snap.selected_source_id);
        mi.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
        [self.menuSourcesSub addItem:mi];
    }
    [self.menuSourcesSub addItem:[NSMenuItem separatorItem]];
    NSMenuItem *refresh = [[NSMenuItem alloc] initWithTitle:@"Refresh List"
                                                     action:@selector(actionRefreshSources:)
                                              keyEquivalent:@""];
    refresh.target = self;
    [self.menuSourcesSub addItem:refresh];
}

// =========================================================================
// Minimal Solid Settings Window (Auto-Hides When Recording Starts)
// =========================================================================

- (NSTextField *)makeLabel:(NSString *)text size:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color {
    NSTextField *lbl = [NSTextField labelWithString:text];
    lbl.font = [NSFont systemFontOfSize:size weight:weight];
    lbl.textColor = color;
    lbl.lineBreakMode = NSLineBreakByTruncatingTail;
    return lbl;
}

- (void)setupSettingsWindow {
    CGFloat W = 344.0;
    CGFloat H = 224.0;
    NSRect screenFrame = [NSScreen mainScreen].visibleFrame;
    NSRect rect = NSMakeRect(
        NSMidX(screenFrame) - W * 0.5,
        NSMidY(screenFrame) - H * 0.5 + 80.0,
        W,
        H
    );

    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
    NSWindow *win = [[NSWindow alloc] initWithContentRect:rect
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = @"VoxScreen";
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    win.backgroundColor = [NSColor colorWithCalibratedRed:0.12 green:0.13 blue:0.15 alpha:1.0];
    win.opaque = YES;
    win.releasedWhenClosed = NO;
    win.sharingType = NSWindowSharingNone;
    win.delegate = self;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, H)];
    win.contentView = root;

    self.settingsWindow = win;
    [self buildWindowSubviews];
}

- (void)buildWindowSubviews {
    NSView *root = self.settingsWindow.contentView;
    for (NSView *sub in [root.subviews copy]) {
        [sub removeFromSuperview];
    }

    CGFloat W = 344.0;
    CGFloat pad = 16.0;
    CGFloat innerW = W - pad * 2.0;
    CGFloat advHeight = self.advancedExpanded ? 140.0 : 0.0;
    CGFloat H = 226.0 + advHeight;

    NSRect frame = self.settingsWindow.frame;
    CGFloat topY = NSMaxY(frame);
    NSRect contentRect = NSMakeRect(0, 0, W, H);
    NSRect newFrame = [self.settingsWindow frameRectForContentRect:contentRect];
    newFrame.origin.x = frame.origin.x;
    newFrame.origin.y = topY - newFrame.size.height;
    [self.settingsWindow setFrame:newFrame display:YES animate:NO];

    CGFloat y = H - 34.0;

    // 1. Source Picker
    NSTextField *srcLbl = [self makeLabel:@"Screen / Window" size:11.0 weight:NSFontWeightMedium color:[NSColor secondaryLabelColor]];
    srcLbl.frame = NSMakeRect(pad, y + 12.0, innerW, 14.0);
    [root addSubview:srcLbl];

    self.sourcePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(pad, y - 14.0, innerW - 34.0, 24.0) pullsDown:NO];
    self.sourcePopup.controlSize = NSControlSizeSmall;
    self.sourcePopup.font = [NSFont systemFontOfSize:12.0];
    self.sourcePopup.target = self;
    self.sourcePopup.action = @selector(actionSourceChanged:);
    [root addSubview:self.sourcePopup];

    self.refreshSourcesBtn = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"]
                                                target:self
                                                action:@selector(actionRefreshSources:)];
    self.refreshSourcesBtn.bezelStyle = NSBezelStyleRounded;
    self.refreshSourcesBtn.controlSize = NSControlSizeSmall;
    self.refreshSourcesBtn.frame = NSMakeRect(W - pad - 28.0, y - 14.0, 28.0, 24.0);
    [root addSubview:self.refreshSourcesBtn];

    y -= 48.0;

    // 2. Audio Toggles + Live Meters
    self.sysAudioCheckbox = [NSButton checkboxWithTitle:@"Internal / Meeting Audio"
                                                 target:self
                                                 action:@selector(actionToggleSystemAudio:)];
    self.sysAudioCheckbox.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.sysAudioCheckbox.frame = NSMakeRect(pad, y + 6.0, 170.0, 18.0);
    [root addSubview:self.sysAudioCheckbox];

    self.sysMeter = [[VsLevelMeterView alloc] initWithFrame:NSMakeRect(pad + 174.0, y + 10.0, innerW - 174.0, 8.0)];
    [root addSubview:self.sysMeter];

    self.micCheckbox = [NSButton checkboxWithTitle:@"External Microphone"
                                            target:self
                                            action:@selector(actionToggleMic:)];
    self.micCheckbox.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.micCheckbox.frame = NSMakeRect(pad, y - 18.0, 170.0, 18.0);
    [root addSubview:self.micCheckbox];

    self.micMeter = [[VsLevelMeterView alloc] initWithFrame:NSMakeRect(pad + 174.0, y - 14.0, innerW - 174.0, 8.0)];
    [root addSubview:self.micMeter];

    y -= 54.0;

    // 3. Big Primary Start Recording Button
    self.recordBtn = [NSButton buttonWithTitle:@"Start Recording"
                                        target:self
                                        action:@selector(actionStartFromWindow:)];
    self.recordBtn.bezelStyle = NSBezelStyleRounded;
    self.recordBtn.bezelColor = [NSColor systemRedColor];
    self.recordBtn.contentTintColor = [NSColor whiteColor];
    self.recordBtn.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
    self.recordBtn.frame = NSMakeRect(pad, y, innerW, 34.0);
    [root addSubview:self.recordBtn];

    y -= 24.0;

    // 4. Subtle Hint + Expandable Options button
    NSTextField *hint = [self makeLabel:@"Hides automatically — stop from the top menu bar"
                                   size:10.5
                                 weight:NSFontWeightRegular
                                  color:[NSColor tertiaryLabelColor]];
    hint.frame = NSMakeRect(pad, y + 2.0, innerW, 14.0);
    [root addSubview:hint];

    y -= 26.0;

    NSString *moreTitle = self.advancedExpanded ? @"Hide Options" : @"More Options...";
    self.moreToggleBtn = [NSButton buttonWithTitle:moreTitle
                                            target:self
                                            action:@selector(actionToggleAdvanced:)];
    self.moreToggleBtn.bezelStyle = NSBezelStyleRounded;
    self.moreToggleBtn.controlSize = NSControlSizeSmall;
    self.moreToggleBtn.frame = NSMakeRect(pad, y, 104.0, 22.0);
    [root addSubview:self.moreToggleBtn];

    NSButton *openFolderBtn = [NSButton buttonWithTitle:@"Recordings Folder"
                                                 target:self
                                                 action:@selector(actionOpenFolder:)];
    openFolderBtn.bezelStyle = NSBezelStyleRounded;
    openFolderBtn.controlSize = NSControlSizeSmall;
    openFolderBtn.frame = NSMakeRect(W - pad - 122.0, y, 122.0, 22.0);
    [root addSubview:openFolderBtn];

    // 5. Optional Collapsible Advanced Section
    if (self.advancedExpanded) {
        y -= 34.0;

        NSTextField *micLbl = [self makeLabel:@"Mic:" size:11.0 weight:NSFontWeightMedium color:[NSColor secondaryLabelColor]];
        micLbl.frame = NSMakeRect(pad, y + 3.0, 32.0, 16.0);
        [root addSubview:micLbl];

        self.micPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(pad + 34.0, y, innerW - 34.0, 22.0) pullsDown:NO];
        self.micPopup.controlSize = NSControlSizeSmall;
        self.micPopup.font = [NSFont systemFontOfSize:11.5];
        self.micPopup.target = self;
        self.micPopup.action = @selector(actionMicChanged:);
        [root addSubview:self.micPopup];

        y -= 32.0;

        self.audioModeSeg = [NSSegmentedControl segmentedControlWithLabels:@[@"Mixed (.mp4)", @"Separate (.mov)"]
                                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                    target:self
                                                                    action:@selector(actionAudioModeChanged:)];
        self.audioModeSeg.controlSize = NSControlSizeSmall;
        self.audioModeSeg.frame = NSMakeRect(pad, y, 204.0, 22.0);
        [root addSubview:self.audioModeSeg];

        self.fpsSeg = [NSSegmentedControl segmentedControlWithLabels:@[@"30 fps", @"60 fps"]
                                                        trackingMode:NSSegmentSwitchTrackingSelectOne
                                                              target:self
                                                              action:@selector(actionFpsChanged:)];
        self.fpsSeg.controlSize = NSControlSizeSmall;
        self.fpsSeg.frame = NSMakeRect(W - pad - 102.0, y, 102.0, 22.0);
        [root addSubview:self.fpsSeg];

        y -= 28.0;

        self.autoTranscribeCheckbox = [NSButton checkboxWithTitle:@"Auto-Transcribe recordings (.txt & .srt)"
                                                           target:self
                                                           action:@selector(actionToggleAutoTranscribe:)];
        self.autoTranscribeCheckbox.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        self.autoTranscribeCheckbox.frame = NSMakeRect(pad, y, innerW, 18.0);
        [root addSubview:self.autoTranscribeCheckbox];

        y -= 32.0;

        self.outputDirLabel = [self makeLabel:@"Save: ..." size:10.5 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
        self.outputDirLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        self.outputDirLabel.frame = NSMakeRect(pad, y + 4.0, innerW - 76.0, 14.0);
        [root addSubview:self.outputDirLabel];

        NSButton *changeDirBtn = [NSButton buttonWithTitle:@"Change..."
                                                    target:self
                                                    action:@selector(actionChooseFolder:)];
        changeDirBtn.bezelStyle = NSBezelStyleRounded;
        changeDirBtn.controlSize = NSControlSizeSmall;
        changeDirBtn.frame = NSMakeRect(W - pad - 70.0, y, 70.0, 22.0);
        [root addSubview:changeDirBtn];
    } else {
        self.micPopup = nil;
        self.audioModeSeg = nil;
        self.fpsSeg = nil;
        self.autoTranscribeCheckbox = nil;
        self.outputDirLabel = nil;
    }

    // 6. Status Footer
    self.statusLabel = [self makeLabel:@"Ready" size:10.5 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]];
    self.statusLabel.frame = NSMakeRect(pad, 10.0, innerW - 84.0, 15.0);
    [root addSubview:self.statusLabel];

    self.fixPermBtn = [NSButton buttonWithTitle:@"Settings"
                                         target:self
                                         action:@selector(actionOpenScreenPrivacy:)];
    self.fixPermBtn.bezelStyle = NSBezelStyleRounded;
    self.fixPermBtn.controlSize = NSControlSizeMini;
    self.fixPermBtn.frame = NSMakeRect(W - pad - 74.0, 8.0, 74.0, 20.0);
    self.fixPermBtn.hidden = YES;
    [root addSubview:self.fixPermBtn];

    // Repopulate dropdowns from cached lists
    [self populateSourcePopup];
    [self populateMicPopup];
    [self refreshUiFromRust];
}

- (void)showSettingsWindow {
    [NSApp activateIgnoringOtherApps:YES];
    [self.settingsWindow makeKeyAndOrderFront:nil];
    vs_rust_set_preview_monitor(true);
    vs_ui_refresh_sources_async();
}

- (void)hideSettingsWindow {
    [self.settingsWindow orderOut:nil];
    vs_rust_set_preview_monitor(false);
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    [self hideSettingsWindow];
    return NO;
}

// =========================================================================
// Source & Mic Dropdown Population
// =========================================================================

- (void)populateSourcePopup {
    if (!self.sourcePopup) return;
    [self.sourcePopup removeAllItems];

    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);

    NSInteger selectedIdx = 0;
    for (NSUInteger i = 0; i < self.sources.count; i++) {
        VsSourceItem item;
        [self.sources[i] getValue:&item];
        NSString *title = [NSString stringWithUTF8String:item.title];
        [self.sourcePopup addItemWithTitle:title];
        if (item.kind == snap.selected_source_kind && item.source_id == snap.selected_source_id) {
            selectedIdx = (NSInteger)i;
        }
    }
    if (self.sources.count > 0) {
        [self.sourcePopup selectItemAtIndex:selectedIdx];
    }
}

- (void)populateMicPopup {
    if (!self.micPopup) return;
    [self.micPopup removeAllItems];

    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);
    NSString *selectedId = [NSString stringWithUTF8String:snap.selected_mic_id];

    NSInteger selectedIdx = 0;
    for (NSUInteger i = 0; i < self.mics.count; i++) {
        VsMicItem item;
        [self.mics[i] getValue:&item];
        NSString *name = [NSString stringWithUTF8String:item.name];
        NSString *devId = [NSString stringWithUTF8String:item.device_id];
        [self.micPopup addItemWithTitle:name];
        if ([devId isEqualToString:selectedId]) {
            selectedIdx = (NSInteger)i;
        }
    }
    if (self.mics.count > 0) {
        [self.micPopup selectItemAtIndex:selectedIdx];
    }
}

- (void)updateSources:(const VsSourceItem *)items count:(uint32_t)count {
    [self.sources removeAllObjects];
    for (uint32_t i = 0; i < count; i++) {
        [self.sources addObject:[NSValue valueWithBytes:&items[i] objCType:@encode(VsSourceItem)]];
    }
    [self populateSourcePopup];
    [self rebuildSourcesMenu];
}

- (void)updateMics:(const VsMicItem *)items count:(uint32_t)count {
    [self.mics removeAllObjects];
    for (uint32_t i = 0; i < count; i++) {
        [self.mics addObject:[NSValue valueWithBytes:&items[i] objCType:@encode(VsMicItem)]];
    }
    [self populateMicPopup];
}

// =========================================================================
// Live UI Sync from Rust Snapshot
// =========================================================================

- (void)refreshUiFromRust {
    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);

    BOOL isIdle = (snap.status == VS_STATUS_IDLE || snap.status == VS_STATUS_ERROR);
    BOOL isRecording = (snap.status == VS_STATUS_RECORDING);
    BOOL isPaused = (snap.status == VS_STATUS_PAUSED);
    BOOL isPreparing = (snap.status == VS_STATUS_PREPARING);
    BOOL isFinalizing = (snap.status == VS_STATUS_FINALIZING);

    // Auto-hide the window completely as soon as recording starts so zero block floats on screen!
    if ((isPreparing || isRecording || isPaused) && self.settingsWindow.isVisible) {
        [self hideSettingsWindow];
    }

    // If an error occurs (like missing permissions), show the window with the quick Settings button
    if (snap.status == VS_STATUS_ERROR && self.lastStatus != VS_STATUS_ERROR) {
        [self showSettingsWindow];
    }

    // Brief "Saved" badge in top menu bar right after finishing a recording
    if (self.lastStatus == VS_STATUS_FINALIZING && snap.status == VS_STATUS_IDLE && snap.last_recording_path[0] != '\0') {
        self.savedBadgeUntil = [NSDate dateWithTimeIntervalSinceNow:3.0];
    }

    // Update top menu bar button (timer + icon)
    if (self.statusItem.button) {
        if (isRecording) {
            self.statusItem.button.title = [NSString stringWithFormat:@" %@", vs_format_short_duration(snap.elapsed_ms)];
        } else if (isPaused) {
            self.statusItem.button.title = [NSString stringWithFormat:@" %@", vs_format_short_duration(snap.elapsed_ms)];
        } else if (isFinalizing) {
            self.statusItem.button.title = @" Saving...";
        } else if (snap.is_transcribing) {
            self.statusItem.button.title = @" Transcribing...";
        } else if (self.savedBadgeUntil && [self.savedBadgeUntil timeIntervalSinceNow] > 0) {
            self.statusItem.button.title = @" Saved";
        } else {
            self.savedBadgeUntil = nil;
            self.statusItem.button.title = @"";
        }
    }

    // Menu items state
    self.menuSysAudioItem.state = snap.capture_system_audio ? NSControlStateValueOn : NSControlStateValueOff;
    self.menuMicAudioItem.state = snap.capture_microphone ? NSControlStateValueOn : NSControlStateValueOff;
    self.menuAutoTranscribeItem.state = snap.auto_transcribe ? NSControlStateValueOn : NSControlStateValueOff;
    self.menuSysAudioItem.enabled = isIdle;
    self.menuMicAudioItem.enabled = isIdle;
    self.menuAutoTranscribeItem.enabled = isIdle;
    self.menuSourcesHolder.enabled = isIdle;
    self.menuSettingsItem.enabled = isIdle;

    BOOL hasLast = (snap.last_recording_path[0] != '\0');
    self.menuLastRecItem.enabled = hasLast;
    if (hasLast) {
        NSString *lastName = [[NSString stringWithUTF8String:snap.last_recording_path] lastPathComponent];
        self.menuLastRecItem.title = [NSString stringWithFormat:@"Reveal %@", lastName];
    } else {
        self.menuLastRecItem.title = @"Reveal Last Recording in Finder";
    }

    self.menuTranscribeLastItem.enabled = hasLast && isIdle && !snap.is_transcribing;
    self.menuTranscribeLastItem.title = snap.is_transcribing
        ? @"Transcribing Last Recording..."
        : @"Transcribe Last Recording";

    BOOL hasLastTx = (snap.last_transcript_path[0] != '\0');
    self.menuLastTranscriptItem.enabled = hasLastTx;
    if (hasLastTx) {
        NSString *txName = [[NSString stringWithUTF8String:snap.last_transcript_path] lastPathComponent];
        self.menuLastTranscriptItem.title = [NSString stringWithFormat:@"Reveal %@", txName];
    } else {
        self.menuLastTranscriptItem.title = @"Reveal Last Transcript in Finder";
    }

    // Update settings window controls only if visible
    if (self.settingsWindow.isVisible) {
        [self.sysMeter setLevel:snap.system_level peak:snap.system_peak enabled:snap.capture_system_audio];
        [self.micMeter setLevel:snap.mic_level peak:snap.mic_peak enabled:snap.capture_microphone];

        self.sysAudioCheckbox.state = snap.capture_system_audio ? NSControlStateValueOn : NSControlStateValueOff;
        self.micCheckbox.state = snap.capture_microphone ? NSControlStateValueOn : NSControlStateValueOff;

        if (self.audioModeSeg) {
            self.audioModeSeg.selectedSegment = (snap.audio_mode == VS_AUDIO_MODE_SEPARATE) ? 1 : 0;
        }
        if (self.fpsSeg) {
            self.fpsSeg.selectedSegment = (snap.fps == 30) ? 0 : 1;
        }
        if (self.autoTranscribeCheckbox) {
            self.autoTranscribeCheckbox.state = snap.auto_transcribe ? NSControlStateValueOn : NSControlStateValueOff;
            self.autoTranscribeCheckbox.enabled = isIdle;
        }
        if (self.micPopup) {
            self.micPopup.enabled = isIdle && snap.capture_microphone;
        }
        if (self.outputDirLabel) {
            NSString *outDir = [NSString stringWithUTF8String:snap.output_dir];
            self.outputDirLabel.stringValue = [NSString stringWithFormat:@"Save: %@", outDir];
            self.outputDirLabel.toolTip = outDir;
        }

        NSString *statusMsg = [NSString stringWithUTF8String:snap.status_message];
        self.statusLabel.stringValue = statusMsg;
        self.statusLabel.textColor = (snap.status == VS_STATUS_ERROR)
            ? [NSColor systemOrangeColor]
            : [NSColor secondaryLabelColor];

        BOOL permHint =
            ([statusMsg rangeOfString:@"Settings"].location != NSNotFound ||
             [statusMsg rangeOfString:@"Screen Recording"].location != NSNotFound ||
             [statusMsg rangeOfString:@"Microphone"].location != NSNotFound ||
             [statusMsg rangeOfString:@"Speech Recognition"].location != NSNotFound);
        self.fixPermBtn.hidden = !permHint;
        if (permHint) {
            if ([statusMsg rangeOfString:@"Speech Recognition"].location != NSNotFound) {
                self.fixPermBtn.action = @selector(actionOpenSpeechPrivacy:);
            } else if ([statusMsg rangeOfString:@"Microphone"].location != NSNotFound) {
                self.fixPermBtn.action = @selector(actionOpenMicPrivacy:);
            } else {
                self.fixPermBtn.action = @selector(actionOpenScreenPrivacy:);
            }
        }
    }

    if (snap.status != self.lastStatus) {
        self.lastStatus = snap.status;

        if (isRecording) {
            self.menuStartItem.hidden = YES;
            self.menuStopItem.hidden = NO;
            self.menuPauseItem.hidden = NO;
            self.menuPauseItem.title = @"Pause Recording  ⌘⇧P";
            self.menuPauseItem.image = [NSImage imageWithSystemSymbolName:@"pause.circle" accessibilityDescription:nil];

            if (self.statusItem.button) {
                NSImage *img = [NSImage imageWithSystemSymbolName:@"record.circle.fill" accessibilityDescription:@"Recording"];
                img = [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:[NSColor systemRedColor]]];
                [img setTemplate:NO];
                self.statusItem.button.image = img;
            }
        } else if (isPaused) {
            self.menuStartItem.hidden = YES;
            self.menuStopItem.hidden = NO;
            self.menuPauseItem.hidden = NO;
            self.menuPauseItem.title = @"Resume Recording  ⌘⇧P";
            self.menuPauseItem.image = [NSImage imageWithSystemSymbolName:@"play.circle" accessibilityDescription:nil];

            if (self.statusItem.button) {
                NSImage *img = [NSImage imageWithSystemSymbolName:@"pause.circle.fill" accessibilityDescription:@"Paused"];
                img = [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:[NSColor systemOrangeColor]]];
                [img setTemplate:NO];
                self.statusItem.button.image = img;
            }
        } else if (isPreparing || isFinalizing) {
            self.menuStartItem.hidden = YES;
            self.menuStopItem.hidden = YES;
            self.menuPauseItem.hidden = YES;
        } else {
            self.menuStartItem.hidden = NO;
            self.menuStartItem.enabled = YES;
            self.menuStopItem.hidden = YES;
            self.menuPauseItem.hidden = YES;

            if (self.statusItem.button) {
                NSImage *img = [NSImage imageWithSystemSymbolName:@"record.circle" accessibilityDescription:@"VoxScreen"];
                [img setTemplate:YES];
                self.statusItem.button.image = img;
            }
        }
    }
}

// =========================================================================
// Actions -> Rust Controller
// =========================================================================

- (void)actionStartFromMenu:(id)sender {
    [self hideSettingsWindow];
    vs_rust_action_toggle_record();
}

- (void)actionStartFromWindow:(id)sender {
    [self hideSettingsWindow];
    vs_rust_action_toggle_record();
}

- (void)actionTogglePause:(id)sender {
    vs_rust_action_toggle_pause();
}

- (void)actionStop:(id)sender {
    vs_rust_action_stop();
}

- (void)actionToggleSettingsWindow:(id)sender {
    if (self.settingsWindow.isVisible) {
        [self hideSettingsWindow];
    } else {
        [self showSettingsWindow];
    }
}

- (void)actionToggleAdvanced:(id)sender {
    self.advancedExpanded = !self.advancedExpanded;
    [self buildWindowSubviews];
}

- (void)actionRefreshSources:(id)sender {
    vs_ui_refresh_sources_async();
}

- (void)actionMenuSelectSource:(NSMenuItem *)sender {
    NSInteger idx = sender.tag;
    if (idx >= 0 && (NSUInteger)idx < self.sources.count) {
        VsSourceItem item;
        [self.sources[(NSUInteger)idx] getValue:&item];
        vs_rust_action_select_source(item.kind, item.source_id);
        [self populateSourcePopup];
        [self rebuildSourcesMenu];
    }
}

- (void)actionSourceChanged:(id)sender {
    NSInteger idx = self.sourcePopup.indexOfSelectedItem;
    if (idx >= 0 && (NSUInteger)idx < self.sources.count) {
        VsSourceItem item;
        [self.sources[(NSUInteger)idx] getValue:&item];
        vs_rust_action_select_source(item.kind, item.source_id);
        [self rebuildSourcesMenu];
    }
}

- (void)actionMicChanged:(id)sender {
    NSInteger idx = self.micPopup.indexOfSelectedItem;
    if (idx >= 0 && (NSUInteger)idx < self.mics.count) {
        VsMicItem item;
        [self.mics[(NSUInteger)idx] getValue:&item];
        vs_rust_action_select_mic(item.device_id);
        if (self.settingsWindow.isVisible) {
            vs_rust_set_preview_monitor(true);
        }
    }
}

- (void)actionMenuToggleSysAudio:(id)sender {
    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);
    vs_rust_action_set_capture_system_audio(!snap.capture_system_audio);
}

- (void)actionMenuToggleMicAudio:(id)sender {
    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);
    bool next = !snap.capture_microphone;
    if (next) {
        vs_check_mic_permission(true);
    }
    vs_rust_action_set_capture_mic(next);
}

- (void)actionMenuToggleAutoTranscribe:(id)sender {
    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);
    bool next = !snap.auto_transcribe;
    if (next) {
        vs_check_speech_permission(true);
    }
    vs_rust_action_set_auto_transcribe(next);
}

- (void)actionToggleAutoTranscribe:(id)sender {
    BOOL on = (self.autoTranscribeCheckbox.state == NSControlStateValueOn);
    if (on) {
        vs_check_speech_permission(true);
    }
    vs_rust_action_set_auto_transcribe(on ? true : false);
}

- (void)actionTranscribeLast:(id)sender {
    vs_rust_action_transcribe_last_recording();
}

- (void)actionOpenLastTranscript:(id)sender {
    vs_rust_action_open_last_transcript();
}

- (void)actionToggleSystemAudio:(id)sender {
    BOOL on = (self.sysAudioCheckbox.state == NSControlStateValueOn);
    vs_rust_action_set_capture_system_audio(on ? true : false);
}

- (void)actionToggleMic:(id)sender {
    BOOL on = (self.micCheckbox.state == NSControlStateValueOn);
    if (on) {
        vs_check_mic_permission(true);
    }
    vs_rust_action_set_capture_mic(on ? true : false);
    vs_rust_set_preview_monitor(self.settingsWindow.isVisible ? true : false);
}

- (void)actionAudioModeChanged:(id)sender {
    uint32_t mode = (self.audioModeSeg.selectedSegment == 1) ? VS_AUDIO_MODE_SEPARATE : VS_AUDIO_MODE_MIXED;
    vs_rust_action_set_audio_mode(mode);
}

- (void)actionFpsChanged:(id)sender {
    uint32_t fps = (self.fpsSeg.selectedSegment == 0) ? 30 : 60;
    vs_rust_action_set_fps(fps);
}

- (void)actionChooseFolder:(id)sender {
    VsUiSnapshot snap;
    vs_rust_get_snapshot(&snap);
    vs_choose_output_folder(snap.output_dir);
}

- (void)actionOpenFolder:(id)sender {
    vs_rust_action_open_recordings_folder();
}

- (void)actionOpenLastRecording:(id)sender {
    vs_rust_action_open_last_recording();
}

- (void)actionOpenScreenPrivacy:(id)sender {
    vs_open_privacy_settings(0);
}

- (void)actionOpenMicPrivacy:(id)sender {
    vs_open_privacy_settings(1);
}

- (void)actionOpenSpeechPrivacy:(id)sender {
    vs_open_privacy_settings(2);
}

- (void)actionQuit:(id)sender {
    [NSApp terminate:nil];
}

@end

// =========================================================================
// C Entrypoints
// =========================================================================

void vs_ui_run(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        g_app_controller = [[VsAppController alloc] init];
        app.delegate = g_app_controller;
        [app run];
    }
}

void vs_ui_notify_state_changed(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [g_app_controller refreshUiFromRust];
    });
}

void vs_internal_ui_set_sources(const VsSourceItem *items, uint32_t count) {
    [g_app_controller updateSources:items count:count];
}

void vs_internal_ui_set_mics(const VsMicItem *items, uint32_t count) {
    [g_app_controller updateMics:items count:count];
}
