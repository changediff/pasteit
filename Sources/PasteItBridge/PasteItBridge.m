#import <AppKit/AppKit.h>

#import "PasteItBridge.h"

// `NSPasteboard.accessBehavior` arrived in the macOS 15.4 SDK. Swift has no way to ask
// which SDK is in use, so the call lives here, behind the preprocessor: a build with an
// older SDK (macOS 13 and 14 machines have no newer one) simply reports "not denied".
BOOL PIPasteboardAccessIsDenied(void) {
#if MAC_OS_X_VERSION_MAX_ALLOWED >= 150400
    if (@available(macOS 15.4, *)) {
        return NSPasteboard.generalPasteboard.accessBehavior == NSPasteboardAccessBehaviorAlwaysDeny;
    }
#endif
    return NO;
}
