// Pure-Zig Cocoa glue using zig-objc.
// Classes registered at runtime with names suffixed by a per-dylib hash so
// multiple plugins statically linking zpugl into the same host process do not
// collide in the global ObjC class registry.

const std = @import("std");
const objc = @import("objc");
const c = objc.c;

// --- Apple types ---

const CGFloat = f64;
const NSPoint = extern struct { x: CGFloat, y: CGFloat };
const NSSize = extern struct { width: CGFloat, height: CGFloat };
const NSRect = extern struct { origin: NSPoint, size: NSSize };
const NSTimeInterval = f64;
const NSUInteger = usize;
const NSInteger = isize;

const NSWindowStyleMaskTitled: NSUInteger = 1 << 0;
const NSWindowStyleMaskClosable: NSUInteger = 1 << 1;
const NSWindowStyleMaskMiniaturizable: NSUInteger = 1 << 2;
const NSWindowStyleMaskResizable: NSUInteger = 1 << 3;
const NSWindowStyleMaskFullScreen: NSUInteger = 1 << 14;

const NSBackingStoreBuffered: NSUInteger = 2;
const NSViewLayerContentsRedrawOnSetNeedsDisplay: NSInteger = 1;

const NSEventMaskAny: u64 = ~@as(u64, 0);
const NSEventTypeKeyDown: NSUInteger = 10;
const NSEventTypeKeyUp: NSUInteger = 11;
const NSTerminateCancel: NSUInteger = 0;

const NSTrackingMouseEnteredAndExited: NSUInteger = 0x01;
const NSTrackingMouseMoved: NSUInteger = 0x02;
const NSTrackingActiveAlways: NSUInteger = 0x80;
const NSTrackingInVisibleRect: NSUInteger = 0x200;

const NSEventModifierFlagCapsLock: NSUInteger = 1 << 16;
const NSEventModifierFlagShift: NSUInteger = 1 << 17;
const NSEventModifierFlagControl: NSUInteger = 1 << 18;
const NSEventModifierFlagOption: NSUInteger = 1 << 19;
const NSEventModifierFlagCommand: NSUInteger = 1 << 20;

const NX_DEVICELCTLKEYMASK: NSUInteger = 0x1;
const NX_DEVICELSHIFTKEYMASK: NSUInteger = 0x2;
const NX_DEVICERSHIFTKEYMASK: NSUInteger = 0x4;
const NX_DEVICELCMDKEYMASK: NSUInteger = 0x8;
const NX_DEVICERCMDKEYMASK: NSUInteger = 0x10;
const NX_DEVICELALTKEYMASK: NSUInteger = 0x20;
const NX_DEVICERALTKEYMASK: NSUInteger = 0x40;
const NX_DEVICERCTLKEYMASK: NSUInteger = 0x2000;

const NSFloatingWindowLevel: NSInteger = 3;
const NSNormalWindowLevel: NSInteger = 0;

const NSViewWidthSizable: NSUInteger = 1 << 1;
const NSViewHeightSizable: NSUInteger = 1 << 4;
const NSViewMinYMargin: NSUInteger = 1 << 3;

// --- Zig callbacks (defined in backend/macos.zig) ---

extern fn zpugl_on_expose(view_ptr: *anyopaque, x: i16, y: i16, w: u16, h: u16) void;
extern fn zpugl_on_configure(view_ptr: *anyopaque, x: i16, y: i16, w: u16, h: u16, state: u32, changed_only: bool) void;
extern fn zpugl_on_close(view_ptr: *anyopaque) void;
extern fn zpugl_on_button(view_ptr: *anyopaque, press: bool, time: f64, x: f64, y: f64, button: u32, mods: u32) void;
extern fn zpugl_on_motion(view_ptr: *anyopaque, time: f64, x: f64, y: f64, mods: u32) void;
extern fn zpugl_on_scroll(view_ptr: *anyopaque, time: f64, x: f64, y: f64, dx: f64, dy: f64, mods: u32) void;
extern fn zpugl_on_key(view_ptr: *anyopaque, press: bool, time: f64, x: f64, y: f64, keycode: u32, key: u32, mods: u32) void;
extern fn zpugl_ignores_repeat(view_ptr: *anyopaque) bool;
extern fn zpugl_on_text(view_ptr: *anyopaque, time: f64, x: f64, y: f64, keycode: u32, character: u32, str: [*:0]const u8, mods: u32) void;
extern fn zpugl_on_focus(view_ptr: *anyopaque, gained: bool, mode: u32) void;
extern fn zpugl_on_pointer_cross(view_ptr: *anyopaque, entered: bool, time: f64, x: f64, y: f64, mods: u32, mode: u32) void;
extern fn zpugl_on_timer(view_ptr: *anyopaque, id: usize) void;
extern fn zpugl_on_data_offer(view_ptr: *anyopaque, time: f64, x: f64, y: f64, clipboard: u32) void;
extern fn zpugl_on_data(view_ptr: *anyopaque, time: f64, x: f64, y: f64, clipboard: u32, type_index: u32) void;
extern fn zpugl_on_client(view_ptr: *anyopaque, data1: usize, data2: usize) void;
extern fn zpugl_on_loop_enter(view_ptr: *anyopaque) void;
extern fn zpugl_on_loop_leave(view_ptr: *anyopaque) void;
extern fn zpugl_on_resizing(view_ptr: *anyopaque, resizing: bool) void;
extern fn zpugl_on_constrain(view_ptr: *anyopaque, size: *[2]f64, keep_height: bool) void;

// Mirror of root.ViewStyleFlags layout (must match exactly).
const ViewStyleFlags = packed struct(u32) {
    mapped: bool = false,
    modal: bool = false,
    above: bool = false,
    below: bool = false,
    hidden: bool = false,
    tall: bool = false,
    wide: bool = false,
    fullscreen: bool = false,
    resizing: bool = false,
    demanding: bool = false,
    _reserved: u22 = 0,
};

// --- Per-dylib unique class names ---

var class_name_buf_view: [64]u8 = undefined;
var class_name_buf_timer: [64]u8 = undefined;
var class_name_buf_app_delegate: [64]u8 = undefined;
var class_name_buf_text_proxy: [64]u8 = undefined;
var class_name_buf_metal_view: [64]u8 = undefined;

const Dl_info = extern struct {
    dli_fname: ?[*:0]const u8,
    dli_fbase: ?*anyopaque,
    dli_sname: ?[*:0]const u8,
    dli_saddr: ?*anyopaque,
};
extern "c" fn dladdr(addr: ?*const anyopaque, info: *Dl_info) c_int;

fn dylibSuffix() u64 {
    var info: Dl_info = undefined;
    const probe: *const fn () u64 = &dylibSuffix;
    if (dladdr(@ptrCast(probe), &info) != 0) {
        if (info.dli_fname) |name| {
            return std.hash.Wyhash.hash(0, std.mem.span(name));
        }
    }
    return 0xDEADBEEF;
}

fn viewClassName() [:0]const u8 {
    const s = std.fmt.bufPrintSentinel(&class_name_buf_view, "ZpuglView_{x}", .{dylibSuffix()}, 0) catch unreachable;
    return s;
}
fn timerClassName() [:0]const u8 {
    const s = std.fmt.bufPrintSentinel(&class_name_buf_timer, "ZpuglTimerTarget_{x}", .{dylibSuffix()}, 0) catch unreachable;
    return s;
}
fn appDelegateClassName() [:0]const u8 {
    return std.fmt.bufPrintSentinel(&class_name_buf_app_delegate, "ZpuglAppDelegate_{x}", .{dylibSuffix()}, 0) catch unreachable;
}
fn metalViewClassName() [:0]const u8 {
    return std.fmt.bufPrintSentinel(&class_name_buf_metal_view, "ZpuglMetalView_{x}", .{dylibSuffix()}, 0) catch unreachable;
}
fn textProxyClassName() [:0]const u8 {
    return std.fmt.bufPrintSentinel(&class_name_buf_text_proxy, "ZpuglTextProxy_{x}", .{dylibSuffix()}, 0) catch unreachable;
}

// --- Class registration ---

var view_class: ?objc.Class = null;
var metal_view_class: ?objc.Class = null;
var timer_class: ?objc.Class = null;
var app_delegate_class: ?objc.Class = null;
var text_proxy_class: ?objc.Class = null;
var focus_switch = false;

fn nsView() objc.Class {
    return objc.getClass("NSView").?;
}
fn nsObject() objc.Class {
    return objc.getClass("NSObject").?;
}

fn modsFromFlags(flags: NSUInteger) u32 {
    var m: u32 = 0;
    if (flags & NSEventModifierFlagShift != 0) m |= 1 << 0;
    if (flags & NSEventModifierFlagControl != 0) m |= 1 << 1;
    if (flags & NSEventModifierFlagOption != 0) m |= 1 << 2;
    if (flags & NSEventModifierFlagCommand != 0) m |= 1 << 3;
    if (flags & NSEventModifierFlagCapsLock != 0) m |= 1 << 6;
    return m;
}

inline fn objFromId(id: c.id) objc.Object {
    return .{ .value = id };
}

inline fn ivarPtr(self: c.id) ?*anyopaque {
    const ivar = c.object_getInstanceVariable(self, "zigView", null);
    return @ptrCast(@alignCast(c.object_getIvar(self, ivar)));
}

inline fn setIvarPtr(self: c.id, ptr: ?*anyopaque) void {
    const ivar = c.object_getInstanceVariable(self, "zigView", null);
    c.object_setIvar(self, ivar, @ptrCast(@alignCast(ptr)));
}

inline fn timerIvarSet(self: c.id, view_ptr: ?*anyopaque, id: usize) void {
    const v_ivar = c.object_getInstanceVariable(self, "zigView", null);
    c.object_setIvar(self, v_ivar, @ptrCast(@alignCast(view_ptr)));
    wordIvar(self, "timerId").* = id;
}

inline fn wordIvar(self: c.id, name: [:0]const u8) *usize {
    const ivar = c.class_getInstanceVariable(c.object_getClass(self), name);
    return @ptrFromInt(@intFromPtr(self) + @as(usize, @intCast(c.ivar_getOffset(ivar))));
}

inline fn timerIvarGet(self: c.id) struct { view: ?*anyopaque, id: usize } {
    const v_ivar = c.object_getInstanceVariable(self, "zigView", null);
    return .{
        .view = @ptrCast(c.object_getIvar(self, v_ivar)),
        .id = wordIvar(self, "timerId").*,
    };
}

// --- Method implementations ---

/// false while the text proxy is first responder, a click would take the focus from it and give it back.
fn impAcceptsFirstResponder(self: c.id, _: c.SEL) callconv(.c) bool {
    const proxy = textProxy(self);
    if (proxy == null or !textInputActive(self)) return true;
    const win = objFromId(self).msgSend(c.id, "window", .{}) orelse return true;
    return objFromId(win).msgSend(c.id, "firstResponder", .{}) != proxy;
}
fn impIsFlipped(_: c.id, _: c.SEL) callconv(.c) bool {
    return true;
}
fn impWindowShouldClose(self: c.id, _: c.SEL, _: c.id) callconv(.c) bool {
    if (ivarPtr(self)) |p| zpugl_on_close(p);
    return false;
}

/// AppKit also draws views of a hidden window, exposeMissed asks for the frame again when the window shows.
fn exposeIfVisible(self: c.id, rect: NSRect) void {
    const p = ivarPtr(self) orelse return;
    const win = objFromId(self).msgSend(c.id, "window", .{}) orelse return;
    const visible = objFromId(win).msgSend(bool, "isVisible", .{});
    wordIvar(self, "exposeMissed").* = @intFromBool(!visible);
    if (!visible) return;
    if (objFromId(self).msgSend(bool, "isHiddenOrHasHiddenAncestor", .{})) return;
    sendRect(zpugl_on_expose, p, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
}

fn sendRect(comptime f: anytype, p: *anyopaque, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) void {
    f(p, std.math.lossyCast(i16, x), std.math.lossyCast(i16, y), std.math.lossyCast(u16, w), std.math.lossyCast(u16, h));
}

extern "c" fn NSIntersectionRect(a: NSRect, b: NSRect) NSRect;

/// AppKit may pass a dirty rect that reaches out of the view, below the title bar for example.
fn impDrawRect(self: c.id, _: c.SEL, dirty: NSRect) callconv(.c) void {
    const rect = NSIntersectionRect(dirty, objFromId(self).msgSend(NSRect, "bounds", .{}));
    if (rect.size.width > 0 and rect.size.height > 0) exposeIfVisible(self, rect);
}

fn impSetFrameSize(self: c.id, _: c.SEL, new_size: NSSize) callconv(.c) void {
    const old = objFromId(self).msgSend(NSRect, "frame", .{}).size;
    objFromId(self).msgSendSuper(nsView(), void, "setFrameSize:", .{new_size});
    if (old.width != new_size.width or old.height != new_size.height) objFromId(self).msgSend(void, "setNeedsDisplay:", .{true});
    sendConfigure(self, false);
}

/// isZoomed is always true for a window without a resizable frame.
fn resizableWindow(win: objc.Object) bool {
    return win.msgSend(NSUInteger, "styleMask", .{}) & NSWindowStyleMaskResizable != 0;
}

fn windowState(self: c.id) u32 {
    const win = ownWindow(@intFromPtr(self)) orelse return 0;
    const level = win.msgSend(NSInteger, "level", .{});
    const fullscreen = (win.msgSend(NSUInteger, "styleMask", .{}) & NSWindowStyleMaskFullScreen) != 0;
    const zoomed = !fullscreen and resizableWindow(win) and win.msgSend(bool, "isZoomed", .{});
    const flags: ViewStyleFlags = .{
        .mapped = win.msgSend(bool, "isVisible", .{}),
        .hidden = win.msgSend(bool, "isMiniaturized", .{}),
        .above = level > NSNormalWindowLevel,
        .below = level < NSNormalWindowLevel,
        .tall = zoomed,
        .wide = zoomed,
        .fullscreen = fullscreen,
    };
    return @bitCast(flags);
}

export fn zpugl_mac_view_style(native: usize) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    return windowState(@ptrFromInt(native));
}

