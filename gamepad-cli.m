//
//  gamepad-cli.m
//  VibePad CLI — Gamepad-to-keyboard controller for Claude Code
//  Bilingual: 中文 / English
//
//  Compile: make
//  Run:     ./gamepad-cli [--lang zh|en]
//

#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>
#import <signal.h>
#import <unistd.h>

// MARK: - Private CGS API for space switching
//
// macOS provides no public API to switch Mission Control spaces. Synthetic
// Ctrl+arrow / trackpad swipe events are filtered out by WindowServer's
// "trusted input only" policy. The only reliable path is the SkyLight /
// CoreGraphics private connection API, used by AeroSpace, yabai, etc.
typedef int CGSConnectionID;
extern CGSConnectionID CGSMainConnectionID(void);
extern CFArrayRef CGSCopyManagedDisplaySpaces(CGSConnectionID cid);
extern CGError CGSManagedDisplaySetCurrentSpace(CGSConnectionID cid,
                                                CFStringRef display,
                                                uint64_t space);

// direction: -1 = previous space, +1 = next space.
static void switchSpace(int direction) {
    CGSConnectionID cid = CGSMainConnectionID();
    CFArrayRef displays = CGSCopyManagedDisplaySpaces(cid);
    if (!displays) return;

    for (CFIndex i = 0; i < CFArrayGetCount(displays); i++) {
        CFDictionaryRef d = (CFDictionaryRef)CFArrayGetValueAtIndex(displays, i);
        CFStringRef dispID = (CFStringRef)CFDictionaryGetValue(d, CFSTR("Display Identifier"));
        CFArrayRef spaces  = (CFArrayRef)CFDictionaryGetValue(d, CFSTR("Spaces"));
        CFDictionaryRef cur = (CFDictionaryRef)CFDictionaryGetValue(d, CFSTR("Current Space"));
        if (!dispID || !spaces || !cur) continue;

        uint64_t curID = 0;
        CFNumberRef curNum = (CFNumberRef)CFDictionaryGetValue(cur, CFSTR("ManagedSpaceID"));
        if (curNum) CFNumberGetValue(curNum, kCFNumberSInt64Type, &curID);

        CFIndex idx = -1;
        CFIndex count = CFArrayGetCount(spaces);
        for (CFIndex j = 0; j < count; j++) {
            CFDictionaryRef sp = (CFDictionaryRef)CFArrayGetValueAtIndex(spaces, j);
            CFNumberRef idNum = (CFNumberRef)CFDictionaryGetValue(sp, CFSTR("ManagedSpaceID"));
            uint64_t spID = 0;
            if (idNum) CFNumberGetValue(idNum, kCFNumberSInt64Type, &spID);
            if (spID == curID) { idx = j; break; }
        }
        if (idx < 0) continue;

        CFIndex target = idx + direction;
        if (target < 0 || target >= count) continue; // no wrap

        CFDictionaryRef tsp = (CFDictionaryRef)CFArrayGetValueAtIndex(spaces, target);
        CFNumberRef targetIDNum = (CFNumberRef)CFDictionaryGetValue(tsp, CFSTR("ManagedSpaceID"));
        uint64_t targetID = 0;
        if (targetIDNum) CFNumberGetValue(targetIDNum, kCFNumberSInt64Type, &targetID);
        if (targetID == 0) continue;

        CGSManagedDisplaySetCurrentSpace(cid, dispID, targetID);
    }
    CFRelease(displays);
}

// Launch Mission Control or App Expose via /usr/bin/open. This is the only
// reliable way to trigger these UIs programmatically on macOS 14+ — synthetic
// keyboard events (even with HID source + real modifier events) are filtered
// by WindowServer for Mission Control shortcuts.
//   frontmostOnly: NO  → Mission Control (all windows, all spaces)
//                  YES → App Expose (current app's windows only)
static void launchMissionControl(BOOL frontmostOnly) {
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/open";
    if (frontmostOnly) {
        task.arguments = @[@"-a", @"Mission Control", @"--args", @"-frontmost"];
    } else {
        task.arguments = @[@"-a", @"Mission Control"];
    }
    @try { [task launch]; } @catch (NSException *e) {
        NSLog(@"[gamepad-cli] Mission Control launch failed: %@", e.reason);
    }
}

// MARK: - Language / Locale

typedef NS_ENUM(NSInteger, Language) { LangAuto, LangChinese, LangEnglish };

static Language currentLang = LangAuto;

static Language detectLanguage(int argc, char *argv[]) {
    // Check --lang flag
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--lang") == 0 && i + 1 < argc) {
            if (strncmp(argv[i + 1], "zh", 2) == 0) return LangChinese;
            if (strncmp(argv[i + 1], "en", 2) == 0) return LangEnglish;
        }
    }
    // Check LANG env var
    const char *lang = getenv("LANG");
    if (lang && strncmp(lang, "zh", 2) == 0) return LangChinese;
    return LangEnglish;
}

static BOOL isChinese(void) { return currentLang == LangChinese; }

static NSString *loc(NSString *zh, NSString *en) {
    return isChinese() ? zh : en;
}

static BOOL g_verbose = YES;
#define VLog(...) do { if (g_verbose) NSLog(__VA_ARGS__); } while(0)

// MARK: - Key Code Map

