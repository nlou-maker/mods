#import <Cocoa/Cocoa.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <ServiceManagement/ServiceManagement.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include "gesture.h"

// ---- Private macOS interfaces, looked up at run time so a missing one disables one feature, not the app ----
typedef struct { float x, y, vx, vy; } MTVector;
typedef struct {
    int frame; double timestamp;
    int identifier, state, fingerID, handID;
    MTVector normalized;
    float size; int pressure;
    float angle, majorAxis, minorAxis;
    MTVector absolute;
    int unknown[2]; float density;
} MTTouch;
_Static_assert(sizeof(MTTouch) == 96, "MTTouch layout");
typedef void *MTDevice;
typedef int (*MTCallback)(MTDevice, MTTouch *, int, double, int);

@interface NSObject (KeyboardBrightnessClient)
- (NSArray *)copyKeyboardBacklightIDs;
- (float)brightnessForKeyboard:(unsigned long long)keyboard;
- (BOOL)setBrightness:(float)value forKeyboard:(unsigned long long)keyboard;
@end

static void *sym(const char *framework, const char *name) {
    NSString *path = [NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%s.framework/%s", framework, framework];
    void *lib = dlopen(path.UTF8String, RTLD_LAZY);
    void *s = lib ? dlsym(lib, name) : NULL;
    if (!s) NSLog(@"Edges: %s is not available on this macOS", name);
    return s;
}

static float clamp01(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

// ---- The bar ----
@interface BarView : NSView
@property float level; // below 0 = no level, icon only
@property(strong) NSImage *icon;
@end
@implementation BarView
- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    [NSColor.windowBackgroundColor set];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:8 yRadius:8] fill];
    NSSize s = self.icon.size;
    CGFloat cx = self.level < 0 ? NSMidX(b) : 20;
    [self.icon drawInRect:NSMakeRect(cx - s.width / 2, NSMidY(b) - s.height / 2, s.width, s.height)
                 fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    if (self.level < 0) return;
    NSRect track = NSMakeRect(38, NSMidY(b) - 1.5, b.size.width - 52, 3);
    [NSColor.tertiaryLabelColor set];
    [[NSBezierPath bezierPathWithRoundedRect:track xRadius:1.5 yRadius:1.5] fill];
    track.size.width *= self.level;
    [NSColor.secondaryLabelColor set];
    [[NSBezierPath bezierPathWithRoundedRect:track xRadius:1.5 yRadius:1.5] fill];
}
@end

static NSPanel *panel;
static BarView *bar;

static void showBar(NSString *symbol, float level) {
    if (!panel) {
        panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 170, 30)
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        panel.level = NSStatusWindowLevel;
        panel.opaque = NO;
        panel.backgroundColor = NSColor.clearColor;
        panel.ignoresMouseEvents = YES;
        panel.hidesOnDeactivate = NO;
        panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        bar = [[BarView alloc] initWithFrame:NSMakeRect(0, 0, 170, 30)];
        panel.contentView = bar;
    }
    NSImageSymbolConfiguration *c = [[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular]
        configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.secondaryLabelColor]];
    bar.icon = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:c];
    bar.level = level;
    bar.needsDisplay = YES;
    NSRect v = NSScreen.screens.firstObject.visibleFrame;
    [panel setFrameOrigin:NSMakePoint(NSMaxX(v) - 170 - 10, NSMaxY(v) - 30 - 8)];
    [panel orderFrontRegardless];
    static int generation;
    int mine = ++generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (mine == generation) [panel orderOut:nil];
    });
}

// ---- Volume ----
static AudioObjectPropertyAddress outputProperty(AudioObjectPropertySelector s) {
    return (AudioObjectPropertyAddress){s, kAudioDevicePropertyScopeOutput, 0};
}
static AudioObjectID outputDevice(void) {
    AudioObjectPropertyAddress a = {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0};
    AudioObjectID d = 0; UInt32 size = sizeof d;
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &d);
    return d;
}
static float getVolume(void) { // below 0 = this output has no volume control
    AudioObjectPropertyAddress a = outputProperty(kAudioHardwareServiceDeviceProperty_VirtualMainVolume);
    Float32 v = -1; UInt32 size = sizeof v;
    return AudioObjectGetPropertyData(outputDevice(), &a, 0, NULL, &size, &v) == noErr ? v : -1;
}
static void setVolume(Float32 v) {
    AudioObjectPropertyAddress a = outputProperty(kAudioHardwareServiceDeviceProperty_VirtualMainVolume);
    AudioObjectSetPropertyData(outputDevice(), &a, 0, NULL, sizeof v, &v);
}
static BOOL getMute(UInt32 *m) {
    AudioObjectPropertyAddress a = outputProperty(kAudioDevicePropertyMute);
    UInt32 size = sizeof *m;
    return AudioObjectGetPropertyData(outputDevice(), &a, 0, NULL, &size, m) == noErr;
}
static BOOL setMute(UInt32 m) {
    AudioObjectPropertyAddress a = outputProperty(kAudioDevicePropertyMute);
    return AudioObjectSetPropertyData(outputDevice(), &a, 0, NULL, sizeof m, &m) == noErr;
}
static void showVolume(void) {
    UInt32 m = 0; getMute(&m);
    float v = getVolume();
    BOOL silent = m || v == 0;
    showBar(silent ? @"speaker.slash" : @"speaker.wave.2", silent ? 0 : clamp01(v));
}
static void toggleMute(void) {
    UInt32 m = 0;
    if (!getMute(&m) || !setMute(!m)) { // some outputs have no mute switch, so drop to zero and back
        static float before = 0.3f;
        float v = getVolume();
        if (v < 0) return;
        if (v > 0) before = v;
        setVolume(v > 0 ? 0 : before);
    }
    showVolume();
}