fn sendConfigure(self: c.id, changed_only: bool) void {
    const p = ivarPtr(self) orelse return;
    const f = objFromId(self).msgSend(NSRect, "frame", .{});
    var x = f.origin.x;
    var y = f.origin.y;
    if (ownWindow(@intFromPtr(self))) |win| {
        const content = win.msgSend(NSRect, "contentRectForFrameRect:", .{win.msgSend(NSRect, "frame", .{})});
        x = content.origin.x;
        y = primaryScreenHeight() - content.origin.y - content.size.height;
    } else if (objFromId(self).msgSend(c.id, "superview", .{})) |sv| {
        const superview = objFromId(sv);
        if (!superview.msgSend(bool, "isFlipped", .{})) y = superview.msgSend(NSRect, "bounds", .{}).size.height - f.origin.y - f.size.height;
    }
    zpugl_on_configure(p, std.math.lossyCast(i16, x), std.math.lossyCast(i16, y), std.math.lossyCast(u16, f.size.width), std.math.lossyCast(u16, f.size.height), windowState(self), changed_only);
}

fn impSetFrameOrigin(self: c.id, _: c.SEL, origin: NSPoint) callconv(.c) void {
    objFromId(self).msgSendSuper(nsView(), void, "setFrameOrigin:", .{origin});
    sendConfigure(self, false);
}

fn impWindowStateChanged(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    sendConfigure(self, false);
}

const FullscreenChange = enum(usize) { none, running, running_with_pending_style };

fn impFullscreenWillChange(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    wordIvar(self, "fullscreenChange").* = @backingInt(FullscreenChange.running);
}

/// toggleFullScreen has no effect inside this notification, so a pending style is applied by the run loop.
fn impFullscreenDidChange(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    const change = wordIvar(self, "fullscreenChange");
    if (change.* == @backingInt(FullscreenChange.running_with_pending_style)) {
        objFromId(self).msgSend(void, "performSelectorOnMainThread:withObject:waitUntilDone:", .{ objc.sel("zpuglApplyPendingStyle"), @as(c.id, null), false });
    } else change.* = @backingInt(FullscreenChange.none);
    sendConfigure(self, false);
}

fn impApplyPendingStyle(self: c.id, _: c.SEL) callconv(.c) void {
    wordIvar(self, "fullscreenChange").* = @backingInt(FullscreenChange.none);
    zpugl_mac_set_view_style(@intFromPtr(self), @intCast(wordIvar(self, "pendingStyle").*));
    sendConfigure(self, false);
}

fn impFullscreenDidFail(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    wordIvar(self, "fullscreenChange").* = @backingInt(FullscreenChange.none);
    sendConfigure(self, false);
}

fn impBackingPropertiesChanged(self: c.id, _: c.SEL) callconv(.c) void {
    const view = objFromId(self);
    view.msgSendSuper(nsView(), void, "viewDidChangeBackingProperties", .{});
    const win = view.msgSend(c.id, "window", .{}) orelse return;
    if (ivarPtr(self) == null) return;
    if (metal_view_class) |cls| if (view.msgSend(bool, "isKindOfClass:", .{cls})) {
        view.msgSend(objc.Object, "layer", .{}).msgSend(void, "setContentsScale:", .{objFromId(win).msgSend(CGFloat, "backingScaleFactor", .{})});
    };
    sendConfigure(self, false);
    view.msgSend(void, "setNeedsDisplay:", .{true});
}

fn impViewWillStartLiveResize(self: c.id, _: c.SEL) callconv(.c) void {
    objFromId(self).msgSendSuper(nsView(), void, "viewWillStartLiveResize", .{});
    if (ivarPtr(self)) |p| zpugl_on_loop_enter(p);
}

fn impViewDidEndLiveResize(self: c.id, _: c.SEL) callconv(.c) void {
    objFromId(self).msgSendSuper(nsView(), void, "viewDidEndLiveResize", .{});
    if (ivarPtr(self)) |p| zpugl_on_loop_leave(p);
}

fn impWindowWillStartLiveResize(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    if (ivarPtr(self)) |p| zpugl_on_resizing(p, true);
    sendConfigure(self, false);
}

/// AppKit also asks when it fits a window on the screen. setSize then gets that size, elsewhere the aspect makes the
/// window no higher than proposed, only a drag may.
fn impWindowWillResize(self: c.id, _: c.SEL, sender: c.id, frame_size: NSSize) callconv(.c) NSSize {
    const p = ivarPtr(self) orelse return frame_size;
    if (wordIvar(self, "settingSize").* != 0) return frame_size;
    const win = objFromId(sender);
    const frame = win.msgSend(NSRect, "frame", .{});
    const content = win.msgSend(NSRect, "contentRectForFrameRect:", .{NSRect{ .origin = frame.origin, .size = frame_size }});
    var size: [2]f64 = .{ content.size.width, content.size.height };
    zpugl_on_constrain(p, &size, false);
    if (size[1] > content.size.height and !win.msgSend(bool, "inLiveResize", .{})) {
        size = .{ content.size.width, content.size.height };
        zpugl_on_constrain(p, &size, true);
    }
    const out = win.msgSend(NSRect, "frameRectForContentRect:", .{NSRect{ .origin = content.origin, .size = .{ .width = @round(size[0]), .height = @round(size[1]) } }});
    return out.size;
}

fn impWindowDidEndLiveResize(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    if (ivarPtr(self)) |p| zpugl_on_resizing(p, false);
    sendConfigure(self, false);
}

fn impOcclusionChanged(self: c.id, _: c.SEL, note: c.id) callconv(.c) void {
    const win = objFromId(self).msgSend(c.id, "window", .{}) orelse return;
    if (objFromId(note).msgSend(c.id, "object", .{}) != win) return;
    if (wordIvar(self, "exposeMissed").* != 0 and objFromId(win).msgSend(bool, "isVisible", .{})) objFromId(self).msgSend(void, "setNeedsDisplay:", .{true});
    sendConfigure(self, false);
}

fn impKeyWindowChanged(self: c.id, _: c.SEL, note: c.id) callconv(.c) void {
    const win = objFromId(self).msgSend(c.id, "window", .{}) orelse return;
    if (objFromId(note).msgSend(c.id, "object", .{}) == win) setFocused(self, zpugl_mac_has_focus(@intFromPtr(self)));
}

const window_notes = [_]struct { [*:0]const u8, [:0]const u8 }{
    .{ "NSWindowDidChangeOcclusionStateNotification", "zpuglOcclusionChanged:" },
    .{ "NSWindowDidBecomeKeyNotification", "zpuglKeyWindowChanged:" },
    .{ "NSWindowDidResignKeyNotification", "zpuglKeyWindowChanged:" },
};

const NSWindowOcclusionStateVisible: NSUInteger = 1 << 1;

export fn zpugl_mac_is_occluded(native: usize) bool {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const win = viewWindow(native) orelse return false;
    return win.msgSend(NSUInteger, "occlusionState", .{}) & NSWindowOcclusionStateVisible == 0;
}

fn buttonImpl(self: c.id, event: c.id, press: bool, btn: u32) void {
    const ev = objFromId(event);
    const p = eventPoint(self, ev);
    const time = ev.msgSend(NSTimeInterval, "timestamp", .{});
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    if (ivarPtr(self)) |zp| zpugl_on_button(zp, press, time, p.x, p.y, btn, modsFromFlags(flags));
}

fn impMouseDown(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    focusView(self);
    buttonImpl(self, ev, true, 0);
}
fn impMouseUp(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    buttonImpl(self, ev, false, 0);
}
fn impRightMouseDown(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    buttonImpl(self, ev, true, 1);
}
fn impRightMouseUp(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    buttonImpl(self, ev, false, 1);
}
fn impOtherMouseDown(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    const e = objFromId(ev);
    const n = e.msgSend(NSInteger, "buttonNumber", .{});
    buttonImpl(self, ev, true, @intCast(n));
}
fn impOtherMouseUp(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    const e = objFromId(ev);
    const n = e.msgSend(NSInteger, "buttonNumber", .{});
    buttonImpl(self, ev, false, @intCast(n));
}

fn motionImpl(self: c.id, event: c.id) void {
    const ev = objFromId(event);
    const p = eventPoint(self, ev);
    const time = ev.msgSend(NSTimeInterval, "timestamp", .{});
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    if (ivarPtr(self)) |zp| zpugl_on_motion(zp, time, p.x, p.y, modsFromFlags(flags));
}

fn impMouseMoved(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    motionImpl(self, ev);
}
fn impMouseDragged(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    motionImpl(self, ev);
}
fn impRightMouseDragged(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    motionImpl(self, ev);
}
fn impOtherMouseDragged(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    motionImpl(self, ev);
}

fn impScrollWheel(self: c.id, _: c.SEL, event: c.id) callconv(.c) void {
    const ev = objFromId(event);
    const p = eventPoint(self, ev);
    const div: CGFloat = if (ev.msgSend(bool, "hasPreciseScrollingDeltas", .{})) 20 else 1;
    const dx = ev.msgSend(CGFloat, "scrollingDeltaX", .{}) / div;
    const dy = ev.msgSend(CGFloat, "scrollingDeltaY", .{}) / div;
    const time = ev.msgSend(NSTimeInterval, "timestamp", .{});
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    if (ivarPtr(self)) |zp| zpugl_on_scroll(zp, time, p.x, p.y, dx, dy, modsFromFlags(flags));
}

fn eventPoint(self: c.id, ev: objc.Object) NSPoint {
    return objFromId(self).msgSend(NSPoint, "convertPoint:fromView:", .{ ev.msgSend(NSPoint, "locationInWindow", .{}), @as(c.id, null) });
}

fn pointerPoint(self: c.id) NSPoint {
    const win = objFromId(self).msgSend(c.id, "window", .{}) orelse return .{ .x = 0, .y = 0 };
    return objFromId(self).msgSend(NSPoint, "convertPoint:fromView:", .{ objFromId(win).msgSend(NSPoint, "mouseLocationOutsideOfEventStream", .{}), @as(c.id, null) });
}

fn keyFromEvent(ev: objc.Object) struct { key: u32, has_text: bool, utf8: [*:0]const u8 } {
    const chars_ig = ev.msgSend(c.id, "charactersIgnoringModifiers", .{});
    const keycode = ev.msgSend(u16, "keyCode", .{});
    var k: u32 = 0;
    if (chars_ig) |ig| {
        const ig_obj: objc.Object = .{ .value = ig };
        const len = ig_obj.msgSend(NSUInteger, "length", .{});
        if (len > 0) {
            var u = ig_obj.msgSend(u16, "characterAtIndex:", .{@as(NSUInteger, 0)});
            // Pugl contract: key is unmodified keysym, ASCII letters lowercased.
            if (u >= 'A' and u <= 'Z') u += 0x20;
            k = switch (keycode) {
                0x7A => 0xE000,
                0x78 => 0xE001,
                0x63 => 0xE002,
                0x76 => 0xE003,
                0x60 => 0xE004,
                0x61 => 0xE005,
                0x62 => 0xE006,
                0x64 => 0xE007,
                0x65 => 0xE008,
                0x6D => 0xE009,
                0x67 => 0xE00A,
                0x6F => 0xE00B,
                0x7E => 0xE036,
                0x7D => 0xE038,
                0x7B => 0xE035,
                0x7C => 0xE037,
                0x74 => 0xE031,
                0x79 => 0xE032,
                0x73 => 0xE034,
                0x77 => 0xE033,
                0x75 => 0x007F,
                0x35 => 0x001B,
                0x24 => 0x000D,
                0x30 => 0x0009,
                0x33 => 0x0008,
                0x31 => 0x0020,
                else => if (u < 0xF700) @as(u32, u) else 0,
            };
        }
    }
    var utf8: [*:0]const u8 = "";
    var has_text = false;
    const chars = ev.msgSend(c.id, "characters", .{});
    if (chars) |s| {
        const so: objc.Object = .{ .value = s };
        const slen = so.msgSend(NSUInteger, "length", .{});
        if (slen > 0 and k >= 0x20 and k < 0xE000) {
            utf8 = so.msgSend([*:0]const u8, "UTF8String", .{});
            has_text = true;
        }
    }
    return .{ .key = k, .has_text = has_text, .utf8 = utf8 };
}

fn impKeyDown(self: c.id, _: c.SEL, event: c.id) callconv(.c) void {
    const ev = objFromId(event);
    const time = ev.msgSend(NSTimeInterval, "timestamp", .{});
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    const keycode = ev.msgSend(u16, "keyCode", .{});
    const k = keyFromEvent(ev);
    const zp = ivarPtr(self) orelse return;
    wordIvar(self, "menuKey").* = 0;
    if (zpugl_ignores_repeat(zp) and ev.msgSend(bool, "isARepeat", .{})) return;
    const p = eventPoint(self, ev);
    const composed = composedKey(keycode);
    wordIvar(self, composed.name).* &= ~composed.bit;
    if (textContext(self)) |ctx| {
        const view = objFromId(self).retain();
        defer view.release();
        const composing = impHasMarkedText(self, undefined);
        const input = handleKey(self, ctx, ev);
        defer input.text.release();
        const text = input.text.msgSend(?[*:0]const u8, "UTF8String", .{}) orelse "";
        if (composing) sendText(self, time, p, keycode, text, flags);
        if (input.command or if (composing) !input.handled else text[0] != 0 or !impHasMarkedText(self, undefined)) {
            zpugl_on_key(ivarPtr(self) orelse return, true, time, p.x, p.y, keycode, k.key, modsFromFlags(flags));
        } else wordIvar(self, composed.name).* |= composed.bit;
        if (!composing) sendText(self, time, p, keycode, text, flags);
        return;
    }
    zpugl_on_key(zp, true, time, p.x, p.y, keycode, k.key, modsFromFlags(flags));
    if (textContext(self)) |ctx| {
        _ = ctx.msgSend(bool, "handleEvent:", .{ev});
        return;
    }
    const command = flags & NSEventModifierFlagCommand != 0 or (flags & NSEventModifierFlagControl != 0 and flags & NSEventModifierFlagOption == 0);
    if (k.has_text and !command) sendText(self, time, p, keycode, k.utf8, flags);
}