static CGKeyCode keyCodeForName(NSString *name) {
    static NSDictionary<NSString *, NSNumber *> *map = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"a": @0x00, @"b": @0x0B, @"c": @0x08, @"d": @0x02, @"e": @0x0E,
            @"f": @0x03, @"g": @0x05, @"h": @0x04, @"i": @0x22, @"j": @0x26,
            @"k": @0x28, @"l": @0x25, @"m": @0x2E, @"n": @0x2D, @"o": @0x1F,
            @"p": @0x23, @"q": @0x0C, @"r": @0x0F, @"s": @0x01, @"t": @0x11,
            @"u": @0x20, @"v": @0x09, @"w": @0x0D, @"x": @0x07, @"y": @0x10,
            @"z": @0x06,
            @"0": @0x1D, @"1": @0x12, @"2": @0x13, @"3": @0x14, @"4": @0x15,
            @"5": @0x17, @"6": @0x16, @"7": @0x1A, @"8": @0x1C, @"9": @0x19,
            @"return": @0x24, @"escape": @0x35, @"space": @0x31,
            @"tab": @0x30, @"delete": @0x33, @"forwardDelete": @0x75,
            @"upArrow": @0x7E, @"downArrow": @0x7D,
            @"leftArrow": @0x7B, @"rightArrow": @0x7C,
            @"grave": @0x32, @"minus": @0x1B, @"equal": @0x18,
            @"leftBracket": @0x21, @"rightBracket": @0x1E, @"backslash": @0x2A,
            @"semicolon": @0x29, @"quote": @0x27, @"comma": @0x2B,
            @"period": @0x2F, @"slash": @0x2C,
            @"f1": @0x7A, @"f2": @0x78, @"f3": @0x63, @"f4": @0x76,
            @"f5": @0x60, @"f6": @0x61, @"f7": @0x62, @"f8": @0x64,
            @"f9": @0x65, @"f10": @0x6D, @"f11": @0x67, @"f12": @0x6F,
            @"home": @0x73, @"end": @0x77,
            @"pageUp": @0x74, @"pageDown": @0x79,
        };
    });
    return [map[name] unsignedShortValue];
}

static CGKeyCode modifierKeyCode(NSString *mod) {
    static NSDictionary<NSString *, NSNumber *> *map = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"command": @0x37, @"shift": @0x38, @"option": @0x3A, @"control": @0x3B,
            @"rightCommand": @0x36, @"rightShift": @0x3C, @"rightOption": @0x3D, @"rightControl": @0x3E,
        };
    });
    return [map[mod] unsignedShortValue];
}

static CGEventFlags flagsForModifiers(NSArray<NSString *> *mods) {
    CGEventFlags flags = 0;
    for (NSString *m in mods) {
        if ([m isEqualToString:@"command"] || [m isEqualToString:@"rightCommand"]) flags |= kCGEventFlagMaskCommand;
        else if ([m isEqualToString:@"shift"] || [m isEqualToString:@"rightShift"]) flags |= kCGEventFlagMaskShift;
        else if ([m isEqualToString:@"option"] || [m isEqualToString:@"rightOption"]) flags |= kCGEventFlagMaskAlternate;
        else if ([m isEqualToString:@"control"] || [m isEqualToString:@"rightControl"]) flags |= kCGEventFlagMaskControl;
    }
    return flags;
}

static void postModifierCombo(NSArray<NSString *> *mods) {
    CGEventFlags flags = flagsForModifiers(mods);
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, 0, true);
    if (!down) return;
    CGEventSetType(down, kCGEventFlagsChanged);
    CGEventSetFlags(down, flags);
    CGEventPost(kCGHIDEventTap, down);
    CFRelease(down);

    CGEventRef up = CGEventCreateKeyboardEvent(NULL, 0, true);
    if (!up) return;
    CGEventSetType(up, kCGEventFlagsChanged);
    CGEventSetFlags(up, 0);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(up);
}

static void holdModifiersCombined(NSArray<NSString *> *mods) {
    CGEventFlags flags = flagsForModifiers(mods);
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, true);
    if (!e) return;
    CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static void releaseModifiersCombined(void) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, false);
    if (!e) return;
    CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, 0);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

// MARK: - Keyboard Helpers

static void postKeystrokeKeyMods(NSString *key, NSArray<NSString *> *mods) {
    CGKeyCode kc = keyCodeForName(key);
    if (kc == 0) { NSLog(@"[gamepad-cli] %@: %@", loc(@"未知按键", @"Unknown key"), key); return; }
    CGEventFlags flags = mods ? flagsForModifiers(mods) : 0;
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, kc, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, kc, false);
    if (!down || !up) return;
    CGEventSetFlags(down, flags);
    CGEventSetFlags(up, flags);
    CGEventPost(kCGHIDEventTap, down);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(down); CFRelease(up);
}

static void postKeystrokeV(NSString *key) { postKeystrokeKeyMods(key, nil); }

