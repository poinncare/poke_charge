#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>

@interface Playback : NSObject <NSSoundDelegate>
@property (nonatomic) BOOL finishedSuccessfully;
@end

@implementation Playback
- (void)sound:(NSSound *)sound didFinishPlaying:(BOOL)finished {
    self.finishedSuccessfully = finished;
    CFRunLoopStop(CFRunLoopGetMain());
}
@end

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

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "Usage: %s /path/to/sound\n", argv[0]);
            return 64;
        }

        // Opening a duplex device such as BlackHole can prompt for microphone access.
        NSString *output_uid = output_only_device_uid(default_output_device());
        if (output_uid == nil) {
            output_uid = built_in_output_uid();
        }
        if (output_uid == nil) {
            fputs("poke-charge sound: no output-only audio device available; skipping sound\n", stderr);
            return 0;
        }

        NSURL *url = [NSURL fileURLWithFileSystemRepresentation:argv[1] isDirectory:NO relativeToURL:nil];
        NSSound *sound = [[NSSound alloc] initWithContentsOfURL:url byReference:NO];
        if (sound == nil) {
            fprintf(stderr, "poke-charge sound: cannot read %s\n", argv[1]);
            return 1;
        }

        Playback *playback = [Playback new];
        sound.delegate = playback;
        sound.playbackDeviceIdentifier = output_uid;
        if (![sound play]) {
            fprintf(stderr, "poke-charge sound: cannot play %s\n", argv[1]);
            return 1;
        }

        CFRunLoopRun();
        if (!playback.finishedSuccessfully) {
            [sound stop];
            fprintf(stderr, "poke-charge sound: playback failed for %s\n", argv[1]);
            return 1;
        }
        return 0;
    }
}