inline fn textContext(view: c.id) ?objc.Object {
    return objFromId(c.object_getIvar(view, c.object_getInstanceVariable(view, "textInputContext", null)) orelse return null);
}

/// The keys whose press went to the input method, their release goes there too.
fn composedKey(keycode: u16) struct { name: [:0]const u8, bit: usize } {
    return .{ .name = if (keycode & 64 == 0) "composedLow" else "composedHigh", .bit = @as(usize, 1) << @as(u6, @truncate(keycode)) };
}

/// Hands a key to the input method. Collects the text it inserts and whether it asks for a command, the events follow
/// afterwards because only then it is known whether the key belongs to a composition.
fn handleKey(self: c.id, ctx: objc.Object, ev: objc.Object) struct { text: objc.Object, command: bool, handled: bool } {
    const text = nsClass("NSMutableString").msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "init", .{});
    const context = ctx.retain();
    defer context.release();
    setIvar(self, "keyText", text.value);
    defer setIvar(self, "keyText", null);
    wordIvar(self, "keyCommand").* = 0;
    const handled = context.msgSend(bool, "handleEvent:", .{ev});
    return .{ .text = text, .command = wordIvar(self, "keyCommand").* != 0, .handled = handled };
}

/// One text event per character, TextEvent.string holds 8 bytes.
fn sendText(self: c.id, time: f64, p: NSPoint, keycode: u16, utf8: [*:0]const u8, flags: NSUInteger) void {
    var it = (std.unicode.Utf8View.init(std.mem.span(utf8)) catch return).iterator();
    while (it.nextCodepointSlice()) |char| {
        var buf: [5]u8 = @splat(0);
        @memcpy(buf[0..char.len], char);
        zpugl_on_text(ivarPtr(self) orelse return, time, p.x, p.y, keycode, std.unicode.utf8Decode(char) catch unreachable, buf[0..4 :0], modsFromFlags(flags));
    }
}

fn impKeyUp(self: c.id, _: c.SEL, event: c.id) callconv(.c) void {
    const ev = objFromId(event);
    const time = ev.msgSend(NSTimeInterval, "timestamp", .{});
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    const keycode = ev.msgSend(u16, "keyCode", .{});
    const composed = composedKey(keycode);
    const pressed = wordIvar(self, composed.name);
    if (pressed.* & composed.bit != 0) {
        pressed.* &= ~composed.bit;
        return;
    }
    const k = keyFromEvent(ev);
    const p = eventPoint(self, ev);
    const menu_key = wordIvar(self, "menuKey").*;
    wordIvar(self, "menuKey").* = 0;
    if (menu_key != 0 and menu_key == k.key) return;
    if (ivarPtr(self)) |zp| zpugl_on_key(zp, false, time, p.x, p.y, keycode, k.key, modsFromFlags(flags));
}

/// Left and right share one modifier flag, the device bits tell them apart. Synthetic events may lack them, then the flag counts.
fn impFlagsChanged(self: c.id, _: c.SEL, event: c.id) callconv(.c) void {
    const ev = objFromId(event);
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    const keycode = ev.msgSend(u16, "keyCode", .{});
    const mask: NSUInteger, const own: NSUInteger, const other: NSUInteger, const key: u32 = switch (keycode) {
        0x38 => .{ NSEventModifierFlagShift, NX_DEVICELSHIFTKEYMASK, NX_DEVICERSHIFTKEYMASK, 0xE051 },
        0x3C => .{ NSEventModifierFlagShift, NX_DEVICERSHIFTKEYMASK, NX_DEVICELSHIFTKEYMASK, 0xE052 },
        0x3B => .{ NSEventModifierFlagControl, NX_DEVICELCTLKEYMASK, NX_DEVICERCTLKEYMASK, 0xE053 },
        0x3E => .{ NSEventModifierFlagControl, NX_DEVICERCTLKEYMASK, NX_DEVICELCTLKEYMASK, 0xE054 },
        0x3A => .{ NSEventModifierFlagOption, NX_DEVICELALTKEYMASK, NX_DEVICERALTKEYMASK, 0xE055 },
        0x3D => .{ NSEventModifierFlagOption, NX_DEVICERALTKEYMASK, NX_DEVICELALTKEYMASK, 0xE056 },
        0x37 => .{ NSEventModifierFlagCommand, NX_DEVICELCMDKEYMASK, NX_DEVICERCMDKEYMASK, 0xE057 },
        0x36 => .{ NSEventModifierFlagCommand, NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK, 0xE058 },
        0x39 => .{ NSEventModifierFlagCapsLock, 0, 0, 0xE047 },
        else => return,
    };
    const held = flags & mask != 0;
    const sided = flags & (own | other) != 0;
    const press = if (held and sided) flags & own != 0 else held;
    const zp = ivarPtr(self) orelse return;
    const p = eventPoint(self, ev);
    zpugl_on_key(zp, press, ev.msgSend(NSTimeInterval, "timestamp", .{}), p.x, p.y, keycode, key, modsFromFlags(flags));
}

fn impAcceptsFirstMouse(_: c.id, _: c.SEL, _: c.id) callconv(.c) bool {
    return true;
}

fn crossImpl(self: c.id, event: c.id, entered: bool) void {
    const ev = objFromId(event);
    const p = eventPoint(self, ev);
    const time = ev.msgSend(NSTimeInterval, "timestamp", .{});
    const flags = ev.msgSend(NSUInteger, "modifierFlags", .{});
    if (ivarPtr(self)) |zp| zpugl_on_pointer_cross(zp, entered, time, p.x, p.y, modsFromFlags(flags), 0);
}

fn impMouseEntered(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    if (ivarPtr(self) == null) return;
    wordIvar(self, "tracked").* = 1;
    nsCursor(wordIvar(self, "cursor").*).msgSend(void, "set", .{});
    crossImpl(self, ev, true);
}
fn impMouseExited(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    wordIvar(self, "tracked").* = 0;
    nsCursor(0).msgSend(void, "set", .{});
    crossImpl(self, ev, false);
}

fn impCursorUpdate(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    nsCursor(wordIvar(self, "cursor").*).msgSend(void, "set", .{});
}

fn inKeyWindow(view: c.id) bool {
    const win = objFromId(view).msgSend(c.id, "window", .{}) orelse return false;
    return objFromId(win).msgSend(bool, "isKeyWindow", .{});
}

/// Sends focus_in or focus_out when the focus of the view changed.
fn setFocused(view: c.id, focused: bool) void {
    const zp = ivarPtr(view) orelse return;
    const last = wordIvar(view, "focused");
    if (last.* == @intFromBool(focused)) return;
    last.* = @intFromBool(focused);
    zpugl_on_focus(zp, focused, 0);
}

fn impBecomeFirstResponder(self: c.id, _: c.SEL) callconv(.c) bool {
    const r = objFromId(self).msgSendSuper(nsView(), bool, "becomeFirstResponder", .{});
    if (!focus_switch) setFocused(self, inKeyWindow(self));
    return r;
}
fn impResignFirstResponder(self: c.id, _: c.SEL) callconv(.c) bool {
    const r = objFromId(self).msgSendSuper(nsView(), bool, "resignFirstResponder", .{});
    if (!focus_switch) setFocused(self, false);
    return r;
}

// --- Text proxy ---
// Hosts such as REAPER keep Space and other shortcuts for themselves unless the
// focused view is an NSTextView. While dvui edits text, a zero-sized NSTextView
// subview is first responder and hands every key to the pugl view.

inline fn textInputActive(view: c.id) bool {
    return c.object_getIvar(view, c.object_getInstanceVariable(view, "textInputContext", null)) != null;
}

inline fn textProxy(view: c.id) c.id {
    return c.object_getIvar(view, c.object_getInstanceVariable(view, "textProxy", null));
}

fn focusView(view: c.id) void {
    const win = objFromId(view).msgSend(c.id, "window", .{}) orelse return;
    const proxy = textProxy(view);
    const target = if (proxy != null and textInputActive(view)) proxy else view;
    const fr = objFromId(win).msgSend(c.id, "firstResponder", .{});
    if (fr == target) return;
    focus_switch = fr == view or (proxy != null and fr == proxy);
    defer focus_switch = false;
    objFromId(win).msgSend(void, "makeFirstResponder:", .{objFromId(target)});
}

fn proxyView(self: c.id) ?objc.Object {
    const sv = objFromId(self).msgSend(c.id, "superview", .{}) orelse return null;
    return objFromId(sv);
}
fn impProxyKeyDown(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    if (proxyView(self)) |v| v.msgSend(void, "keyDown:", .{objFromId(ev)});
}
fn impProxyKeyUp(self: c.id, _: c.SEL, ev: c.id) callconv(.c) void {
    if (proxyView(self)) |v| v.msgSend(void, "keyUp:", .{objFromId(ev)});
}
fn impProxyBecomeFirstResponder(self: c.id, _: c.SEL) callconv(.c) bool {
    const r = objFromId(self).msgSendSuper(nsClass("NSTextView"), bool, "becomeFirstResponder", .{});
    if (!focus_switch) if (proxyView(self)) |v| setFocused(v.value, inKeyWindow(self));
    return r;
}
fn impProxyResignFirstResponder(self: c.id, _: c.SEL) callconv(.c) bool {
    const r = objFromId(self).msgSendSuper(nsClass("NSTextView"), bool, "resignFirstResponder", .{});
    if (!focus_switch) if (proxyView(self)) |v| setFocused(v.value, false);
    return r;
}
fn impProxyInputContext(self: c.id, _: c.SEL) callconv(.c) c.id {
    const v = proxyView(self) orelse return null;
    return c.object_getIvar(v.value, c.object_getInstanceVariable(v.value, "textInputContext", null));
}
fn impProxyValidate(_: c.id, _: c.SEL, _: c.id) callconv(.c) bool {
    return true;
}
fn impProxyDrawRect(_: c.id, _: c.SEL, _: NSRect) callconv(.c) void {}
fn proxyForward(self: c.id, comptime sel: [:0]const u8) void {
    if (proxyView(self)) |v| v.msgSend(void, sel, .{@as(c.id, null)});
}
fn impProxyCut(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    proxyForward(self, "cut:");
}
fn impProxyCopy(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    proxyForward(self, "copy:");
}
fn impProxyPaste(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    proxyForward(self, "paste:");
}
fn impProxySelectAll(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    proxyForward(self, "selectAll:");
}

fn ensureTextProxyClass() objc.Class {
    if (text_proxy_class) |cls| return cls;
    const cls = objc.allocateClassPair(nsClass("NSTextView"), textProxyClassName()).?;
    std.debug.assert(cls.addMethod("keyDown:", impProxyKeyDown));
    std.debug.assert(cls.addMethod("keyUp:", impProxyKeyUp));
    std.debug.assert(cls.addMethod("becomeFirstResponder", impProxyBecomeFirstResponder));
    std.debug.assert(cls.addMethod("resignFirstResponder", impProxyResignFirstResponder));
    std.debug.assert(cls.addMethod("inputContext", impProxyInputContext));
    std.debug.assert(cls.addMethod("validateMenuItem:", impProxyValidate));
    std.debug.assert(cls.addMethod("validateUserInterfaceItem:", impProxyValidate));
    std.debug.assert(cls.addMethod("drawRect:", impProxyDrawRect));
    std.debug.assert(cls.addMethod("cut:", impProxyCut));
    std.debug.assert(cls.addMethod("copy:", impProxyCopy));
    std.debug.assert(cls.addMethod("paste:", impProxyPaste));
    std.debug.assert(cls.addMethod("selectAll:", impProxySelectAll));
    objc.registerClassPair(cls);
    text_proxy_class = cls;
    return cls;
}

fn ensureTextProxy(view: c.id) void {
    if (textProxy(view) != null) return;
    const proxy = ensureTextProxyClass().msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithFrame:", .{std.mem.zeroes(NSRect)});
    objFromId(view).msgSend(void, "addSubview:", .{proxy});
    proxy.release();
    c.object_setIvar(view, c.object_getInstanceVariable(view, "textProxy", null), proxy.value);
}

// --- NSDraggingDestination ---

const NSDragOperationNone: NSUInteger = 0;
const NSDragOperationCopy: NSUInteger = 1;
const NSDragOperationLink: NSUInteger = 2;
const NSDragOperationMove: NSUInteger = 16;
const NSDragOperationPrivate: NSUInteger = 64;

inline fn dropIvarsGet(self: c.id) struct { drag_source: c.id, drop_types: c.id, accepted_idx: usize, marked_text: c.id, drag_op: NSUInteger } {
    const ds = c.object_getInstanceVariable(self, "dragSource", null);
    const dt = c.object_getInstanceVariable(self, "dropTypes", null);
    const mt = c.object_getInstanceVariable(self, "markedText", null);
    return .{
        .drag_source = c.object_getIvar(self, ds),
        .drop_types = c.object_getIvar(self, dt),
        .accepted_idx = getIvarSmall(self, "acceptedDragTypeIndex"),
        .marked_text = c.object_getIvar(self, mt),
        .drag_op = getIvarSmall(self, "dragOp"),
    };
}

inline fn setIvar(self: c.id, name: [*:0]const u8, val: ?*anyopaque) void {
    const iv = c.object_getInstanceVariable(self, name, null);
    c.object_setIvar(self, iv, @ptrCast(@alignCast(val)));
}

// For storing small integers (<= usize >> 3) packed as ivar pointers, shift left 3 to keep 8-byte alignment.
inline fn setIvarSmall(self: c.id, name: [*:0]const u8, val: usize) void {
    const iv = c.object_getInstanceVariable(self, name, null);
    const shifted: usize = val << 3;
    c.object_setIvar(self, iv, @ptrFromInt(shifted));
}

inline fn getIvarSmall(self: c.id, name: [*:0]const u8) usize {
    const iv = c.object_getInstanceVariable(self, name, null);
    return @intFromPtr(c.object_getIvar(self, iv)) >> 3;
}