// ---- Screen brightness ----
static BOOL builtInScreen(CGDirectDisplayID *out) {
    CGDirectDisplayID ids[16]; uint32_t n = 0;
    CGGetActiveDisplayList(16, ids, &n);
    for (uint32_t i = 0; i < n; i++) if (CGDisplayIsBuiltin(ids[i])) { *out = ids[i]; return YES; }
    return NO;
}
static float getScreen(void) {
    static int (*get)(CGDirectDisplayID, float *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ get = sym("DisplayServices", "DisplayServicesGetBrightness"); });
    CGDirectDisplayID d; float v = -1;
    return get && builtInScreen(&d) && get(d, &v) == 0 ? v : -1;
}
static void setScreen(float v) {
    static int (*set)(CGDirectDisplayID, float);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ set = sym("DisplayServices", "DisplayServicesSetBrightness"); });
    CGDirectDisplayID d;
    if (set && builtInScreen(&d)) set(d, v);
}

// ---- Keyboard light ----
static id keyboardClient(unsigned long long *keyboard) {
    static id client; static unsigned long long first;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY);
        id c = [NSClassFromString(@"KeyboardBrightnessClient") new];
        if (![c respondsToSelector:@selector(copyKeyboardBacklightIDs)] || ![c respondsToSelector:@selector(brightnessForKeyboard:)]
            || ![c respondsToSelector:@selector(setBrightness:forKeyboard:)]) { NSLog(@"Edges: keyboard light is not available on this macOS"); return; }
        NSArray *ids = [c copyKeyboardBacklightIDs];
        if (ids.count) { client = c; first = [ids.firstObject unsignedLongLongValue]; }
    });
    *keyboard = first;
    return client;
}
static float getKeys(void) {
    unsigned long long k; id c = keyboardClient(&k);
    return c ? [c brightnessForKeyboard:k] : -1;
}
static void setKeys(float v) {
    unsigned long long k; id c = keyboardClient(&k);
    [c setBrightness:v forKeyboard:k];
}

// ---- Media ----
static void playPause(void) {
    for (int state = 0xa; state <= 0xb; state++) { // key down, key up
        NSEvent *e = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint modifierFlags:state << 8 timestamp:0
            windowNumber:0 context:nil subtype:8 data1:(16 << 16) | (state << 8) data2:-1]; // 16 = NX_KEYTYPE_PLAY
        CGEventPost(kCGHIDEventTap, e.CGEvent);
    }
    showBar(@"playpause", -1);
}

static void zoom(int direction) {
    // Command-plus / Command-minus, understood by most apps
    for (int down = 1; down >= 0; down--) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, direction > 0 ? 24 : 27, down);
        CGEventSetFlags(e, kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    }
    showBar(direction > 0 ? @"plus.magnifyingglass" : @"minus.magnifyingglass", -1);
}

// ---- Turning gestures into actions (main thread) ----
static _Atomic double holdScrollUntil, dropClicksUntil;
static CGPoint anchor;
static float value, travel;

static double uptime(void) { return NSProcessInfo.processInfo.systemUptime; }

