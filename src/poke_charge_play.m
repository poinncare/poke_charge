#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>
#import <QuickLookUI/QuickLookUI.h>
#include <sys/stat.h>

static AudioDeviceID default_output_device(void) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) != noErr) {
        return kAudioObjectUnknown;
    }
    return device;
}

static NSString *output_only_device_uid(AudioDeviceID device) {
    if (device == kAudioObjectUnknown) {
        return nil;
    }

    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyStreams,
        kAudioDevicePropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &size) != noErr || size != 0) {
        return nil;
    }

    address.mScope = kAudioDevicePropertyScopeOutput;
    if (AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &size) != noErr || size == 0) {
        return nil;
    }

    address.mSelector = kAudioDevicePropertyDeviceUID;
    address.mScope = kAudioObjectPropertyScopeGlobal;
    CFStringRef uid = NULL;
    size = sizeof(uid);
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &uid) != noErr) {
        return nil;
    }
    return CFBridgingRelease(uid);
}

static NSString *built_in_output_uid(void) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size) != noErr || size == 0) {
        return nil;
    }

    NSMutableData *device_list = [NSMutableData dataWithLength:size];
    AudioDeviceID *devices = device_list.mutableBytes;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, devices) != noErr) {
        return nil;
    }

    address.mSelector = kAudioDevicePropertyTransportType;
    for (size_t index = 0; index < size / sizeof(*devices); index++) {
        UInt32 transport = 0;
        UInt32 transport_size = sizeof(transport);
        if (AudioObjectGetPropertyData(devices[index], &address, 0, NULL, &transport_size, &transport) == noErr &&
            transport == kAudioDeviceTransportTypeBuiltIn) {
            NSString *uid = output_only_device_uid(devices[index]);
            if (uid != nil) {
                return uid;
            }
        }
    }
    return nil;
}

static NSSound *load_sound(NSURL *url) {
    // Opening a duplex device such as BlackHole can prompt for microphone access.
    NSString *output_uid = output_only_device_uid(default_output_device());
    if (output_uid == nil) {
        output_uid = built_in_output_uid();
    }
    if (output_uid == nil) {
        fputs("poke-charge sound: no output-only device available; skipping sound\n", stderr);
        return nil;
    }

    NSSound *sound = [[NSSound alloc] initWithContentsOfURL:url byReference:NO];
    if (sound == nil) {
        fprintf(stderr, "poke-charge sound: cannot read %s\n", url.fileSystemRepresentation);
        exit(1);
    }
    sound.playbackDeviceIdentifier = output_uid;
    return sound;
}

@interface ChargeImageView : NSImageView
@end

@implementation ChargeImageView
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (void)mouseDown:(NSEvent *)event {
    [self.window orderOut:nil];
    [NSApp terminate:nil];
}
@end

static NSPanel *create_overlay(NSURL *url) {
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSPointInRect(NSEvent.mouseLocation, candidate.frame)) {
            screen = candidate;
            break;
        }
    }
    NSImage *image = [[NSImage alloc] initWithContentsOfURL:url];
    if (!screen || !image.isValid) {
        fprintf(stderr, "poke-charge: cannot display %s\n", url.fileSystemRepresentation);
        exit(1);
    }

    NSRect bounds = screen.visibleFrame;
    CGFloat side = fmin(480, floor(fmin(bounds.size.width, bounds.size.height) * 0.58));
    NSRect rect = NSMakeRect(round(NSMidX(bounds) - side / 2),
                             round(NSMidY(bounds) - side / 2), side, side);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.backgroundColor = NSColor.clearColor;
    panel.opaque = NO;
    panel.hasShadow = NO;
    panel.level = NSStatusWindowLevel;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient |
        NSWindowCollectionBehaviorIgnoresCycle;

    ChargeImageView *view = [[ChargeImageView alloc] initWithFrame:NSMakeRect(0, 0, side, side)];
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    view.imageFrameStyle = NSImageFrameNone;
    view.image = image;
    view.animates = YES;
    panel.contentView = view;
    return panel;
}