fn dragPoint(self: c.id, sender: c.id) NSPoint {
    return objFromId(self).msgSend(NSPoint, "convertPoint:fromView:", .{ objFromId(sender).msgSend(NSPoint, "draggingLocation", .{}), @as(c.id, null) });
}

fn endDrag(self: c.id) void {
    setIvar(self, "dragSource", null);
    setIvarSmall(self, "dragOp", NSDragOperationNone);
    setIvarSmall(self, "acceptedDragTypeIndex", 0);
}

fn impDraggingMoved(self: c.id, _: c.SEL, sender: c.id) callconv(.c) c_ulong {
    const view = objFromId(self).retain();
    defer view.release();
    endDrag(self);
    setIvar(self, "dragSource", sender);
    if (zpugl_mac_get_num_clipboard_types(@intFromPtr(self), 1) == 0) return NSDragOperationNone;
    const at = dragPoint(self, sender);
    if (ivarPtr(self)) |p| zpugl_on_data_offer(p, zpugl_mac_get_time(), at.x, at.y, 1);
    return dropIvarsGet(self).drag_op;
}

fn impDraggingExited(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    endDrag(self);
}

fn impPrepareForDragOperation(_: c.id, _: c.SEL, _: c.id) callconv(.c) bool {
    return true;
}

fn impPerformDragOperation(self: c.id, _: c.SEL, sender: c.id) callconv(.c) bool {
    const view = objFromId(self).retain();
    defer view.release();
    defer endDrag(self);
    const accepted = dropIvarsGet(self).accepted_idx;
    if (accepted == 0) return false;
    const at = dragPoint(self, sender);
    if (ivarPtr(self)) |p| zpugl_on_data(p, zpugl_mac_get_time(), at.x, at.y, 1, @intCast(accepted - 1));
    return true;
}

// --- NSTextInputClient ---

fn impHasMarkedText(self: c.id, _: c.SEL) callconv(.c) bool {
    const iv = dropIvarsGet(self);
    if (iv.marked_text == null) return false;
    const mt: objc.Object = .{ .value = iv.marked_text };
    return mt.msgSend(NSUInteger, "length", .{}) > 0;
}

const NSRange = extern struct { location: c_ulong, length: c_ulong };
const NSNotFound: c_ulong = std.math.maxInt(c_ulong);

fn impMarkedRange(self: c.id, _: c.SEL) callconv(.c) NSRange {
    const iv = dropIvarsGet(self);
    if (iv.marked_text != null) {
        const mt: objc.Object = .{ .value = iv.marked_text };
        const len = mt.msgSend(NSUInteger, "length", .{});
        if (len > 0) return .{ .location = 0, .length = len - 1 };
    }
    return .{ .location = NSNotFound, .length = 0 };
}

fn impSelectedRange(_: c.id, _: c.SEL) callconv(.c) NSRange {
    return .{ .location = NSNotFound, .length = 0 };
}

fn impSetMarkedText(self: c.id, _: c.SEL, string: c.id, _: NSRange, _: NSRange) callconv(.c) void {
    const iv = dropIvarsGet(self);
    if (iv.marked_text != null) {
        (objc.Object{ .value = iv.marked_text }).release();
    }
    if (string == null) {
        setIvar(self, "markedText", null);
        return;
    }
    const NSAttributedString = nsClass("NSAttributedString");
    const NSMutableAttributedString = nsClass("NSMutableAttributedString");
    const so: objc.Object = .{ .value = string };
    const is_attr = so.msgSend(bool, "isKindOfClass:", .{NSAttributedString});
    const new = if (is_attr)
        NSMutableAttributedString.msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithAttributedString:", .{so})
    else
        NSMutableAttributedString.msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithString:", .{so});
    setIvar(self, "markedText", new.value);
}

fn impUnmarkText(self: c.id, _: c.SEL) callconv(.c) void {
    const iv = dropIvarsGet(self);
    if (iv.marked_text != null) {
        const mt: objc.Object = .{ .value = iv.marked_text };
        const ms = mt.msgSend(objc.Object, "mutableString", .{});
        const empty = nsClass("NSString").msgSend(objc.Object, "string", .{});
        ms.msgSend(void, "setString:", .{empty});
    }
}

fn impValidAttributesForMarkedText(_: c.id, _: c.SEL) callconv(.c) c.id {
    return nsClass("NSArray").msgSend(objc.Object, "array", .{}).value;
}

fn impAttributedSubstringForProposedRange(_: c.id, _: c.SEL, _: NSRange, _: ?*NSRange) callconv(.c) c.id {
    return null;
}

fn impCharacterIndexForPoint(_: c.id, _: c.SEL, _: NSPoint) callconv(.c) c_ulong {
    return 0;
}

fn impFirstRectForCharacterRange(self: c.id, _: c.SEL, _: NSRange, _: ?*NSRange) callconv(.c) NSRect {
    const obj = objFromId(self);
    const rx = @as(CGFloat, @floatFromInt(getIvarSmall(self, "textInputRectX")));
    const ry = @as(CGFloat, @floatFromInt(getIvarSmall(self, "textInputRectY")));
    const rw = @as(CGFloat, @floatFromInt(getIvarSmall(self, "textInputRectW")));
    const rh = @as(CGFloat, @floatFromInt(getIvarSmall(self, "textInputRectH")));
    // Convert from view-local coordinates to screen coordinates as NSTextInputClient requires.
    const local = NSRect{ .origin = .{ .x = rx, .y = ry }, .size = .{ .width = rw, .height = rh } };
    const win_id = obj.msgSend(c.id, "window", .{});
    if (win_id) |w| {
        const win: objc.Object = .{ .value = w };
        const win_rect = obj.msgSend(NSRect, "convertRect:toView:", .{ local, @as(c.id, null) });
        return win.msgSend(NSRect, "convertRectToScreen:", .{win_rect});
    }
    return local;
}

fn impDoCommandBySelector(self: c.id, _: c.SEL, _: c.SEL) callconv(.c) void {
    wordIvar(self, "keyCommand").* = 1;
}

fn impInsertText(self: c.id, _: c.SEL, string: c.id, _: NSRange) callconv(.c) void {
    if (string == null) return;
    const NSAttributedString = nsClass("NSAttributedString");
    const so: objc.Object = .{ .value = string };
    const is_attr = so.msgSend(bool, "isKindOfClass:", .{NSAttributedString});
    const ns_str = if (is_attr) so.msgSend(objc.Object, "string", .{}) else so;
    if (ns_str.msgSend(NSUInteger, "length", .{}) == 0) return;
    impUnmarkText(self, undefined);
    if (c.object_getIvar(self, c.object_getInstanceVariable(self, "keyText", null))) |text| return objFromId(text).msgSend(void, "appendString:", .{ns_str});
    const utf8 = ns_str.msgSend(?[*:0]const u8, "UTF8String", .{}) orelse return;

    const app = nsApp();
    const cur_event = app.msgSend(c.id, "currentEvent", .{});
    var time: f64 = zpugl_mac_get_time();
    var keycode: u16 = 0;
    var flags: NSUInteger = 0;
    if (cur_event) |e| {
        const eo: objc.Object = .{ .value = e };
        time = eo.msgSend(NSTimeInterval, "timestamp", .{});
        flags = eo.msgSend(NSUInteger, "modifierFlags", .{});
        const t = eo.msgSend(NSUInteger, "type", .{});
        if (t == NSEventTypeKeyDown or t == NSEventTypeKeyUp) keycode = eo.msgSend(u16, "keyCode", .{});
    }
    sendText(self, time, pointerPoint(self), keycode, utf8, flags);
}

/// The menu takes the keyDown of its shortcut. Press and release are sent here, impKeyUp drops the keyUp that follows.
fn editKey(self: c.id, key: u32, keycode: u32) void {
    const p = ivarPtr(self) orelse return;
    wordIvar(self, "menuKey").* = key;
    const cmd: u32 = 1 << 3;
    const at = pointerPoint(self);
    zpugl_on_key(p, true, zpugl_mac_get_time(), at.x, at.y, keycode, key, cmd);
    zpugl_on_key(p, false, zpugl_mac_get_time(), at.x, at.y, keycode, key, cmd);
}
fn impCut(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    editKey(self, 'x', 7);
}
fn impCopy(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    editKey(self, 'c', 8);
}
fn impPaste(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    editKey(self, 'v', 9);
}
fn impSelectAll(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    editKey(self, 'a', 0);
}

fn zigViewOfWindow(win: objc.Object) ?*anyopaque {
    const cv = win.msgSend(c.id, "contentView", .{}) orelse return null;
    if (!objFromId(cv).msgSend(bool, "isKindOfClass:", .{ensureViewClass()})) return null;
    return ivarPtr(cv);
}

fn impApplicationShouldTerminate(_: c.id, _: c.SEL, _: c.id) callconv(.c) c_ulong {
    const windows = nsApp().msgSend(objc.Object, "windows", .{});
    const n = windows.msgSend(NSUInteger, "count", .{});
    var i: NSUInteger = 0;
    while (i < n) : (i += 1) {
        const win = windows.msgSend(objc.Object, "objectAtIndex:", .{i});
        if (zigViewOfWindow(win)) |p| zpugl_on_close(p);
    }
    return NSTerminateCancel;
}

fn impTimerFire(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    const t = timerIvarGet(self);
    if (t.view) |v| zpugl_on_timer(v, t.id);
}

// --- Class init ---

fn ensureViewClass() objc.Class {
    if (view_class) |cls| return cls;
    const cls = objc.allocateClassPair(nsView(), viewClassName()).?;
    _ = cls.addIvar("zigView");
    _ = cls.addIvar("dragSource");
    _ = cls.addIvar("dropTypes");
    _ = cls.addIvar("acceptedDragTypeIndex");
    _ = cls.addIvar("markedText");
    _ = cls.addIvar("dragOp");
    _ = cls.addIvar("textInputContext");
    _ = cls.addIvar("textProxy");
    _ = cls.addIvar("textInputRectX");
    _ = cls.addIvar("textInputRectY");
    _ = cls.addIvar("textInputRectW");
    _ = cls.addIvar("textInputRectH");
    _ = cls.addIvar("fullscreenChange");
    _ = cls.addIvar("pendingStyle");
    _ = cls.addIvar("focused");
    _ = cls.addIvar("clientSource");
    _ = cls.addIvar("cursor");
    _ = cls.addIvar("tracked");
    _ = cls.addIvar("exposeMissed");
    _ = cls.addIvar("menuKey");
    _ = cls.addIvar("settingSize");
    _ = cls.addIvar("composedLow");
    _ = cls.addIvar("composedHigh");
    _ = cls.addIvar("keyText");
    _ = cls.addIvar("keyCommand");
    std.debug.assert(cls.addMethod("acceptsFirstResponder", impAcceptsFirstResponder));
    std.debug.assert(cls.addMethod("isFlipped", impIsFlipped));
    std.debug.assert(cls.addMethod("windowShouldClose:", impWindowShouldClose));
    std.debug.assert(cls.addMethod("windowDidMiniaturize:", impWindowStateChanged));
    std.debug.assert(cls.addMethod("windowDidDeminiaturize:", impWindowStateChanged));
    std.debug.assert(cls.addMethod("windowDidMove:", impWindowStateChanged));
    std.debug.assert(cls.addMethod("windowWillEnterFullScreen:", impFullscreenWillChange));
    std.debug.assert(cls.addMethod("windowWillExitFullScreen:", impFullscreenWillChange));
    std.debug.assert(cls.addMethod("windowDidEnterFullScreen:", impFullscreenDidChange));
    std.debug.assert(cls.addMethod("windowDidExitFullScreen:", impFullscreenDidChange));
    std.debug.assert(cls.addMethod("zpuglApplyPendingStyle", impApplyPendingStyle));
    std.debug.assert(cls.addMethod("windowDidFailToEnterFullScreen:", impFullscreenDidFail));
    std.debug.assert(cls.addMethod("windowDidFailToExitFullScreen:", impFullscreenDidFail));
    std.debug.assert(cls.addMethod("windowWillStartLiveResize:", impWindowWillStartLiveResize));
    std.debug.assert(cls.addMethod("windowDidEndLiveResize:", impWindowDidEndLiveResize));
    std.debug.assert(cls.addMethod("windowWillResize:toSize:", impWindowWillResize));
    std.debug.assert(cls.addMethod("viewDidChangeBackingProperties", impBackingPropertiesChanged));
    std.debug.assert(cls.addMethod("viewWillStartLiveResize", impViewWillStartLiveResize));
    std.debug.assert(cls.addMethod("viewDidEndLiveResize", impViewDidEndLiveResize));
    std.debug.assert(cls.addMethod("zpuglOcclusionChanged:", impOcclusionChanged));
    std.debug.assert(cls.addMethod("zpuglKeyWindowChanged:", impKeyWindowChanged));
    std.debug.assert(cls.addMethod("drawRect:", impDrawRect));
    std.debug.assert(cls.addMethod("setFrameSize:", impSetFrameSize));
    std.debug.assert(cls.addMethod("setFrameOrigin:", impSetFrameOrigin));
    std.debug.assert(cls.addMethod("mouseDown:", impMouseDown));
    std.debug.assert(cls.addMethod("mouseUp:", impMouseUp));
    std.debug.assert(cls.addMethod("rightMouseDown:", impRightMouseDown));
    std.debug.assert(cls.addMethod("rightMouseUp:", impRightMouseUp));
    std.debug.assert(cls.addMethod("otherMouseDown:", impOtherMouseDown));
    std.debug.assert(cls.addMethod("otherMouseUp:", impOtherMouseUp));
    std.debug.assert(cls.addMethod("mouseMoved:", impMouseMoved));
    std.debug.assert(cls.addMethod("mouseDragged:", impMouseDragged));
    std.debug.assert(cls.addMethod("rightMouseDragged:", impRightMouseDragged));
    std.debug.assert(cls.addMethod("otherMouseDragged:", impOtherMouseDragged));
    std.debug.assert(cls.addMethod("scrollWheel:", impScrollWheel));
    std.debug.assert(cls.addMethod("keyDown:", impKeyDown));
    std.debug.assert(cls.addMethod("keyUp:", impKeyUp));
    std.debug.assert(cls.addMethod("flagsChanged:", impFlagsChanged));
    std.debug.assert(cls.addMethod("acceptsFirstMouse:", impAcceptsFirstMouse));
    std.debug.assert(cls.addMethod("mouseEntered:", impMouseEntered));
    std.debug.assert(cls.addMethod("mouseExited:", impMouseExited));
    std.debug.assert(cls.addMethod("cursorUpdate:", impCursorUpdate));
    std.debug.assert(cls.addMethod("becomeFirstResponder", impBecomeFirstResponder));
    std.debug.assert(cls.addMethod("resignFirstResponder", impResignFirstResponder));
    // NSDraggingDestination
    std.debug.assert(cls.addMethod("draggingEntered:", impDraggingMoved));
    std.debug.assert(cls.addMethod("draggingUpdated:", impDraggingMoved));
    std.debug.assert(cls.addMethod("draggingExited:", impDraggingExited));
    std.debug.assert(cls.addMethod("prepareForDragOperation:", impPrepareForDragOperation));
    std.debug.assert(cls.addMethod("performDragOperation:", impPerformDragOperation));
    // NSTextInputClient
    std.debug.assert(cls.addMethod("hasMarkedText", impHasMarkedText));
    std.debug.assert(cls.addMethod("markedRange", impMarkedRange));
    std.debug.assert(cls.addMethod("selectedRange", impSelectedRange));
    std.debug.assert(cls.addMethod("setMarkedText:selectedRange:replacementRange:", impSetMarkedText));
    std.debug.assert(cls.addMethod("unmarkText", impUnmarkText));
    std.debug.assert(cls.addMethod("validAttributesForMarkedText", impValidAttributesForMarkedText));
    std.debug.assert(cls.addMethod("attributedSubstringForProposedRange:actualRange:", impAttributedSubstringForProposedRange));
    std.debug.assert(cls.addMethod("characterIndexForPoint:", impCharacterIndexForPoint));
    std.debug.assert(cls.addMethod("firstRectForCharacterRange:actualRange:", impFirstRectForCharacterRange));
    std.debug.assert(cls.addMethod("doCommandBySelector:", impDoCommandBySelector));
    std.debug.assert(cls.addMethod("insertText:replacementRange:", impInsertText));
    // NSTextInputContext only calls insertText:replacementRange: on clients
    // that declare the protocol; without it handleEvent: eats every key.
    if (c.objc_getProtocol("NSTextInputClient")) |proto| _ = c.class_addProtocol(cls.value, proto);
    std.debug.assert(cls.addMethod("cut:", impCut));
    std.debug.assert(cls.addMethod("copy:", impCopy));
    std.debug.assert(cls.addMethod("paste:", impPaste));
    std.debug.assert(cls.addMethod("selectAll:", impSelectAll));
    objc.registerClassPair(cls);
    view_class = cls;
    return cls;
}

