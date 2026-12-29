// Lists the windows that belong to processes whose name matches a pattern.
//   WIN_PATTERN=pasteit osascript -l JavaScript windows.js
//
// Window metadata needs no Screen Recording permission, and also shows while the screen
// is locked; window titles do need it.
ObjC.import('CoreGraphics');
ObjC.import('Foundation');

function unwrap(value) {
    try { return ObjC.unwrap(value); } catch (error) { return String(value); }
}

var pattern = new RegExp(unwrap($.NSProcessInfo.processInfo.environment.objectForKey('WIN_PATTERN')) || '');
var list = ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionAll, 0));
var out = [];
for (var i = 0; i < list.count; i++) {
    var info = ObjC.unwrap(list.objectAtIndex(i));
    var owner = unwrap(info['kCGWindowOwnerName']);
    if (!pattern.test(owner || '')) continue;
    var bounds = ObjC.unwrap(info['kCGWindowBounds']);
    var name = unwrap(info['kCGWindowName']);
    out.push([
        owner,
        'pid ' + unwrap(info['kCGWindowOwnerPID']),
        'layer ' + unwrap(info['kCGWindowLayer']),
        'onscreen ' + unwrap(info['kCGWindowIsOnscreen']),
        Math.round(unwrap(bounds.X)) + ',' + Math.round(unwrap(bounds.Y)) +
            ' ' + Math.round(unwrap(bounds.Width)) + 'x' + Math.round(unwrap(bounds.Height)),
        name && name.indexOf('id ') !== 0 ? 'title ' + name : ''
    ].join('  '));
}
out.length ? out.join('\n') : 'no matching windows';