// Like postKeystrokeKeyMods but ALSO emits real kCGEventFlagsChanged events for
// every modifier (press modifiers → keystroke → release modifiers). Required
// for macOS system shortcuts (Mission Control, space switching) that inspect
// the physical modifier key state, not just the flags on the key event.
//
// Two extra ingredients matter for Mission Control specifically:
//   1. An explicit kCGEventSourceStateHIDSystemState source — makes synthetic
//      events look like physical HID input.
//   2. A short usleep between modifier press and the key event — gives the
//      WindowServer time to register the modifier state before the arrow key
//      lands. Without it macOS often drops the combo on the floor.
static void postKeystrokeRealMods(NSString *key, NSArray<NSString *> *mods) {
    CGKeyCode kc = keyCodeForName(key);
    if (kc == 0) { NSLog(@"[gamepad-cli] %@: %@", loc(@"未知按键", @"Unknown key"), key); return; }
    CGEventFlags fullFlags = flagsForModifiers(mods);
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);

    CGEventFlags cum = 0;
    for (NSString *m in mods) {
        CGKeyCode modKC = modifierKeyCode(m);
        if (modKC == 0) continue;
        cum |= flagsForModifiers(@[m]);
        CGEventRef e = CGEventCreateKeyboardEvent(src, modKC, true);
        if (!e) continue;
        CGEventSetType(e, kCGEventFlagsChanged);
        CGEventSetFlags(e, cum);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    }

    usleep(15000);

    CGEventRef down = CGEventCreateKeyboardEvent(src, kc, true);
    if (down) {
        CGEventSetFlags(down, fullFlags);
        CGEventPost(kCGHIDEventTap, down);
        CFRelease(down);
    }

    usleep(15000);

    CGEventRef up = CGEventCreateKeyboardEvent(src, kc, false);
    if (up) {
        CGEventSetFlags(up, fullFlags);
        CGEventPost(kCGHIDEventTap, up);
        CFRelease(up);
    }

    usleep(15000);

    for (NSString *m in mods.reverseObjectEnumerator) {
        CGKeyCode modKC = modifierKeyCode(m);
        if (modKC == 0) continue;
        cum &= ~flagsForModifiers(@[m]);
        CGEventRef e = CGEventCreateKeyboardEvent(src, modKC, false);
        if (!e) continue;
        CGEventSetType(e, kCGEventFlagsChanged);
        CGEventSetFlags(e, cum);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    }

    if (src) CFRelease(src);
}

static void postKeyEvent(CGKeyCode kc, BOOL keyDown) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, kc, keyDown);
    if (!e) return;
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static void holdModifier(NSString *mod) {
    CGKeyCode kc = modifierKeyCode(mod);
    if (kc == 0) return;
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, kc, true);
    if (!e) return;
    CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, flagsForModifiers(@[mod]));
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static void releaseModifier(NSString *mod) {
    CGKeyCode kc = modifierKeyCode(mod);
    if (kc == 0) return;
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, kc, false);
    if (!e) return;
    CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, 0);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

static void releaseAllModifiers(void) {
    NSArray<NSString *> *all = @[@"command",@"shift",@"option",@"control",
                                  @"rightCommand",@"rightShift",@"rightOption",@"rightControl"];
    for (NSString *m in all) {
        CGKeyCode kc = modifierKeyCode(m);
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, kc, false);
        if (!e) continue;
        CGEventSetType(e, kCGEventFlagsChanged);
        CGEventSetFlags(e, 0);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    }
}

static void postScrollWheel(int32_t dx, int32_t dy) {
    CGEventRef e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, dy, dx, 0);
    if (!e) return;
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

// Emit a burst of pixel-unit horizontal scroll events that mimics a real
// trackpad two-finger swipe. Three field tweaks beyond a plain scroll wheel
// event are needed for the Dock's space-switch handler to pick this up and
// animate the transition:
//
//   field 99  = kCGScrollWheelEventScrollPhase   (began → changed → ended)
//   field 123 = kCGScrollWheelEventMomentumPhase (kept at 0 / none)
//   field 88  = kCGScrollWheelEventIsContinuous  (1 = trackpad-style, not wheel-tick)
//
// Without field 88 the Dock treats the burst as discrete mouse-wheel ticks
// and ignores it for space switching, even if phase is set correctly.
//
// stepX/stepY: per-frame pixel delta (sign = direction).
static void postSwipeBurst(int32_t stepX, int32_t stepY) {
    const int frames = 30;
    const int64_t kPhaseBegan   = 1;
    const int64_t kPhaseChanged = 2;
    const int64_t kPhaseEnded   = 4;

    for (int i = 0; i < frames; i++) {
        CGEventRef e = CGEventCreateScrollWheelEvent2(
            NULL, kCGScrollEventUnitPixel, 2, stepY, stepX, 0);
        if (!e) continue;
        int64_t phase = (i == 0) ? kPhaseBegan
                       : (i == frames - 1) ? kPhaseEnded
                       : kPhaseChanged;
        CGEventSetIntegerValueField(e, 99,  phase);
        CGEventSetIntegerValueField(e, 123, 0);
        CGEventSetIntegerValueField(e, 88,  1); // continuous (trackpad) flag
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        usleep(6000);
    }
}

static void postMouseMoveCGFloat(CGFloat dx, CGFloat dy) {
    CGEventRef dummy = CGEventCreate(NULL);
    if (!dummy) return;
    CGPoint pos = CGEventGetLocation(dummy);
    CFRelease(dummy);
    CGWarpMouseCursorPosition(CGPointMake(pos.x + dx, pos.y - dy));
}

static void postMouseClick(CGMouseButton button) {
    CGEventRef dummy = CGEventCreate(NULL);
    if (!dummy) return;
    CGPoint pos = CGEventGetLocation(dummy);
    CFRelease(dummy);

    CGEventType downType = (button == kCGMouseButtonRight) ? kCGEventRightMouseDown : kCGEventLeftMouseDown;
    CGEventType upType = (button == kCGMouseButtonRight) ? kCGEventRightMouseUp : kCGEventLeftMouseUp;

    CGEventRef down = CGEventCreateMouseEvent(NULL, downType, pos, button);
    CGEventRef up = CGEventCreateMouseEvent(NULL, upType, pos, button);
    if (down) { CGEventPost(kCGHIDEventTap, down); CFRelease(down); }
    if (up)   { CGEventPost(kCGHIDEventTap, up);   CFRelease(up); }
}