fn impMakeBackingLayer(self: c.id, _: c.SEL) callconv(.c) c.id {
    const layer = nsClass("CAMetalLayer").msgSend(objc.Object, "layer", .{});
    layer.msgSend(void, "setDelegate:", .{self});
    return layer.value;
}

fn impMetalSetNeedsDisplay(self: c.id, _: c.SEL, flag: bool) callconv(.c) void {
    if (flag) wordIvar(self, "displayRequested").* = 1;
    objFromId(self).msgSendSuper(ensureViewClass(), void, "setNeedsDisplay:", .{flag});
}

fn impMetalSetNeedsDisplayInRect(self: c.id, _: c.SEL, rect: NSRect) callconv(.c) void {
    wordIvar(self, "displayRequested").* = 1;
    objFromId(self).msgSendSuper(ensureViewClass(), void, "setNeedsDisplayInRect:", .{rect});
}

fn impMetalDisplayLayer(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    const requested = wordIvar(self, "displayRequested");
    if (requested.* == 0) return;
    requested.* = 0;
    exposeIfVisible(self, objFromId(self).msgSend(NSRect, "bounds", .{}));
}

fn ensureMetalViewClass() objc.Class {
    if (metal_view_class) |cls| return cls;
    const cls = objc.allocateClassPair(ensureViewClass(), metalViewClassName()).?;
    _ = cls.addIvar("displayRequested");
    std.debug.assert(cls.addMethod("makeBackingLayer", impMakeBackingLayer));
    std.debug.assert(cls.addMethod("setNeedsDisplay:", impMetalSetNeedsDisplay));
    std.debug.assert(cls.addMethod("setNeedsDisplayInRect:", impMetalSetNeedsDisplayInRect));
    std.debug.assert(cls.addMethod("displayLayer:", impMetalDisplayLayer));
    objc.registerClassPair(cls);
    metal_view_class = cls;
    return cls;
}

fn ensureTimerClass() objc.Class {
    if (timer_class) |cls| return cls;
    const cls = objc.allocateClassPair(nsObject(), timerClassName()).?;
    _ = cls.addIvar("zigView");
    _ = cls.addIvar("timerId");
    std.debug.assert(cls.addMethod("fire:", impTimerFire));
    objc.registerClassPair(cls);
    timer_class = cls;
    return cls;
}

fn ensureAppDelegateClass() objc.Class {
    if (app_delegate_class) |cls| return cls;
    const cls = objc.allocateClassPair(nsObject(), appDelegateClassName()).?;
    std.debug.assert(cls.addMethod("applicationShouldTerminate:", impApplicationShouldTerminate));
    objc.registerClassPair(cls);
    app_delegate_class = cls;
    return cls;
}

fn nsString(s: [*:0]const u8) objc.Object {
    return nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{s});
}

fn menuItem(title: objc.Object, action: ?[:0]const u8, key: [*:0]const u8) objc.Object {
    const sel: c.SEL = if (action) |a| objc.sel(a).value else null;
    return nsClass("NSMenuItem").msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithTitle:action:keyEquivalent:", .{ title, sel, nsString(key) });
}

fn addSubmenu(bar: objc.Object, title: [*:0]const u8, items: []const objc.Object) void {
    const menu = nsClass("NSMenu").msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithTitle:", .{nsString(title)});
    for (items) |item| menu.msgSend(void, "addItem:", .{item});
    const holder = menuItem(nsString(title), null, "");
    holder.msgSend(void, "setSubmenu:", .{menu});
    bar.msgSend(void, "addItem:", .{holder});
}

fn installAppMenu(app: objc.Object) void {
    if (app.msgSend(c.id, "delegate", .{}) == null) {
        const delegate = ensureAppDelegateClass().msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "init", .{});
        app.msgSend(void, "setDelegate:", .{delegate});
    }
    if (app.msgSend(c.id, "mainMenu", .{}) != null) return;
    const name = nsClass("NSProcessInfo").msgSend(objc.Object, "processInfo", .{}).msgSend(objc.Object, "processName", .{});
    const quit_title = nsString("Quit ").msgSend(objc.Object, "stringByAppendingString:", .{name});
    const bar = nsClass("NSMenu").msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "init", .{});
    addSubmenu(bar, "", &.{menuItem(quit_title, "terminate:", "q")});
    addSubmenu(bar, "Edit", &.{
        menuItem(nsString("Cut"), "cut:", "x"),
        menuItem(nsString("Copy"), "copy:", "c"),
        menuItem(nsString("Paste"), "paste:", "v"),
        menuItem(nsString("Select All"), "selectAll:", "a"),
    });
    app.msgSend(void, "setMainMenu:", .{bar});
}

// --- Helpers ---

inline fn nsClass(name: [:0]const u8) objc.Class {
    return objc.getClass(name).?;
}

fn nsApp() objc.Object {
    return nsClass("NSApplication").msgSend(objc.Object, "sharedApplication", .{});
}

fn isMainThread() bool {
    return nsClass("NSThread").msgSend(bool, "isMainThread", .{});
}

// --- Exported C ABI for backend/macos.zig ---

// Tracking area so the view gets mouseMoved: by geometry rather than only via
// first-responder routing. Required for embedded child views — they are never
// made first responder, so without this they receive no hover events.
fn addTrackingArea(view: objc.Object) void {
    const bounds = view.msgSend(NSRect, "bounds", .{});
    const area = nsClass("NSTrackingArea")
        .msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithRect:options:owner:userInfo:", .{
        bounds,
        NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect,
        view,
        @as(c.id, null),
    });
    view.msgSend(void, "addTrackingArea:", .{area});
}

export fn zpugl_mac_create_view(
    view_ptr: *anyopaque,
    parent_native: usize,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    resizable: bool,
    dark_frame: bool,
    has_pos: bool,
    metal: bool,
) usize {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (!isMainThread()) return 0;

    const app = nsApp();
    const running = app.msgSend(bool, "isRunning", .{});
    if (!running) {
        app.msgSend(void, "setActivationPolicy:", .{@as(NSInteger, 0)});
        installAppMenu(app);
        app.msgSend(void, "finishLaunching", .{});
    }

    const cls = if (metal) ensureMetalViewClass() else ensureViewClass();
    const view = cls.msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithFrame:", .{NSRect{
        .origin = .{ .x = x, .y = y },
        .size = .{ .width = w, .height = h },
    }});
    _ = view_ptr;
    addClientSource(view.value);
    if (metal) {
        view.msgSend(void, "setWantsLayer:", .{true});
        view.msgSend(void, "setLayerContentsRedrawPolicy:", .{NSViewLayerContentsRedrawOnSetNeedsDisplay});
        view.msgSend(void, "setNeedsDisplay:", .{true});
    }

    if (parent_native != 0) {
        const parent: objc.Object = .{ .value = @ptrFromInt(parent_native) };
        parent.msgSend(void, "addSubview:", .{view});
        if (!parent.msgSend(bool, "isFlipped", .{})) view.msgSend(void, "setAutoresizingMask:", .{NSViewMinYMargin});
        zpugl_mac_set_view_position(@intFromPtr(view.value), @intFromFloat(x), @intFromFloat(y));
        addTrackingArea(view);
    } else {
        var style: NSUInteger = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
        if (resizable) style |= NSWindowStyleMaskResizable;

        const win = nsClass("NSWindow")
            .msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithContentRect:styleMask:backing:defer:", .{
            NSRect{ .origin = .{ .x = x, .y = y }, .size = .{ .width = w, .height = h } },
            style,
            NSBackingStoreBuffered,
            false,
        });
        // NSWindow defaults releaseWhenClosed=YES; explicit retain balances it.
        _ = win.retain();

        if (dark_frame) {
            const ns_str = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{@as([*:0]const u8, "NSAppearanceNameDarkAqua")});
            const appearance = nsClass("NSAppearance").msgSend(objc.Object, "appearanceNamed:", .{ns_str});
            win.msgSend(void, "setAppearance:", .{appearance});
        }

        if (!has_pos or !placeWindow(win, x, y)) win.msgSend(void, "center", .{});

        win.msgSend(void, "setContentView:", .{view});
        win.msgSend(void, "setDelegate:", .{view});
        win.msgSend(void, "makeFirstResponder:", .{view});

        addTrackingArea(view);
    }

    return @intFromPtr(view.value);
}

export fn zpugl_mac_realized(native: usize, view_ptr: *anyopaque) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view = objFromId(@ptrFromInt(native));
    setIvarPtr(view.value, view_ptr);
    const center = nsClass("NSNotificationCenter").msgSend(objc.Object, "defaultCenter", .{});
    for (window_notes) |n| center.msgSend(void, "addObserver:selector:name:object:", .{ view, objc.sel(n[1]), nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{n[0]}), @as(c.id, null) });
    sendConfigure(view.value, false);
}

/// AppKit may still deliver a waiting event to the native view later, without zigView it goes nowhere.
/// Closing a window hides its child windows, they are detached first.
export fn zpugl_mac_destroy_view(native: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (native == 0) return;
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    if (ivarPtr(view.value)) |p| stopViewTimers(@intFromPtr(p));
    setIvarPtr(view.value, null);
    removeClientSource(view.value);
    nsClass("NSNotificationCenter").msgSend(objc.Object, "defaultCenter", .{}).msgSend(void, "removeObserver:", .{view});
    zpugl_mac_stop_text_input(native);
    endDrag(view.value);
    if (dropIvarsGet(view.value).drop_types) |types| {
        setIvar(view.value, "dropTypes", null);
        objFromId(types).release();
    }
    const win_id = view.msgSend(c.id, "window", .{});
    var owned_window: ?objc.Object = null;
    if (win_id) |w| {
        const wo: objc.Object = .{ .value = w };
        const cv = wo.msgSend(c.id, "contentView", .{});
        if (cv == view.value) owned_window = wo;
    }
    view.msgSend(void, "removeFromSuperview", .{});
    if (owned_window) |wo| {
        wo.msgSend(void, "setDelegate:", .{@as(c.id, null)});
        if (wo.msgSend(c.id, "childWindows", .{})) |list| {
            const children = objFromId(list).msgSend(objc.Object, "copy", .{});
            defer children.release();
            for (0..children.msgSend(NSUInteger, "count", .{})) |i| wo.msgSend(void, "removeChildWindow:", .{children.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, i)})});
        }
        wo.msgSend(void, "close", .{});
    }
    view.release();
    if (owned_window) |wo| {
        wo.release();
    }
}

export fn zpugl_mac_show_view(native: usize, command: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    view.msgSend(void, "setNeedsDisplay:", .{true});
    const win = ownWindow(native) orelse return view.msgSend(void, "setHidden:", .{false});
    switch (command) {
        2 => {
            nsApp().msgSend(void, "activateIgnoringOtherApps:", .{true});
            win.msgSend(void, "makeKeyAndOrderFront:", .{@as(c.id, null)});
        },
        1 => win.msgSend(void, "makeKeyAndOrderFront:", .{@as(c.id, null)}),
        else => win.msgSend(void, "orderFront:", .{@as(c.id, null)}),
    }
    sendConfigure(view.value, true);
}