@interface ChargeEffect : NSObject <NSApplicationDelegate, NSSoundDelegate, QLPreviewPanelDataSource>
@property (nonatomic, strong) NSURL *imageURL;
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) NSSound *sound;
@property (nonatomic) BOOL quickLook;
@property (nonatomic) NSTimeInterval minimumDuration;
@property (nonatomic) BOOL previewElapsed;
@end

@implementation ChargeEffect
- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel {
    return self.quickLook;
}

- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel {
    panel.dataSource = self;
}

- (void)endPreviewPanelControl:(QLPreviewPanel *)panel {
    panel.dataSource = nil;
}

- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel {
    return 1;
}

- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index {
    return self.imageURL;
}

- (void)finishIfReady {
    // Keep the image visible until both the minimum duration and the sound have ended.
    if (self.previewElapsed && !self.sound) {
        [self.panel orderOut:nil];
        [NSApp terminate:nil];
    }
}

- (void)sound:(NSSound *)sound didFinishPlaying:(BOOL)finished {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!finished) {
            fputs("poke-charge sound: playback failed\n", stderr);
            exit(1);
        }
        self.sound = nil;
        [self finishIfReady];
    });
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    if (self.imageURL) {
        self.panel = self.quickLook ? [QLPreviewPanel sharedPreviewPanel] : create_overlay(self.imageURL);
        self.panel.hidesOnDeactivate = NO;
        self.panel.releasedWhenClosed = NO;
        if (self.quickLook) {
            [self.panel makeKeyAndOrderFront:nil];
        } else {
            [self.panel orderFrontRegardless];
        }
    }

    if (self.sound) {
        self.sound.delegate = self;
        if (![self.sound play]) {
            fputs("poke-charge sound: cannot start playback\n", stderr);
            exit(1);
        }
    }

    [NSTimer scheduledTimerWithTimeInterval:self.minimumDuration repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        self.previewElapsed = YES;
        [self finishIfReady];
    }];
}
@end

static NSURL *asset_url(const char *variable, const char *fallback) {
    const char *path = getenv(variable);
    if (!path || !*path) {
        path = fallback;
    }
    struct stat info;
    if (stat(path, &info) != 0 || !S_ISREG(info.st_mode) || access(path, R_OK) != 0) {
        fprintf(stderr, "poke-charge: expected a readable file at %s\n", path);
        exit(1);
    }
    return [NSURL fileURLWithFileSystemRepresentation:path isDirectory:NO relativeToURL:nil];
}

static NSTimeInterval preview_duration(void) {
    const char *value = getenv("POKE_CHARGE_PREVIEW_SECONDS");
    if (!value || !*value) {
        return 5;
    }
    char *end;
    double duration = strtod(value, &end);
    if (end == value || *end || !isfinite(duration) || duration < 0) {
        fputs("POKE_CHARGE_PREVIEW_SECONDS must be a non-negative number\n", stderr);
        exit(64);
    }
    return duration;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) ChargeEffect *effect = [ChargeEffect new];
        NSURL *soundURL;
        if (argc == 1) {
            const char *mode = getenv("POKE_CHARGE_MODE");
            effect.quickLook = mode && strcmp(mode, "quicklook") == 0;
            if (mode && *mode && !effect.quickLook && strcmp(mode, "overlay") != 0) {
                fputs("POKE_CHARGE_MODE must be overlay or quicklook\n", stderr);
                return 64;
            }
            effect.minimumDuration = preview_duration();
            effect.imageURL = asset_url("POKE_CHARGE_GIF", "qwe.gif");
            soundURL = asset_url("POKE_CHARGE_SOUND", "the-microsoft-sound.mp3");
        } else if (argc == 2) {
            // Keep the original audio-only command for existing callers.
            soundURL = [NSURL fileURLWithFileSystemRepresentation:argv[1] isDirectory:NO relativeToURL:nil];
        } else {
            fprintf(stderr, "Usage: %s [/path/to/sound]\n", argv[0]);
            return 64;
        }

        effect.sound = load_sound(soundURL);
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        app.delegate = effect;
        [app run];
    }
    return 0;
}