static void typeTextHelper(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar ch = [text characterAtIndex:i];
        if (ch == '\n') { postKeystrokeV(@"return"); }
        else if (ch == ' ') { postKeystrokeV(@"space"); }
        else if (ch == '/') { postKeystrokeV(@"slash"); }
        else if (ch >= 'a' && ch <= 'z') { postKeystrokeV([NSString stringWithCharacters:&ch length:1]); }
        else if (ch >= '0' && ch <= '9') { postKeystrokeV([NSString stringWithCharacters:&ch length:1]); }
    }
}

// MARK: - Button Enum

typedef NS_ENUM(NSInteger, GPButton) {
    GPButtonA, GPButtonB, GPButtonX, GPButtonY,
    GPButtonDpadUp, GPButtonDpadDown, GPButtonDpadLeft, GPButtonDpadRight,
    GPButtonLeftShoulder, GPButtonRightShoulder,
    GPButtonLeftTrigger, GPButtonRightTrigger,
    GPButtonLeftThumbstick, GPButtonRightThumbstick,
    GPButtonMenu, GPButtonOptions,
};

// MARK: - Button Labels (bilingual)

static NSString *labelFor(GPButton btn) {
    switch (btn) {
        case GPButtonA:      return loc(@"确认 (Enter)",        @"Accept (Enter)");
        case GPButtonB:      return loc(@"取消 (Escape)",       @"Cancel (Escape)");
        case GPButtonX:      return loc(@"中断 (Ctrl+C)",       @"Interrupt (Ctrl+C)");
        case GPButtonY:      return loc(@"粘贴 (Cmd+V)",        @"Paste (Cmd+V)");
        case GPButtonDpadUp:    return loc(@"上方向键 (↑)",         @"Arrow Up (↑)");
        case GPButtonDpadDown:  return loc(@"下方向键 (↓)",         @"Arrow Down (↓)");
        case GPButtonDpadLeft:  return loc(@"左方向键 (←)",         @"Arrow Left (←)");
        case GPButtonDpadRight: return loc(@"右方向键 (→)",         @"Arrow Right (→)");
        case GPButtonRightShoulder: return loc(@"R (桌面/调度层)", @"R (Space/MC Layer)");
        case GPButtonLeftTrigger:   return loc(@"语音 (按住 Fn+Option)", @"Voice (Hold Fn+Option)");
        case GPButtonRightTrigger:  return loc(@"提交 (Enter)",        @"Submit (Enter)");
        case GPButtonLeftThumbstick:  return loc(@"左键点击 (L3)",    @"Left Click (L3)");
        case GPButtonRightThumbstick: return loc(@"右键点击 (R3)",   @"Right Click (R3)");
        case GPButtonMenu:    return loc(@"斜杠命令 (/)",        @"Slash Command (/)");
        case GPButtonOptions: return loc(@"清空对话 (/clear)",    @"Clear Chat (/clear)");
        default: return @"";
    }
}

static NSString *l1LabelFor(GPButton btn) {
    switch (btn) {
        case GPButtonY:      return loc(@"L+Y → 复制 (Cmd+C)",       @"L+Y → Copy (Cmd+C)");
        case GPButtonB:      return loc(@"L+B → 删除 (Delete)",      @"L+B → Delete");
        case GPButtonDpadLeft:  return loc(@"L+← → 上一标签 (Cmd+Shift+[)", @"L+← → Prev Tab (Cmd+Shift+[)");
        case GPButtonDpadRight: return loc(@"L+→ → 下一标签 (Cmd+Shift+])", @"L+→ → Next Tab (Cmd+Shift+])");
        case GPButtonDpadUp:    return loc(@"L+↑ → 关闭标签 (Cmd+W)",  @"L+↑ → Close Tab (Cmd+W)");
        case GPButtonDpadDown:  return loc(@"L+↓ → 新建标签 (Cmd+T)",  @"L+↓ → New Tab (Cmd+T)");
        case GPButtonLeftThumbstick:  return loc(@"L+L3 → 左键点击",     @"L+L3 → Left Click");
        case GPButtonRightThumbstick: return loc(@"L+R3 → 右键点击",     @"L+R3 → Right Click");
        default: return @"";
    }
}

static NSString *rLabelFor(GPButton btn) {
    switch (btn) {
        case GPButtonDpadUp:    return loc(@"R+↑ → 调度中心 (Mission Control)", @"R+↑ → Mission Control");
        case GPButtonDpadDown:  return loc(@"R+↓ → 应用窗口 (App Exposé)",  @"R+↓ → App Windows (Exposé)");
        case GPButtonDpadLeft:  return loc(@"R+← → 上一桌面",  @"R+← → Prev Desktop");
        case GPButtonDpadRight: return loc(@"R+→ → 下一桌面",  @"R+→ → Next Desktop");
        default: return @"";
    }
}

// MARK: - GamepadRunner