export fn zpugl_mac_hide_view(native: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const win = ownWindow(native) orelse return objFromId(@ptrFromInt(native)).msgSend(void, "setHidden:", .{true});
    win.msgSend(void, "orderOut:", .{@as(c.id, null)});
    sendConfigure(@ptrFromInt(native), true);
}

inline fn viewWindow(native: usize) ?objc.Object {
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    const w = view.msgSend(c.id, "window", .{}) orelse return null;
    return .{ .value = w };
}

fn ownWindow(native: usize) ?objc.Object {
    const win = viewWindow(native) orelse return null;
    return if (win.msgSend(c.id, "contentView", .{}) == @as(c.id, @ptrFromInt(native))) win else null;
}

fn primaryScreenHeight() CGFloat {
    const screens = nsClass("NSScreen").msgSend(objc.Object, "screens", .{});
    if (screens.msgSend(NSUInteger, "count", .{}) == 0) return 0;
    return screens.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, 0)}).msgSend(NSRect, "frame", .{}).size.height;
}

fn placeWindow(win: objc.Object, x: f64, y: f64) bool {
    const screens = nsClass("NSScreen").msgSend(objc.Object, "screens", .{});
    const n = screens.msgSend(NSUInteger, "count", .{});
    if (n == 0) return false;
    var f = win.msgSend(NSRect, "frame", .{});
    f.origin = .{ .x = x, .y = primaryScreenHeight() - y - f.size.height };
    for (0..n) |i| {
        const s = screens.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, i)}).msgSend(NSRect, "visibleFrame", .{});
        if (f.origin.x < s.origin.x + s.size.width and s.origin.x < f.origin.x + f.size.width and
            f.origin.y < s.origin.y + s.size.height and s.origin.y < f.origin.y + f.size.height)
        {
            win.msgSend(void, "setFrameOrigin:", .{f.origin});
            return true;
        }
    }
    return false;
}

export fn zpugl_mac_window_position(native: usize, x: *i32, y: *i32) bool {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const win = viewWindow(native) orelse return false;
    const f = win.msgSend(NSRect, "frame", .{});
    x.* = @intFromFloat(@round(f.origin.x));
    y.* = @intFromFloat(@round(primaryScreenHeight() - f.origin.y - f.size.height));
    return true;
}

export fn zpugl_mac_set_size(native: usize, w: u32, h: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    const size: NSSize = .{ .width = @floatFromInt(w), .height = @floatFromInt(h) };
    const win = viewWindow(native);
    if (win) |wo| if (wo.msgSend(c.id, "contentView", .{}) == view.value) {
        const setting = wordIvar(view.value, "settingSize");
        setting.* = 1;
        view.msgSend(objc.Object, "retain", .{}).msgSend(void, "autorelease", .{});
        wo.msgSend(void, "setContentSize:", .{size});
        setting.* = 0;
        return;
    };
    const sv_id = view.msgSend(c.id, "superview", .{}) orelse return;
    var frame = view.msgSend(NSRect, "frame", .{});
    if (!(objc.Object{ .value = sv_id }).msgSend(bool, "isFlipped", .{})) frame.origin.y += frame.size.height - size.height;
    frame.size = size;
    view.msgSend(void, "setFrame:", .{frame});
}
// Move an embedded child view to (x, y) within its superview. The host passes
// top-left coordinates; macOS NSViews are bottom-left unless flipped, so the
// y is converted when the superview is not flipped.
export fn zpugl_mac_set_view_position(native: usize, x: i32, y: i32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (ownWindow(native)) |win| {
        const f = win.msgSend(NSRect, "frame", .{});
        win.msgSend(void, "setFrameOrigin:", .{NSPoint{ .x = @floatFromInt(x), .y = primaryScreenHeight() - @as(CGFloat, @floatFromInt(y)) - f.size.height }});
        return;
    }
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    const sv_id = view.msgSend(c.id, "superview", .{}) orelse return;
    const superview: objc.Object = .{ .value = sv_id };
    const frame = view.msgSend(NSRect, "frame", .{});
    var oy: CGFloat = @floatFromInt(y);
    if (!superview.msgSend(bool, "isFlipped", .{})) {
        const sb = superview.msgSend(NSRect, "bounds", .{});
        oy = sb.size.height - @as(CGFloat, @floatFromInt(y)) - frame.size.height;
    }
    view.msgSend(void, "setFrameOrigin:", .{NSPoint{ .x = @floatFromInt(x), .y = oy }});
}
export fn zpugl_mac_set_min_size(native: usize, w: u32, h: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (ownWindow(native)) |win| {
        win.msgSend(void, "setContentMinSize:", .{NSSize{ .width = @floatFromInt(w), .height = @floatFromInt(h) }});
    }
}
export fn zpugl_mac_set_max_size(native: usize, w: u32, h: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (ownWindow(native)) |win| {
        win.msgSend(void, "setContentMaxSize:", .{NSSize{ .width = @floatFromInt(w), .height = @floatFromInt(h) }});
    }
}
export fn zpugl_mac_set_title(native: usize, title: [*:0]const u8) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (ownWindow(native)) |win| {
        const s = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{title});
        win.msgSend(void, "setTitle:", .{s});
    }
}
export fn zpugl_mac_get_scale_factor(native: usize) f64 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (viewWindow(native)) |win| return win.msgSend(CGFloat, "backingScaleFactor", .{});
    const screen = nsClass("NSScreen").msgSend(c.id, "mainScreen", .{}) orelse return 1.0;
    return objFromId(screen).msgSend(CGFloat, "backingScaleFactor", .{});
}
export fn zpugl_mac_grab_focus(native: usize) bool {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (objFromId(@ptrFromInt(native)).msgSend(bool, "isHiddenOrHasHiddenAncestor", .{})) return false;
    focusView(@ptrFromInt(native));
    if (viewWindow(native)) |win| win.msgSend(void, "makeKeyWindow", .{});
    return true;
}
export fn zpugl_mac_has_focus(native: usize) bool {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: c.id = @ptrFromInt(native);
    if (viewWindow(native)) |win| {
        const fr = win.msgSend(c.id, "firstResponder", .{});
        return (fr == view or (fr != null and fr == textProxy(view))) and win.msgSend(bool, "isKeyWindow", .{});
    }
    return false;
}

fn extendedCursor(sel_name: [:0]const u8) ?objc.Object {
    const NSCursor = nsClass("NSCursor");
    const sel = objc.sel(sel_name);
    if (NSCursor.msgSend(bool, "respondsToSelector:", .{sel})) {
        const obj = NSCursor.msgSend(c.id, "performSelector:", .{sel});
        if (obj != null) return objc.Object{ .value = obj };
    }
    return null;
}

fn nsCursor(cursor_type: usize) objc.Object {
    const NSCursor = nsClass("NSCursor");
    return switch (cursor_type) {
        1 => NSCursor.msgSend(objc.Object, "IBeamCursor", .{}),
        2 => NSCursor.msgSend(objc.Object, "crosshairCursor", .{}),
        3 => NSCursor.msgSend(objc.Object, "pointingHandCursor", .{}),
        4 => NSCursor.msgSend(objc.Object, "operationNotAllowedCursor", .{}),
        5 => NSCursor.msgSend(objc.Object, "resizeLeftRightCursor", .{}),
        6 => NSCursor.msgSend(objc.Object, "resizeUpDownCursor", .{}),
        7 => extendedCursor("_windowResizeNorthWestSouthEastCursor") orelse nsCursor(0),
        8 => extendedCursor("_windowResizeNorthEastSouthWestCursor") orelse nsCursor(0),
        9 => NSCursor.msgSend(objc.Object, "closedHandCursor", .{}),
        else => NSCursor.msgSend(objc.Object, "arrowCursor", .{}),
    };
}

/// The view shows its cursor while the pointer is inside, another view under the pointer keeps its own.
export fn zpugl_mac_set_cursor(native: usize, cursor_type: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: c.id = @ptrFromInt(native);
    wordIvar(view, "cursor").* = cursor_type;
    if (wordIvar(view, "tracked").* != 0) nsCursor(cursor_type).msgSend(void, "set", .{});
}

export fn zpugl_mac_obscure_view(native: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    view.msgSend(void, "setNeedsDisplay:", .{true});
}

export fn zpugl_mac_obscure_region(native: usize, x: f64, y: f64, w: f64, h: f64) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    view.msgSend(void, "setNeedsDisplayInRect:", .{NSRect{
        .origin = .{ .x = x, .y = y },
        .size = .{ .width = w, .height = h },
    }});
}

export fn zpugl_mac_set_transient_parent(child_native: usize, parent_native: usize) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (child_native == 0 or parent_native == 0) return 1;
    const child_win = ownWindow(child_native) orelse return 1;
    const parent_win = viewWindow(parent_native) orelse return 1;
    if (parent_win.value == child_win.value) return 1;
    parent_win.msgSend(void, "addChildWindow:ordered:", .{ child_win, @as(NSInteger, 1) });
    return 0;
}

/// NSApp drops the keyUp of a key released while Command is down, its window gets it directly like in SDL.
export fn zpugl_mac_update(timeout: f64) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const NSDate = nsClass("NSDate");
    var until = if (timeout < 0)
        NSDate.msgSend(objc.Object, "distantFuture", .{})
    else if (timeout == 0)
        NSDate.msgSend(objc.Object, "distantPast", .{})
    else
        NSDate.msgSend(objc.Object, "dateWithTimeIntervalSinceNow:", .{@as(NSTimeInterval, timeout)});
    const app = nsApp();
    while (true) {
        const ev = app.msgSend(c.id, "nextEventMatchingMask:untilDate:inMode:dequeue:", .{
            NSEventMaskAny,
            until,
            nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{@as([*:0]const u8, "kCFRunLoopDefaultMode")}),
            true,
        });
        if (ev == null) break;
        const evo = objFromId(ev);
        const command_up = evo.msgSend(NSUInteger, "type", .{}) == NSEventTypeKeyUp and evo.msgSend(NSUInteger, "modifierFlags", .{}) & NSEventModifierFlagCommand != 0;
        const key_window = if (command_up) app.msgSend(c.id, "keyWindow", .{}) else null;
        (if (key_window != null) objFromId(key_window) else app).msgSend(void, "sendEvent:", .{evo});
        until = NSDate.msgSend(objc.Object, "distantPast", .{});
    }
}

const ClientEvent = struct { native: usize, data1: usize, data2: usize };

const CFRunLoopSourceContext = extern struct {
    version: isize = 0,
    info: ?*anyopaque,
    retain: ?*const anyopaque = null,
    release: ?*const anyopaque = null,
    copyDescription: ?*const anyopaque = null,
    equal: ?*const anyopaque = null,
    hash: ?*const anyopaque = null,
    schedule: ?*const anyopaque = null,
    cancel: ?*const anyopaque = null,
    perform: *const fn (?*anyopaque) callconv(.c) void,
};
extern "c" const kCFRunLoopCommonModes: *anyopaque;
extern "c" fn CFRunLoopGetMain() *anyopaque;
extern "c" fn CFRunLoopSourceCreate(allocator: ?*anyopaque, order: isize, context: *const CFRunLoopSourceContext) ?*anyopaque;
extern "c" fn CFRunLoopAddSource(rl: *anyopaque, source: *anyopaque, mode: *anyopaque) void;
extern "c" fn CFRunLoopSourceSignal(source: *anyopaque) void;
extern "c" fn CFRunLoopSourceInvalidate(source: *anyopaque) void;
extern "c" fn CFRunLoopWakeUp(rl: *anyopaque) void;
extern "c" fn CFRelease(cf: *anyopaque) void;

var clients_mutex: SpinMutex = .{};
var clients: std.ArrayList(ClientEvent) = .empty;

fn takeClient(native: usize) ?ClientEvent {
    clients_mutex.lock();
    defer clients_mutex.unlock();
    for (clients.items, 0..) |ev, i| if (ev.native == native) return clients.orderedRemove(i);
    return null;
}

fn pendingClients(native: usize) usize {
    clients_mutex.lock();
    defer clients_mutex.unlock();
    var n: usize = 0;
    for (clients.items) |ev| n += @intFromBool(ev.native == native);
    return n;
}

/// Events sent by a handler wait for the next round. A handler may destroy the view, that drops its events.
fn clientsPerform(info: ?*anyopaque) callconv(.c) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const native = @intFromPtr(info.?);
    for (0..pendingClients(native)) |_| {
        const ev = takeClient(native) orelse return;
        if (ivarPtr(@ptrFromInt(native))) |p| zpugl_on_client(p, ev.data1, ev.data2);
    }
}

fn addClientSource(view: c.id) void {
    const source = CFRunLoopSourceCreate(null, 0, &.{ .info = @ptrCast(view), .perform = clientsPerform }).?;
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    wordIvar(view, "clientSource").* = @intFromPtr(source);
}

fn removeClientSource(view: c.id) void {
    const source: *anyopaque = @ptrFromInt(wordIvar(view, "clientSource").*);
    CFRunLoopSourceInvalidate(source);
    CFRelease(source);
    while (takeClient(@intFromPtr(view))) |_| {}
}

export fn zpugl_mac_send_client(native: usize, data1: usize, data2: usize) u32 {
    {
        clients_mutex.lock();
        defer clients_mutex.unlock();
        clients.append(std.heap.c_allocator, .{ .native = native, .data1 = data1, .data2 = data2 }) catch return 1;
    }
    CFRunLoopSourceSignal(@ptrFromInt(wordIvar(@ptrFromInt(native), "clientSource").*));
    CFRunLoopWakeUp(CFRunLoopGetMain());
    return 0;
}

/// The clock of the NSEvent timestamps.
export fn zpugl_mac_get_time() f64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.UPTIME_RAW, &ts);
    return @as(f64, @floatFromInt(ts.sec)) + @as(f64, @floatFromInt(ts.nsec)) / std.time.ns_per_s;
}

