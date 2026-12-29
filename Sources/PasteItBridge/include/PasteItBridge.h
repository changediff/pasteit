#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether the user has denied this application access to the pasteboard content of
/// other applications. False before the first read and wherever the system has no
/// opinion, as before macOS 15.4.
BOOL PIPasteboardAccessIsDenied(void);

NS_ASSUME_NONNULL_END