@interface GamepadRunner : NSObject
- (void)start;
- (void)setupController:(GCController *)gc;
- (void)teardownController;
- (void)startPolling;
- (void)pollSticksAndTriggers;
- (void)applyRadialDeadzone:(float)x y:(float)y outX:(float *)ox outY:(float *)oy;
- (void)handleButton:(GPButton)button pressed:(BOOL)pressed;
- (void)fireBaseAction:(GPButton)button;
- (void)fireL1Action:(GPButton)button;
- (void)fireStickyTabWithShift:(BOOL)shift;
- (void)startRepeat:(GPButton)button;
- (void)releaseStickyModifiers;
- (void)tickRepeat;
- (void)handleScrollX:(float)x y:(float)y;
- (void)handleL1LeftStick:(float)x now:(CFAbsoluteTime)now;
- (void)handleCursor:(float)x y:(float)y;
- (void)printBanner;
@end

@implementation GamepadRunner {
    GCController *_controller;
    NSTimer *_pollTimer, *_repeatTimer;
    NSMutableSet<NSString *> *_stickyModsHeld;
    NSMutableDictionary<NSNumber *, NSNumber *> *_heldRepeats;
    BOOL _l1Held, _rHeld, _leftTriggerPressed, _rightTriggerPressed;
    BOOL _l1StickLeftActive, _l1StickRightActive;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _stickyModsHeld = [NSMutableSet set];
        _heldRepeats = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)start {
    GCController.shouldMonitorBackgroundEvents = YES;

    [GCController startWirelessControllerDiscoveryWithCompletionHandler:^{
        NSLog(@"[gamepad-cli] %@", loc(@"无线手柄搜索完成", @"Wireless discovery complete"));
    }];

    [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidConnectNotification
                                                       object:nil queue:[NSOperationQueue mainQueue]
                                                   usingBlock:^(NSNotification *note) {
        GCController *gc = note.object;
        if ([gc isKindOfClass:[GCController class]]) [self setupController:gc];
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidDisconnectNotification
                                                       object:nil queue:[NSOperationQueue mainQueue]
                                                   usingBlock:^(NSNotification *note) {
        GCController *gc = note.object;
        if ([gc isKindOfClass:[GCController class]] && gc == self->_controller) [self teardownController];
    }];

    NSArray<GCController *> *existing = [GCController controllers];
    if (existing.count > 0) {
        [self setupController:existing.firstObject];
    } else {
        [self printBanner];
    }
}

- (void)setupController:(GCController *)gc {
    if (_controller) [self teardownController];
    _controller = gc;
    NSLog(@"[gamepad-cli] %@: %@", loc(@"已连接", @"Connected"), gc.vendorName ?: @"Unknown Controller");

    GCExtendedGamepad *gp = gc.extendedGamepad;
    if (!gp) {
        NSLog(@"[gamepad-cli] %@", loc(@"警告：没有扩展手柄配置文件", @"WARNING: No extended gamepad profile"));
        return;
    }

    gp.buttonA.pressedChangedHandler       = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonA pressed:p]; };
    gp.buttonB.pressedChangedHandler       = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonB pressed:p]; };
    gp.buttonX.pressedChangedHandler       = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonX pressed:p]; };
    gp.buttonY.pressedChangedHandler       = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonY pressed:p]; };
    gp.leftShoulder.pressedChangedHandler  = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonLeftShoulder pressed:p]; };
    gp.rightShoulder.pressedChangedHandler = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonRightShoulder pressed:p]; };
    gp.leftThumbstickButton.pressedChangedHandler  = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonLeftThumbstick pressed:p]; };
    gp.rightThumbstickButton.pressedChangedHandler = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonRightThumbstick pressed:p]; };
    gp.buttonMenu.pressedChangedHandler    = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonMenu pressed:p]; };
    gp.buttonOptions.pressedChangedHandler = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonOptions pressed:p]; };

    gp.dpad.up.pressedChangedHandler    = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonDpadUp pressed:p]; };
    gp.dpad.down.pressedChangedHandler  = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonDpadDown pressed:p]; };
    gp.dpad.left.pressedChangedHandler  = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonDpadLeft pressed:p]; };
    gp.dpad.right.pressedChangedHandler = ^(GCControllerButtonInput *_, float v, BOOL p) { [self handleButton:GPButtonDpadRight pressed:p]; };

    [self startPolling];
    [self printBanner];
}

- (void)teardownController {
    [_pollTimer invalidate]; _pollTimer = nil;
    [_repeatTimer invalidate]; _repeatTimer = nil;
    [self releaseStickyModifiers];
    _controller = nil;
    [_heldRepeats removeAllObjects];
    [self printBanner];
    NSLog(@"[gamepad-cli] %@", loc(@"手柄已断开，等待重新连接...", @"Controller disconnected. Waiting for connection..."));
}

- (void)startPolling {
    [_pollTimer invalidate];
    _pollTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0/60.0) repeats:YES block:^(NSTimer *_) {
        [self pollSticksAndTriggers];
    }];
}