/// AppKit ignores toggleFullScreen while a fullscreen animation runs, the style is applied when it ends.
export fn zpugl_mac_set_view_style(native: usize, flags: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const win = ownWindow(native) orelse return;
    var f: ViewStyleFlags = @bitCast(flags);
    if (f.demanding) _ = nsApp().msgSend(NSInteger, "requestUserAttention:", .{@as(NSUInteger, 10)});
    f.demanding = false;
    const self: c.id = @ptrFromInt(native);
    if (deferStyle(self, f)) return;
    const old: ViewStyleFlags = @bitCast(windowState(self));
    win.msgSend(void, "setLevel:", .{if (f.above) NSFloatingWindowLevel else if (f.below) NSNormalWindowLevel - 1 else NSNormalWindowLevel});
    if (f.hidden != old.hidden) win.msgSend(void, if (f.hidden) "miniaturize:" else "deminiaturize:", .{@as(c.id, null)});
    if (f.fullscreen != old.fullscreen) {
        win.msgSend(void, "toggleFullScreen:", .{@as(c.id, null)});
        if (deferStyle(self, f)) return;
    }
    if (resizableWindow(win) and !f.fullscreen and (f.tall and f.wide) != (old.tall and old.wide)) win.msgSend(void, "zoom:", .{@as(c.id, null)});
}

fn deferStyle(self: c.id, f: ViewStyleFlags) bool {
    const change = wordIvar(self, "fullscreenChange");
    if (change.* == @backingInt(FullscreenChange.none)) return false;
    change.* = @backingInt(FullscreenChange.running_with_pending_style);
    wordIvar(self, "pendingStyle").* = @as(u32, @bitCast(f));
    return true;
}

export fn zpugl_mac_send_close(native: usize) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    if (ownWindow(native)) |win| {
        win.msgSend(void, "performClose:", .{@as(c.id, null)});
    } else {
        if (ivarPtr(view.value)) |p| zpugl_on_close(p);
    }
    return 0;
}

// --- Timers ---

const TimerKey = struct { view: usize, id: usize };

// 0.16: std.Thread.Mutex removed (moved under std.Io). Local atomic
// spin-mutex for low-contention timer registry access.
const SpinMutex = struct {
    flag: std.atomic.Value(bool) = .init(false),
    fn lock(self: *@This()) void {
        while (self.flag.cmpxchgWeak(false, true, .acquire, .monotonic) != null) {
            std.atomic.spinLoopHint();
        }
    }
    fn unlock(self: *@This()) void {
        self.flag.store(false, .release);
    }
};
var timers_mutex: SpinMutex = .{};
var timers: std.AutoHashMapUnmanaged(TimerKey, c.id) = .empty;

export fn zpugl_mac_start_timer(zig_view: *anyopaque, timer_id: usize, freq: f64) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (freq <= 0) return 6;
    const cls = ensureTimerClass();
    const tgt = cls.msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "init", .{});
    timerIvarSet(tgt.value, zig_view, timer_id);

    const sel_fire = objc.sel("fire:");
    const t = nsClass("NSTimer").msgSend(objc.Object, "timerWithTimeInterval:target:selector:userInfo:repeats:", .{
        @as(NSTimeInterval, freq),
        tgt,
        sel_fire,
        @as(c.id, null),
        true,
    });
    tgt.release();
    const mode = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{@as([*:0]const u8, "kCFRunLoopCommonModes")});
    nsClass("NSRunLoop").msgSend(objc.Object, "currentRunLoop", .{}).msgSend(void, "addTimer:forMode:", .{ t, mode });

    const key = TimerKey{ .view = @intFromPtr(zig_view), .id = timer_id };
    timers_mutex.lock();
    defer timers_mutex.unlock();
    if (timers.get(key)) |old| releaseTimer(old);
    timers.put(std.heap.c_allocator, key, t.retain().value) catch return 1;
    return 0;
}

fn stopViewTimers(view: usize) void {
    timers_mutex.lock();
    defer timers_mutex.unlock();
    var it = timers.iterator();
    while (it.next()) |entry| {
        if (entry.key_ptr.view != view) continue;
        releaseTimer(entry.value_ptr.*);
        timers.removeByPtr(entry.key_ptr);
        it = timers.iterator();
    }
}

export fn zpugl_mac_stop_timer(zig_view: *anyopaque, timer_id: usize) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const key = TimerKey{ .view = @intFromPtr(zig_view), .id = timer_id };
    timers_mutex.lock();
    defer timers_mutex.unlock();
    const entry = timers.fetchRemove(key) orelse return 1;
    releaseTimer(entry.value);
    return 0;
}

fn releaseTimer(t: c.id) void {
    const timer: objc.Object = .{ .value = t };
    timer.msgSend(void, "invalidate", .{});
    timer.release();
}

// --- Clipboard ---

var clip_buf: std.ArrayList(u8) = .empty;

export fn zpugl_mac_set_clipboard(mime: [*:0]const u8, data: [*]const u8, len: usize) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const pb = nsClass("NSPasteboard").msgSend(objc.Object, "generalPasteboard", .{});
    _ = pb.msgSend(NSInteger, "clearContents", .{});
    const mime_slice = std.mem.span(mime);
    if (std.mem.startsWith(u8, mime_slice, "text/")) {
        var s = nsClass("NSString").msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithBytes:length:encoding:", .{
            @as([*]const u8, data),
            len,
            @as(NSUInteger, 4), // NSUTF8StringEncoding
        });
        if (s.value == null) {
            s = nsClass("NSString").msgSend(objc.Object, "string", .{});
        }
        const arr = nsClass("NSArray").msgSend(objc.Object, "arrayWithObject:", .{s});
        const ok = pb.msgSend(bool, "writeObjects:", .{arr});
        return if (ok) 0 else 1;
    }
    const nsdata = nsClass("NSData").msgSend(objc.Object, "dataWithBytes:length:", .{ @as([*]const u8, data), len });
    const ns_type = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{mime});
    const arr = nsClass("NSArray").msgSend(objc.Object, "arrayWithObject:", .{ns_type});
    _ = pb.msgSend(NSInteger, "addTypes:owner:", .{ arr, @as(c.id, null) });
    const ok = pb.msgSend(bool, "setData:forType:", .{ nsdata, ns_type });
    return if (ok) 0 else 1;
}

// UTI <-> MIME mapping (subset of pugl mac.m datatypes).
const UtiMimePair = struct { uti: [:0]const u8, mime: [:0]const u8 };
const uti_mime_map = [_]UtiMimePair{
    .{ .uti = "public.utf8-plain-text", .mime = "text/plain" },
    .{ .uti = "public.html", .mime = "text/html" },
    .{ .uti = "public.png", .mime = "image/png" },
    .{ .uti = "public.jpeg", .mime = "image/jpeg" },
    .{ .uti = "public.tiff", .mime = "image/tiff" },
    .{ .uti = "public.rtf", .mime = "text/rtf" },
    .{ .uti = "public.url", .mime = "text/uri-list" },
    .{ .uti = "public.file-url", .mime = "text/uri-list" },
};

fn utiToMime(uti: []const u8) []const u8 {
    for (uti_mime_map) |p| {
        if (std.mem.eql(u8, p.uti, uti)) return p.mime;
    }
    return uti; // pass-through
}

var clip_type_buf: [128]u8 = undefined;

fn pasteboardOf(native: usize, clipboard: u32) ?objc.Object {
    if (clipboard != 1) return nsClass("NSPasteboard").msgSend(objc.Object, "generalPasteboard", .{});
    if (native == 0) return null;
    const source = dropIvarsGet(@ptrFromInt(native)).drag_source orelse return null;
    return objFromId(objFromId(source).msgSend(c.id, "draggingPasteboard", .{}) orelse return null);
}

/// The UTIs a clipboard offers, for a drag only the registered ones and one per MIME type.
fn offeredTypes(native: usize, clipboard: u32) ?objc.Object {
    const pb = pasteboardOf(native, clipboard) orelse return null;
    const types = objFromId(pb.msgSend(c.id, "types", .{}) orelse return null);
    if (clipboard != 1) return types;
    const registered = objFromId(dropIvarsGet(@ptrFromInt(native)).drop_types orelse return null);
    const offered = nsClass("NSMutableArray").msgSend(objc.Object, "array", .{});
    for (0..types.msgSend(NSUInteger, "count", .{})) |i| {
        const uti = types.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, i)});
        const mime = registered.msgSend(c.id, "objectForKey:", .{uti}) orelse continue;
        for (0..offered.msgSend(NSUInteger, "count", .{})) |j| {
            const other = registered.msgSend(objc.Object, "objectForKey:", .{offered.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, j)})});
            if (other.msgSend(bool, "isEqualToString:", .{mime})) break;
        } else offered.msgSend(void, "addObject:", .{uti});
    }
    return offered;
}

fn offeredType(native: usize, clipboard: u32, index: u32) ?objc.Object {
    const types = offeredTypes(native, clipboard) orelse return null;
    if (index >= types.msgSend(NSUInteger, "count", .{})) return null;
    return types.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, index)});
}

/// A drag names a type as registerDropType got it, the system knows several MIME types for one UTI.
fn mimeOf(native: usize, clipboard: u32, uti: objc.Object) []const u8 {
    if (clipboard != 1) return utiToMime(std.mem.span(uti.msgSend([*:0]const u8, "UTF8String", .{})));
    const registered = objFromId(dropIvarsGet(@ptrFromInt(native)).drop_types);
    return std.mem.span(registered.msgSend(objc.Object, "objectForKey:", .{uti}).msgSend([*:0]const u8, "UTF8String", .{}));
}

/// The UTI the system declares for a MIME type.
fn systemUti(mime: objc.Object) ?objc.Object {
    const cls = objc.getClass("UTType") orelse return null;
    const found = objFromId(cls.msgSend(c.id, "typeWithMIMEType:", .{mime}) orelse return null);
    return if (found.msgSend(bool, "isDynamic", .{})) null else found.msgSend(objc.Object, "identifier", .{});
}

/// Every file of a drag as a URL with its path, one per line. Finder drags file reference URLs.
fn appendFileUrls(pb: objc.Object, uti: objc.Object) !void {
    const items = pb.msgSend(objc.Object, "pasteboardItems", .{});
    for (0..items.msgSend(NSUInteger, "count", .{})) |i| {
        const item = items.msgSend(objc.Object, "objectAtIndex:", .{@as(NSUInteger, i)});
        const text = item.msgSend(c.id, "stringForType:", .{uti}) orelse continue;
        const url = objFromId(nsClass("NSURL").msgSend(c.id, "URLWithString:", .{text}) orelse continue);
        const path_url = objFromId(url.msgSend(c.id, "filePathURL", .{}) orelse continue);
        const line = path_url.msgSend(objc.Object, "absoluteString", .{}).msgSend([*:0]const u8, "UTF8String", .{});
        try clip_buf.appendSlice(std.heap.c_allocator, std.mem.span(line));
        try clip_buf.append(std.heap.c_allocator, '\n');
    }
}

export fn zpugl_mac_get_clipboard(native: usize, clipboard: u32, out_data: *[*]const u8, out_len: *usize, type_index: u32) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const pb = pasteboardOf(native, clipboard) orelse return 1;
    const uti = offeredType(native, clipboard, type_index) orelse return 1;
    clip_buf.clearRetainingCapacity();
    if (std.mem.eql(u8, std.mem.span(uti.msgSend([*:0]const u8, "UTF8String", .{})), "public.file-url")) {
        appendFileUrls(pb, uti) catch return 1;
    } else {
        const data = objFromId(pb.msgSend(c.id, "dataForType:", .{uti}) orelse return 1);
        const len = data.msgSend(NSUInteger, "length", .{});
        if (len > 0) clip_buf.appendSlice(std.heap.c_allocator, data.msgSend([*]const u8, "bytes", .{})[0..len]) catch return 1;
    }
    out_data.* = clip_buf.items.ptr;
    out_len.* = clip_buf.items.len;
    return 0;
}

export fn zpugl_mac_get_num_clipboard_types(native: usize, clipboard: u32) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const types = offeredTypes(native, clipboard) orelse return 0;
    return @intCast(types.msgSend(NSUInteger, "count", .{}));
}

export fn zpugl_mac_get_clipboard_type(native: usize, clipboard: u32, idx: u32) ?[*:0]const u8 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const mime = mimeOf(native, clipboard, offeredType(native, clipboard, idx) orelse return null);
    const n = @min(mime.len, clip_type_buf.len - 1);
    @memcpy(clip_type_buf[0..n], mime[0..n]);
    clip_type_buf[n] = 0;
    return @ptrCast(&clip_type_buf);
}

export fn zpugl_mac_register_drop_type(native: usize, mime: [*:0]const u8) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (native == 0) return 1;
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    const nsmime = nsString(mime);
    const types = objFromId(dropIvarsGet(view.value).drop_types orelse blk: {
        const new = nsClass("NSMutableDictionary").msgSend(objc.Object, "new", .{});
        setIvar(view.value, "dropTypes", new.value);
        break :blk new.value;
    });
    var known = false;
    for (uti_mime_map) |p| if (std.mem.eql(u8, p.mime, std.mem.span(mime))) {
        types.msgSend(void, "setObject:forKey:", .{ nsmime, nsString(p.uti.ptr) });
        known = true;
    };
    if (!known) types.msgSend(void, "setObject:forKey:", .{ nsmime, systemUti(nsmime) orelse nsmime });
    view.msgSend(void, "registerForDraggedTypes:", .{types.msgSend(objc.Object, "allKeys", .{})});
    return 0;
}

export fn zpugl_mac_accept_offer(native: usize, clipboard: u32, type_index: u32, action: u32) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view: c.id = @ptrFromInt(native);
    if (pasteboardOf(native, clipboard) == null) return 1;
    if (offeredType(native, clipboard, type_index) == null) return 2;
    if (clipboard != 1) {
        if (ivarPtr(view)) |p| zpugl_on_data(p, zpugl_mac_get_time(), 0, 0, 0, type_index);
        return 0;
    }
    setIvarSmall(view, "dragOp", switch (action) {
        0 => NSDragOperationCopy,
        1 => NSDragOperationLink,
        2 => NSDragOperationMove,
        else => NSDragOperationPrivate,
    });
    setIvarSmall(view, "acceptedDragTypeIndex", @as(usize, type_index) + 1);
    return 0;
}