static void handle(Event e) {
    if (e.kind == E_DOUBLE) { e.corner == C_TOP ? toggleMute() : playPause(); return; }
    if (e.kind == E_BEGIN) {
        CGEventRef now = CGEventCreate(NULL);
        anchor = CGEventGetLocation(now);
        CFRelease(now);
        CGAssociateMouseAndMouseCursorPosition(false); // keep the pointer still while sliding
        travel = 0;
        value = e.mode == M_VOLUME ? getVolume() : e.mode == M_SCREEN ? getScreen() : e.mode == M_KEYS ? getKeys() : 0;
        return;
    }
    if (e.kind == E_END) { CGAssociateMouseAndMouseCursorPosition(true); return; }
    if (e.kind != E_SLIDE) return;
    CGWarpMouseCursorPosition(anchor);
    if (e.mode == M_ZOOM) {
        travel += e.delta;
        while (fabsf(travel) >= 0.1f) { int d = travel > 0 ? 1 : -1; zoom(d); travel -= d * 0.1f; }
        return;
    }
    if (value < 0 || e.delta == 0) return; // this Mac or output can't do it
    value = clamp01(value + e.delta * 1.2f);
    if (e.mode == M_VOLUME) {
        UInt32 m = 0;
        if (value > 0 && getMute(&m) && m) setMute(0);
        setVolume(value);
        showVolume();
    } else if (e.mode == M_SCREEN) {
        setScreen(value);
        showBar(@"sun.max", value);
    } else {
        setKeys(value);
        showBar(@"keyboard", value);
    }
}

static int onTouches(MTDevice device, MTTouch *touches, int count, double timestamp, int frame) {
    static Gesture g; // only ever touched on the trackpad's own thread
    Touch t[16]; int n = 0;
    for (int i = 0; i < count && n < 16; i++)
        if (touches[i].state >= 3 && touches[i].state <= 5) // finger is down
            t[n++] = (Touch){touches[i].identifier, touches[i].normalized.x, touches[i].normalized.y};
    Event e = gestureStep(&g, t, n, timestamp);
    if (e.kind == E_NONE) return 0;
    if (e.kind == E_TAP || e.kind == E_DOUBLE) dropClicksUntil = uptime() + 0.35; // tap-to-click would click under the pointer
    if (e.kind == E_BEGIN || e.kind == E_SLIDE || e.kind == E_END) holdScrollUntil = uptime() + 0.4;
    dispatch_async(dispatch_get_main_queue(), ^{ handle(e); });
    return 0;
}

static CFMachPortRef tap;
static CGEventRef onEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
    static BOOL droppedDown;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) { CGEventTapEnable(tap, true); return event; }
    if (type == kCGEventScrollWheel) return uptime() < holdScrollUntil ? NULL : event;
    if (type == kCGEventLeftMouseDown) { droppedDown = uptime() < dropClicksUntil; return droppedDown ? NULL : event; }
    if (type == kCGEventLeftMouseUp && droppedDown) { droppedDown = NO; return NULL; }
    return event;
}

static void startTrackpad(void) {
    // shortcut: built-in trackpad only, use MTDeviceCreateList if a Magic Trackpad is added
    static MTDevice device;
    MTDevice (*create)(void) = sym("MultitouchSupport", "MTDeviceCreateDefault");
    void (*listen)(MTDevice, MTCallback) = sym("MultitouchSupport", "MTRegisterContactFrameCallback");
    int (*start)(MTDevice, int) = sym("MultitouchSupport", "MTDeviceStart");
    int (*stop)(MTDevice) = sym("MultitouchSupport", "MTDeviceStop");
    if (!create || !listen || !start || !stop) return;
    if (device) stop(device);
    else if ((device = create())) listen(device, onTouches);
    if (device) start(device, 0);
}

@interface App : NSObject <NSApplicationDelegate>
@property(strong) NSStatusItem *item;
@end
@implementation App
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.item.button.image = [NSImage imageWithSystemSymbolName:@"rectangle" accessibilityDescription:@"Edges"];
    NSMenu *menu = [NSMenu new];
    NSMenuItem *login = [menu addItemWithTitle:@"Open at Login" action:@selector(toggleLogin:) keyEquivalent:@""];
    login.target = self;
    login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
    [menu addItemWithTitle:@"Quit Edges" action:@selector(terminate:) keyEquivalent:@"q"];
    self.item.menu = menu;
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES});
    [self startWhenAllowed];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *w) { if (tap) startTrackpad(); }];
}
- (void)startWhenAllowed {
    if (AXIsProcessTrusted()) tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
        CGEventMaskBit(kCGEventScrollWheel) | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp), onEvent, NULL);
    if (!tap) { [self performSelector:@selector(startWhenAllowed) withObject:nil afterDelay:2]; return; }
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CFRelease(source);
    startTrackpad();
}
- (void)toggleLogin:(NSMenuItem *)item {
    SMAppService *s = SMAppService.mainAppService;
    NSError *error;
    if (!(item.state ? [s unregisterAndReturnError:&error] : [s registerAndReturnError:&error])) NSLog(@"Edges: %@", error);
    item.state = s.status == SMAppServiceStatusEnabled;
}
@end

int main(void) {
    @autoreleasepool {
        static App *delegate;
        delegate = [App new];
        NSApplication.sharedApplication.delegate = delegate;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp run];
    }
}