- (void)pollSticksAndTriggers {
    GCExtendedGamepad *gp = _controller.extendedGamepad;
    if (!gp) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    float lx = gp.leftThumbstick.xAxis.value;
    float ly = gp.leftThumbstick.yAxis.value;
    float ldx, ldy;
    [self applyRadialDeadzone:lx y:ly outX:&ldx outY:&ldy];

    if (_l1Held) {
        [self handleL1LeftStick:ldx now:now];
    } else {
        _l1StickLeftActive = _l1StickRightActive = NO;
        [self handleScrollX:ldx y:ldy];
    }

    float rx = gp.rightThumbstick.xAxis.value;
    float ry = gp.rightThumbstick.yAxis.value;
    float rdx, rdy;
    [self applyRadialDeadzone:rx y:ry outX:&rdx outY:&rdy];
    [self handleCursor:rdx y:rdy];

    float lt = gp.leftTrigger.value;
    if (!_leftTriggerPressed && lt > 0.5f) {
        _leftTriggerPressed = YES;
        [self handleButton:GPButtonLeftTrigger pressed:YES];
    } else if (_leftTriggerPressed && lt < 0.3f) {
        _leftTriggerPressed = NO;
        [self handleButton:GPButtonLeftTrigger pressed:NO];
    }

    float rt = gp.rightTrigger.value;
    if (!_rightTriggerPressed && rt > 0.5f) {
        _rightTriggerPressed = YES;
        [self handleButton:GPButtonRightTrigger pressed:YES];
    } else if (_rightTriggerPressed && rt < 0.3f) {
        _rightTriggerPressed = NO;
        [self handleButton:GPButtonRightTrigger pressed:NO];
    }
}

- (void)applyRadialDeadzone:(float)x y:(float)y outX:(float *)ox outY:(float *)oy {
    float mag = sqrtf(x*x + y*y);
    float dz = 0.3f;
    if (mag <= dz) { *ox = 0; *oy = 0; return; }
    float scale = (mag - dz) / (1.0f - dz);
    float norm = scale / mag;
    *ox = x * norm;
    *oy = y * norm;
}

- (void)handleButton:(GPButton)button pressed:(BOOL)pressed {
    if (button == GPButtonLeftShoulder) {
        _l1Held = pressed;
        if (!pressed) {
            [_heldRepeats removeAllObjects];
            if (_repeatTimer) { [_repeatTimer invalidate]; _repeatTimer = nil; }
            [self releaseStickyModifiers];
        }
        return;
    }

    if (button == GPButtonRightShoulder) {
        _rHeld = pressed;
        if (!pressed) {
            [_heldRepeats removeAllObjects];
            if (_repeatTimer) { [_repeatTimer invalidate]; _repeatTimer = nil; }
        }
        return;
    }

    if (pressed) {
        if (button == GPButtonLeftTrigger) {
            [self startVoiceInput];
            return;
        }
        if (_l1Held) {
            [self fireL1Action:button];
        } else if (_rHeld) {
            [self fireRAction:button];
        } else {
            [self fireBaseAction:button];
        }
    } else {
        if (button == GPButtonLeftTrigger) {
            [self stopVoiceInput];
            return;
        }
        [_heldRepeats removeObjectForKey:@(button)];
        if (_heldRepeats.count == 0) { [_repeatTimer invalidate]; _repeatTimer = nil; }
    }
}

- (void)fireBaseAction:(GPButton)button {
    VLog(@"[gamepad-cli] %@ → %@", labelFor(button), labelFor(button));
    switch (button) {
        case GPButtonA:      postKeystrokeV(@"return"); break;
        case GPButtonB:      postKeystrokeV(@"escape"); break;
        case GPButtonX:      postKeystrokeKeyMods(@"c", @[@"control"]); break;
        case GPButtonY:      postKeystrokeKeyMods(@"v", @[@"command"]); break;
        case GPButtonDpadUp:    postKeystrokeV(@"upArrow"); [self startRepeat:button]; break;
        case GPButtonDpadDown:  postKeystrokeV(@"downArrow"); [self startRepeat:button]; break;
        case GPButtonDpadLeft:  postKeystrokeV(@"leftArrow"); [self startRepeat:button]; break;
        case GPButtonDpadRight: postKeystrokeV(@"rightArrow"); [self startRepeat:button]; break;
        case GPButtonLeftTrigger:   break; // handled by start/stopVoiceInput in handleButton:
        case GPButtonRightTrigger:  postKeystrokeV(@"return"); break;
        case GPButtonLeftThumbstick:  postMouseClick(kCGMouseButtonLeft); break;
        case GPButtonRightThumbstick: postMouseClick(kCGMouseButtonRight); break;
        case GPButtonMenu:    typeTextHelper(@"/"); break;
        case GPButtonOptions: typeTextHelper(@"/clear"); break;
        default: break;
    }
}

- (void)fireL1Action:(GPButton)button {
    NSString *label = l1LabelFor(button);
    if (label.length) VLog(@"[gamepad-cli] %@", label);
    switch (button) {
        case GPButtonY:      postKeystrokeKeyMods(@"c", @[@"command"]); break;
        case GPButtonB:      postKeystrokeV(@"delete"); [self startRepeat:button]; break;
        case GPButtonDpadLeft:  postKeystrokeKeyMods(@"leftBracket", @[@"command",@"shift"]);
            [self startRepeat:button]; break;
        case GPButtonDpadRight: postKeystrokeKeyMods(@"rightBracket", @[@"command",@"shift"]);
            [self startRepeat:button]; break;
        case GPButtonDpadUp:    postKeystrokeKeyMods(@"w", @[@"command"]); break;
        case GPButtonDpadDown:  postKeystrokeKeyMods(@"t", @[@"command"]); break;
        case GPButtonLeftThumbstick:  postMouseClick(kCGMouseButtonLeft); break;
        case GPButtonRightThumbstick: postMouseClick(kCGMouseButtonRight); break;
        default: break;
    }
}