export fn zpugl_mac_reject_drag(native: usize) u32 {
    const view: c.id = @ptrFromInt(native);
    if (dropIvarsGet(view).drag_source == null) return 1;
    setIvarSmall(view, "dragOp", NSDragOperationNone);
    setIvarSmall(view, "acceptedDragTypeIndex", 0);
    return 0;
}

export fn zpugl_mac_open_url(url: [*:0]const u8) u32 {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const s = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{url});
    if (s.value == null) return 1;
    const u = nsClass("NSURL").msgSend(objc.Object, "URLWithString:", .{s});
    if (u.value == null) return 1;
    const ws = nsClass("NSWorkspace").msgSend(objc.Object, "sharedWorkspace", .{});
    return if (ws.msgSend(bool, "openURL:", .{u})) 0 else 1;
}

export fn zpugl_mac_prefers_dark(native: usize) bool {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const target: objc.Object = if (native != 0) .{ .value = @ptrFromInt(native) } else nsApp();
    const appearance = target.msgSend(objc.Object, "effectiveAppearance", .{});
    if (appearance.value == null) return false;
    const aqua = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{@as([*:0]const u8, "NSAppearanceNameAqua")});
    const dark = nsClass("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{@as([*:0]const u8, "NSAppearanceNameDarkAqua")});
    const names = nsClass("NSArray").msgSend(objc.Object, "arrayWithObjects:count:", .{ &[_]c.id{ aqua.value, dark.value }, @as(NSUInteger, 2) });
    const best = appearance.msgSend(objc.Object, "bestMatchFromAppearancesWithNames:", .{names});
    if (best.value == null) return false;
    return best.msgSend(bool, "isEqualToString:", .{dark});
}

export fn zpugl_mac_paste(zig_view: *anyopaque) u32 {
    zpugl_on_data_offer(zig_view, zpugl_mac_get_time(), 0, 0, 0);
    return 0;
}

// --- GL ---

const NSOpenGLPFAOpenGLProfile: u32 = 99;
const NSOpenGLPFAColorSize: u32 = 8;
const NSOpenGLPFAAlphaSize: u32 = 11;
const NSOpenGLPFADepthSize: u32 = 12;
const NSOpenGLPFADoubleBuffer: u32 = 5;
const NSOpenGLContextParameterSwapInterval: NSInteger = 222;
const NSOpenGLProfileVersionLegacy: u32 = 0x1000;
const NSOpenGLProfileVersion3_2Core: u32 = 0x3200;

export fn zpugl_mac_gl_create(native: usize, major: i32, minor: i32, profile: i32, double_buf: bool, swap_interval: i32) usize {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    _ = minor;
    const view: objc.Object = .{ .value = @ptrFromInt(native) };
    // Use Core Profile 3.2 when requested; otherwise try legacy then fall back to
    // Core Profile 3.2 (required on macOS 15 where Legacy profile was removed).
    // opengl_core_profile = 4 per root.ViewHintValue enum
    const use_core = major >= 3 and profile == 4;
    var attrs_core = [_]u32{
        NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFAColorSize,     24,
        NSOpenGLPFAAlphaSize,     8,
        NSOpenGLPFADepthSize,     24,
        NSOpenGLPFADoubleBuffer,  0,
    };
    var attrs_legacy = [_]u32{
        NSOpenGLPFAOpenGLProfile,                                 NSOpenGLProfileVersionLegacy,
        NSOpenGLPFAColorSize,                                     24,
        NSOpenGLPFAAlphaSize,                                     8,
        NSOpenGLPFADepthSize,                                     24,
        if (double_buf) NSOpenGLPFADoubleBuffer else @as(u32, 0), 0,
    };
    const attrs: [*]const u32 = if (use_core) &attrs_core else &attrs_legacy;
    var fmt = nsClass("NSOpenGLPixelFormat")
        .msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithAttributes:", .{attrs});
    // If legacy profile failed (macOS 15+), retry with Core Profile.
    if (fmt.value == null and !use_core) {
        fmt = nsClass("NSOpenGLPixelFormat")
            .msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithAttributes:", .{@as([*]const u32, &attrs_core)});
    }
    if (fmt.value == null) return 0;
    defer fmt.release();
    const ctx = nsClass("NSOpenGLContext")
        .msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithFormat:shareContext:", .{ fmt, @as(c.id, null) });
    if (ctx.value == null) return 0;
    ctx.msgSend(void, "setView:", .{view});
    if (swap_interval != -1) {
        var si = swap_interval;
        ctx.msgSend(void, "setValues:forParameter:", .{ &si, NSOpenGLContextParameterSwapInterval });
    }
    // Required for Retina: GL surface matches physical pixels, not logical points.
    view.msgSend(void, "setWantsBestResolutionOpenGLSurface:", .{true});
    return @intFromPtr(ctx.value);
}

export fn zpugl_mac_gl_destroy(ctx_ptr: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (ctx_ptr == 0) return;
    const ctx: objc.Object = .{ .value = @ptrFromInt(ctx_ptr) };
    ctx.msgSend(void, "clearDrawable", .{});
    ctx.release();
}
export fn zpugl_mac_gl_enter(ctx_ptr: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const ctx: objc.Object = .{ .value = @ptrFromInt(ctx_ptr) };
    ctx.msgSend(void, "makeCurrentContext", .{});
    // Sync context with view's current position/size (needed for plugin subviews).
    ctx.msgSend(void, "update", .{});
}
export fn zpugl_mac_gl_leave(ctx_ptr: usize, swap: bool) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const ctx: objc.Object = .{ .value = @ptrFromInt(ctx_ptr) };
    if (swap) ctx.msgSend(void, "flushBuffer", .{});
    nsClass("NSOpenGLContext").msgSend(void, "clearCurrentContext", .{});
}
export fn zpugl_mac_gl_resize(ctx_ptr: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const ctx: objc.Object = .{ .value = @ptrFromInt(ctx_ptr) };
    ctx.msgSend(void, "update", .{});
}

export fn zpugl_embed_view(parent_nsview: *anyopaque, child_nsview: *anyopaque) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const parent = objc.Object{ .value = @ptrCast(@alignCast(parent_nsview)) };
    const child = objc.Object{ .value = @ptrCast(@alignCast(child_nsview)) };
    parent.msgSend(void, "addSubview:", .{child});
    const bounds = parent.msgSend(NSRect, "bounds", .{});
    child.msgSend(void, "setFrame:", .{bounds});
    const mask: NSUInteger = NSViewWidthSizable | NSViewHeightSizable;
    child.msgSend(void, "setAutoresizingMask:", .{mask});
}

export fn zpugl_remove_view(au_nsview: *anyopaque) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const view = objc.Object{ .value = @ptrCast(@alignCast(au_nsview)) };
    view.msgSend(void, "removeFromSuperview", .{});
    view.msgSend(void, "release", .{});
}

// AudioToolbox C ABI (AudioToolbox linked by host; symbol resolved at runtime)
const AudioUnitPropertyID: type = u32;
const AudioUnitScope: type = u32;
const AudioUnitElement: type = u32;
const kAudioUnitProperty_CocoaUI: AudioUnitPropertyID = 31;
const kAudioUnitScope_Global: AudioUnitScope = 0;

extern "c" fn AudioUnitGetPropertyInfo(
    inUnit: *anyopaque,
    inID: AudioUnitPropertyID,
    inScope: AudioUnitScope,
    inElement: AudioUnitElement,
    outDataSize: *u32,
    outWritable: *u8,
) i32;

extern "c" fn AudioUnitGetProperty(
    inUnit: *anyopaque,
    inID: AudioUnitPropertyID,
    inScope: AudioUnitScope,
    inElement: AudioUnitElement,
    outData: *anyopaque,
    ioDataSize: *u32,
) i32;

const CocoaViewInfo = extern struct {
    bundle_url: objc.c.id,
    view_class: [1]objc.c.id,
};

export fn zpugl_au_create_cocoa_view(au_unit: *anyopaque, w: f32, h: f32) ?*anyopaque {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    var size: u32 = 0;
    var writable: u8 = 0;
    if (AudioUnitGetPropertyInfo(au_unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, &writable) != 0) return null;
    if (size < @sizeOf(CocoaViewInfo)) return null;

    const info: *CocoaViewInfo = @ptrCast(@alignCast(std.c.malloc(size) orelse return null));
    defer std.c.free(info);

    if (AudioUnitGetProperty(au_unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, info, &size) != 0) return null;

    const bundle_url = objc.Object{ .value = info.bundle_url };
    const class_name = objc.Object{ .value = info.view_class[0] };

    const NSBundle = objc.getClass("NSBundle") orelse return null;
    const bundle = NSBundle.msgSend(objc.Object, "bundleWithURL:", .{bundle_url});
    if (bundle.value == null) return null;
    if (!bundle.msgSend(bool, "load", .{})) return null;

    const factory_class = bundle.msgSend(objc.Object, "classNamed:", .{class_name});
    if (factory_class.value == null) return null;

    const factory = factory_class.msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "init", .{});
    defer factory.release();
    const ns_size = NSSize{ .width = w, .height = h };
    const view = factory.msgSend(objc.Object, "uiViewForAudioUnit:withSize:", .{ au_unit, ns_size });
    if (view.value == null) return null;

    _ = view.msgSend(objc.Object, "retain", .{});
    return view.value;
}

/// Loads the bundle executable at `path`, which causes the AudioUnit component
/// to register itself with AudioComponentFindNext. Call before Au.load().
/// Returns true on success.
export fn zpugl_au_register_bundle(path: [*:0]const u8) bool {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const NSString = objc.getClass("NSString") orelse return false;
    const NSBundle = objc.getClass("NSBundle") orelse return false;

    const ns_path = NSString.msgSend(objc.Object, "stringWithUTF8String:", .{path});
    if (ns_path.value == null) return false;

    const NSURL = objc.getClass("NSURL") orelse return false;
    const url = NSURL.msgSend(objc.Object, "fileURLWithPath:", .{ns_path});
    if (url.value == null) return false;

    const bundle = NSBundle.msgSend(objc.Object, "bundleWithURL:", .{url});
    if (bundle.value == null) return false;

    return bundle.msgSend(bool, "load", .{});
}

// --- Text input activation ---

export fn zpugl_mac_start_text_input(native: usize, x: i32, y: i32, w: u32, h: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (native == 0) return;
    const view = objFromId(@ptrFromInt(native));
    // Store the rect for firstRectForCharacterRange:.
    setIvarSmall(@ptrFromInt(native), "textInputRectX", @as(usize, @intCast(@max(0, x))));
    setIvarSmall(@ptrFromInt(native), "textInputRectY", @as(usize, @intCast(@max(0, y))));
    setIvarSmall(@ptrFromInt(native), "textInputRectW", @as(usize, w));
    setIvarSmall(@ptrFromInt(native), "textInputRectH", @as(usize, h));
    // Get or create NSTextInputContext for this view.
    const ctx_ivar = c.object_getInstanceVariable(@ptrFromInt(native), "textInputContext", null);
    const existing = c.object_getIvar(@ptrFromInt(native), ctx_ivar);
    const ctx: objc.Object = if (existing != null)
        .{ .value = existing }
    else blk: {
        const NSTextInputContext = nsClass("NSTextInputContext");
        const new_ctx = NSTextInputContext.msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithClient:", .{view});
        c.object_setIvar(@ptrFromInt(native), ctx_ivar, new_ctx.value);
        break :blk new_ctx;
    };
    ctx.msgSend(void, "activate", .{});
    ensureTextProxy(view.value);
    if (viewWindow(native)) |win| if (win.msgSend(c.id, "firstResponder", .{}) == view.value) focusView(view.value);
}

export fn zpugl_mac_stop_text_input(native: usize) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (native == 0) return;
    const ctx_ivar = c.object_getInstanceVariable(@ptrFromInt(native), "textInputContext", null);
    const ctx_id = c.object_getIvar(@ptrFromInt(native), ctx_ivar);
    if (ctx_id == null) return;
    const ctx: objc.Object = .{ .value = ctx_id };
    ctx.msgSend(void, "discardMarkedText", .{});
    impUnmarkText(@ptrFromInt(native), undefined);
    ctx.msgSend(void, "deactivate", .{});
    ctx.release();
    // Clear the ivar: start_text_input reuses a non-null context, and
    // keyDown: would send handleEvent: to the freed object.
    c.object_setIvar(@ptrFromInt(native), ctx_ivar, null);
    const proxy = textProxy(@ptrFromInt(native));
    if (proxy != null) if (viewWindow(native)) |win| if (win.msgSend(c.id, "firstResponder", .{}) == proxy) focusView(@ptrFromInt(native));
}

export fn zpugl_mac_set_text_input_rect(native: usize, x: i32, y: i32, w: u32, h: u32) void {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    if (native == 0) return;
    setIvarSmall(@ptrFromInt(native), "textInputRectX", @as(usize, @intCast(@max(0, x))));
    setIvarSmall(@ptrFromInt(native), "textInputRectY", @as(usize, @intCast(@max(0, y))));
    setIvarSmall(@ptrFromInt(native), "textInputRectW", @as(usize, w));
    setIvarSmall(@ptrFromInt(native), "textInputRectH", @as(usize, h));
    // Notify the input context that the rect changed.
    const ctx_ivar = c.object_getInstanceVariable(@ptrFromInt(native), "textInputContext", null);
    const ctx_id = c.object_getIvar(@ptrFromInt(native), ctx_ivar);
    if (ctx_id == null) return;
    const ctx: objc.Object = .{ .value = ctx_id };
    ctx.msgSend(void, "invalidateCharacterCoordinates", .{});
}

export fn zpugl_nswindow_content_view(nswindow: *anyopaque) ?*anyopaque {
    const pool = objc.AutoreleasePool.init();
    defer pool.deinit();
    const window = objc.Object{ .value = @ptrCast(@alignCast(nswindow)) };
    const view = window.msgSend(objc.Object, "contentView", .{});
    return view.value;
}

// Force-keep exports.
comptime {
    _ = &zpugl_mac_create_view;
    _ = &zpugl_mac_destroy_view;
}
