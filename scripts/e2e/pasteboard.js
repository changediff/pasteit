// Puts content of a given kind on the general pasteboard, for the end-to-end scripts.
// Arguments come from the environment: a script without a `run` handler is given none,
// and the ObjC bridge is not visible inside one.
//
//   PB_MODE=types                              the types now on the pasteboard
//   PB_MODE=rtf   PB_TEXT="…"                  rich text and its plain form
//   PB_MODE=file  PB_PATH=/path/to/a/file      a file URL
//   PB_MODE=color                              a colour
//   PB_MODE=junk  PB_TEXT="…"                  text marked transient, which pasteit
//                                              leaves out of the history on purpose
//   osascript -l JavaScript pasteboard.js
ObjC.import('AppKit');

function env(name) {
    return ObjC.unwrap($.NSProcessInfo.processInfo.environment.objectForKey(name));
}

var pb = $.NSPasteboard.generalPasteboard;
var out = '';
switch (env('PB_MODE')) {
case 'types':
    out = ObjC.unwrap(pb.types.componentsJoinedByString(', '));
    break;
case 'rtf':
    pb.clearContents;
    // The bridge has no `initWithString:` here, so the RTF is written by hand.
    var text = env('PB_TEXT');
    var rtf = $('{\\rtf1\\ansi\\deff0 {' + text + '}').dataUsingEncoding($.NSUTF8StringEncoding);
    pb.setDataForType(rtf, $.NSPasteboardTypeRTF);
    pb.setStringForType(text, $.NSPasteboardTypeString);
    break;
case 'file':
    pb.clearContents;
    pb.writeObjects($.NSArray.arrayWithObject($.NSURL.fileURLWithPath(env('PB_PATH'))));
    break;
case 'color':
    pb.clearContents;
    pb.writeObjects($.NSArray.arrayWithObject($.NSColor.colorWithSRGBRedGreenBlueAlpha(0.2, 0.5, 0.8, 1)));
    break;
case 'junk':
    pb.clearContents;
    var junk = $.NSPasteboardItem.alloc.init;
    junk.setStringForType(env('PB_TEXT'), $.NSPasteboardTypeString);
    junk.setStringForType('', $('org.nspasteboard.TransientType'));
    pb.writeObjects($.NSArray.arrayWithObject(junk));
    break;
default:
    out = 'unknown PB_MODE';
}
out;