- (void)fireRAction:(GPButton)button {
    NSString *label = rLabelFor(button);
    if (label.length) VLog(@"[gamepad-cli] %@", label);
    switch (button) {
        case GPButtonDpadUp:    launchMissionControl(NO);  break;
        case GPButtonDpadDown:  launchMissionControl(YES); break;
        case GPButtonDpadLeft:  switchSpace(-1); break;
        case GPButtonDpadRight: switchSpace( 1); break;
        default: break;
    }
}

- (void)fireStickyTabWithShift:(BOOL)shift {
    if (![_stickyModsHeld containsObject:@"command"]) {
        holdModifier(@"command");
        [_stickyModsHeld addObject:@"command"];
    }
    if (shift) {
        postKeystrokeKeyMods(@"tab", @[@"command", @"shift"]);
    } else {
        postKeystrokeKeyMods(@"tab", @[@"command"]);
    }
}

- (void)startRepeat:(GPButton)button {
    _heldRepeats[@(button)] = @(CFAbsoluteTimeGetCurrent());
    if (!_repeatTimer) {
        _repeatTimer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *_) {
            [self tickRepeat];
        }];
    }
}

- (void)releaseStickyModifiers {
    for (NSString *mod in _stickyModsHeld) { releaseModifier(mod); }
    [_stickyModsHeld removeAllObjects];
}

- (void)startVoiceInput {
    // Press-and-hold Fn + left Option. Real Mac dictation shortcut requires the
    // Fn flag (kCGEventFlagMaskSecondaryFn) alongside the Option modifier.
    CGKeyCode fnKC  = 0x3F; // kVK_Function
    CGKeyCode optKC = modifierKeyCode(@"option");

    CGEventRef fnDown = CGEventCreateKeyboardEvent(NULL, fnKC, true);
    CGEventSetType(fnDown, kCGEventFlagsChanged);
    CGEventSetFlags(fnDown, kCGEventFlagMaskSecondaryFn);
    CGEventPost(kCGHIDEventTap, fnDown);
    CFRelease(fnDown);

    CGEventRef optDown = CGEventCreateKeyboardEvent(NULL, optKC, true);
    CGEventSetType(optDown, kCGEventFlagsChanged);
    CGEventSetFlags(optDown, kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskAlternate);
    CGEventPost(kCGHIDEventTap, optDown);
    CFRelease(optDown);

    VLog(@"[gamepad-cli] %@", loc(@"语音开始 (按住 Fn+Option)", @"Voice start (Hold Fn+Option)"));
}

- (void)stopVoiceInput {
    // Release Option first, then Fn — mirror what the OS sees from a real release.
    CGKeyCode fnKC  = 0x3F;
    CGKeyCode optKC = modifierKeyCode(@"option");

    CGEventRef optUp = CGEventCreateKeyboardEvent(NULL, optKC, false);
    CGEventSetType(optUp, kCGEventFlagsChanged);
    CGEventSetFlags(optUp, kCGEventFlagMaskSecondaryFn);
    CGEventPost(kCGHIDEventTap, optUp);
    CFRelease(optUp);

    CGEventRef fnUp = CGEventCreateKeyboardEvent(NULL, fnKC, false);
    CGEventSetType(fnUp, kCGEventFlagsChanged);
    CGEventSetFlags(fnUp, 0);
    CGEventPost(kCGHIDEventTap, fnUp);
    CFRelease(fnUp);

    VLog(@"[gamepad-cli] %@", loc(@"语音结束 (松开输入)", @"Voice end (Release to commit)"));
}

- (void)tickRepeat {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    NSArray *buttons = [_heldRepeats.allKeys copy];
    for (NSNumber *key in buttons) {
        CFAbsoluteTime last = [_heldRepeats[key] doubleValue];
        CFAbsoluteTime elapsed = now - last;
        double threshold = (elapsed < 0.42) ? 0.4 : 0.02;
        if (elapsed >= threshold) {
            GPButton btn = (GPButton)[key integerValue];
            if (_l1Held) {
                [self fireL1Action:btn];
            } else if (_rHeld) {
                // R layer actions are one-shot (spaces/MC), no repeat needed
            } else {
                [self fireBaseAction:btn];
            }
            _heldRepeats[key] = @(now);
        }
    }
}

// MARK: - Scroll (left stick)

- (void)handleScrollX:(float)x y:(float)y {
    int32_t dx = (int32_t)(x * 15.0f);
    int32_t dy = (int32_t)(y * 15.0f);
    if (dx != 0 || dy != 0) postScrollWheel(dx, dy);
}

// MARK: - L1 + Left Stick (App Switching)

- (void)handleL1LeftStick:(float)x now:(CFAbsoluteTime)now {
    if (!_l1StickRightActive && x > 0.5f) {
        _l1StickRightActive = YES;
        [self fireStickyTabWithShift:NO];
    } else if (_l1StickRightActive && x < 0.3f) {
        _l1StickRightActive = NO;
    }
    if (!_l1StickLeftActive && x < -0.5f) {
        _l1StickLeftActive = YES;
        [self fireStickyTabWithShift:YES];
    } else if (_l1StickLeftActive && x > -0.3f) {
        _l1StickLeftActive = NO;
    }
}

// MARK: - Right Stick (Cursor)

- (void)handleCursor:(float)x y:(float)y {
    float dx = x * 15.0f;
    float dy = y * 15.0f;
    if (dx != 0 || dy != 0) postMouseMoveCGFloat(dx, dy);
}

// MARK: - Banner (bilingual)

- (void)printBanner {
    NSString *status = _controller
        ? [NSString stringWithFormat:@"%@ — %@",
           loc(@"已连接", @"Connected"),
           _controller.vendorName ?: @"Controller"]
        : loc(@"等待手柄连接...", @"Waiting for controller...");

    // Build lines depending on language
    NSString *title  = loc(@"VibePad CLI — 手柄控制器", @"VibePad CLI — Gamepad Controller");
    NSString *statusHdr = loc(@"状态", @"Status");
    NSString *mappingsHdr = loc(@"按键映射", @"Mappings");
    NSArray<NSString *> *rows;

    if (isChinese()) {
        rows = @[
            [NSString stringWithFormat:@"  %@: %@", statusHdr, status],
            @"",
            @"  A: 确认 (Enter)      B: 取消 (Escape)    X: 中断 (Ctrl+C)",
            @"  Y: 粘贴 (Cmd+V)      L2: 语音 (按住 Fn+Option)",
            @"  D-pad: 方向键 (↑↓←→)",
            @"  L+←→: 标签切换 (Cmd+Shift+[/])",
            @"  L+Y: 复制 (Cmd+C)    L+B: 删除 (Delete)",
            @"  L+↑: 关闭标签 (Cmd+W)  L+↓: 新建标签 (Cmd+T)",
            @"  R+↑↓: 调度中心/窗口   R+←→: 桌面切换",
            @"  L3: 左键点击          R3: 右键点击",
            @"  +: /                 -: /清空",
            @"  左摇杆: 滚轮          右摇杆: 鼠标光标",
            @"  L+左摇杆←→: 应用切换",
        ];
    } else {
        rows = @[
            [NSString stringWithFormat:@"  %@: %@", statusHdr, status],
            @"",
            @"  A: Accept (Enter)   B: Cancel (Escape)  X: Interrupt (Ctrl+C)",
            @"  Y: Paste (Cmd+V)    L2: Voice (Hold Fn+Option)",
            @"  D-pad: Arrow Keys (↑↓←→)",
            @"  L+←→: Tab Switch (Cmd+Shift+[/])",
            @"  L+Y: Copy (Cmd+C)   L+B: Delete",
            @"  L+↑: Close Tab (Cmd+W)  L+↓: New Tab (Cmd+T)",
            @"  R+↑↓: Mission Ctl/App Win  R+←→: Desktop Switch",
            @"  L3: Left Click       R3: Right Click",
            @"  +: /                 -: /clear",
            @"  Left Stick: Scroll   Right Stick: Cursor",
            @"  L+Left Stick←→: App Switch",
        ];
    }

    printf("\n  ╔══════════════════════════════════════════════╗\n");
    printf("  ║  %-44s ║\n", title.UTF8String);
    printf("  ╠══════════════════════════════════════════════╣\n");
    for (NSString *row in rows) {
        printf("  ║  %-44s ║\n", row.UTF8String);
    }
    printf("  ╠══════════════════════════════════════════════╣\n");
    printf("  ║  %-44s ║\n", loc(@"Ctrl+C 退出", @"Ctrl+C to quit").UTF8String);
    printf("  ╚══════════════════════════════════════════════╝\n\n");
}

@end

// MARK: - Permission Check

static void checkAccessibilityPermission(void) {
    NSDictionary *opts = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
    if (AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts)) {
        printf("  %s: %s\n",
               loc(@"辅助功能权限", @"Accessibility").UTF8String,
               loc(@"已授权", @"OK").UTF8String);
    } else {
        printf("  %s: %s\n",
               loc(@"辅助功能权限", @"Accessibility").UTF8String,
               loc(@"未授权 — 键盘事件将无法工作！", @"NOT GRANTED — keyboard events will not work!").UTF8String);
        printf("  %s\n",
               loc(@"请打开 系统设置 → 隐私与安全性 → 辅助功能，启用你的终端",
                   @"Open System Settings → Privacy & Security → Accessibility and enable your terminal").UTF8String);
    }
}

// MARK: - Main

int main(int argc, char *argv[]) {
    @autoreleasepool {
        // Detect language before doing anything else
        currentLang = detectLanguage(argc, argv);

        // Parse --quiet/-q flag
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--quiet") == 0 || strcmp(argv[i], "-q") == 0) {
                g_verbose = NO;
            }
        }

        // Check accessibility permission
        checkAccessibilityPermission();

        // Defensive: drop any modifier flags that may have been left held
        // by a previous (crashed) gamepad-cli invocation. Otherwise the
        // system thinks Ctrl/Cmd/Option is still down and turns left clicks
        // into right clicks, etc.
        releaseAllModifiers();

        // Signal handlers
        signal(SIGINT, SIG_IGN);
        dispatch_source_t sigSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0,
                                                            dispatch_get_main_queue());
        dispatch_source_set_event_handler(sigSrc, ^{
            printf("\n[gamepad-cli] %s\n", loc(@"正在退出...", @"Shutting down...").UTF8String);
            releaseAllModifiers();
            exit(0);
        });
        dispatch_resume(sigSrc);

        signal(SIGTERM, SIG_IGN);
        dispatch_source_t termSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0,
                                                             dispatch_get_main_queue());
        dispatch_source_set_event_handler(termSrc, ^{
            printf("\n[gamepad-cli] %s\n", loc(@"已终止", @"Terminated.").UTF8String);
            releaseAllModifiers();
            exit(0);
        });
        dispatch_resume(termSrc);

        GamepadRunner *runner = [[GamepadRunner alloc] init];
        [runner start];

        CFRunLoopRun();
    }
    return 0;
}
