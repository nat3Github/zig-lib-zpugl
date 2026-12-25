const std = @import("std");
const root = @import("../root.zig");
const objc = @import("objc");
const c = objc.c;
const common = root.common;

const CGFloat = f64;
const CGPoint = extern struct { x: CGFloat, y: CGFloat };
const CGSize = extern struct { width: CGFloat, height: CGFloat };
const CGRect = extern struct { origin: CGPoint, size: CGSize };
const UIEdgeInsets = extern struct { top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat };
const NSUInteger = usize;
const NSInteger = isize;

extern "c" fn UIApplicationMain(argc: c_int, argv: ?[*]?[*:0]u8, principal: c.id, delegate: c.id) c_int;
extern "c" fn CFRunLoopRunInMode(mode: ?*const anyopaque, seconds: f64, return_after_source_handled: u8) i32;
extern "c" const kCFRunLoopDefaultMode: ?*const anyopaque;
extern "c" fn CACurrentMediaTime() f64;
extern "c" fn objc_autoreleasePoolPush() ?*anyopaque;
extern "c" fn objc_autoreleasePoolPop(pool: ?*anyopaque) void;
extern "c" const UIKeyboardWillChangeFrameNotification: c.id;
extern "c" const UIKeyboardFrameEndUserInfoKey: c.id;
extern "c" const UIWindowDidBecomeKeyNotification: c.id;
extern "c" const UIWindowDidResignKeyNotification: c.id;

const kCFRunLoopRunHandledSource: i32 = 4;

export fn _dyld_get_image_header_containing_address(addr: *const anyopaque) ?*anyopaque {
    var info: std.c.dl_info = undefined;
    if (std.c.dladdr(addr, &info) == 0) return null;
    return info.fbase;
}

var entry_fn: ?*const fn () void = null;
var window_scene: c.id = null;
var world_ref: ?*root.World = null;
var start_time: f64 = 0;
var touch_slots: [10]c.id = @splat(null);
var clipboard_buf: std.ArrayList(u8) = .empty;
var keyboard_frame: CGRect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } };

var view_class: ?objc.Class = null;
var container_class: ?objc.Class = null;
var controller_class: ?objc.Class = null;
var app_delegate_class: ?objc.Class = null;
var scene_delegate_class: ?objc.Class = null;
var name_bufs: [5][64]u8 = undefined;

fn dylibSuffix() u64 {
    var info: std.c.dl_info = undefined;
    const probe: *const fn () u64 = &dylibSuffix;
    if (std.c.dladdr(@ptrCast(probe), &info) != 0) return std.hash.Wyhash.hash(0, std.mem.span(info.fname));
    return 0xDEADBEEF;
}

fn className(slot: usize, base: []const u8) [:0]const u8 {
    return std.fmt.bufPrintSentinel(&name_bufs[slot], "{s}_{x}", .{ base, dylibSuffix() }, 0) catch unreachable;
}

inline fn cls(name: [:0]const u8) objc.Class {
    return objc.getClass(name).?;
}

inline fn obj(id: c.id) objc.Object {
    return .{ .value = id };
}

fn nsString(s: [*:0]const u8) objc.Object {
    return cls("NSString").msgSend(objc.Object, "stringWithUTF8String:", .{s});
}

fn zigView(self: c.id) ?*root.View {
    const ivar = c.object_getInstanceVariable(self, "zigView", null);
    return @ptrCast(@alignCast(c.object_getIvar(self, ivar)));
}

fn setZigView(self: c.id, view: ?*root.View) void {
    const ivar = c.object_getInstanceVariable(self, "zigView", null);
    c.object_setIvar(self, ivar, @ptrCast(@alignCast(view)));
}

fn dispatch(view: *root.View, ev: root.Event) void {
    _ = common.dispatchEvent(view, &ev);
}

fn impLayerClass(_: c.id, _: c.SEL) callconv(.c) c.id {
    return @ptrCast(@alignCast(cls("CAMetalLayer").value));
}

fn impYes(_: c.id, _: c.SEL) callconv(.c) bool {
    return true;
}

fn span(v: CGFloat) u16 {
    return @intFromFloat(std.math.clamp(@round(v), 0, std.math.maxInt(u16)));
}

fn keyboardOverlap(self: objc.Object, b: CGRect) CGFloat {
    if (keyboard_frame.size.height <= 0 or !self.msgSend(bool, "isFirstResponder", .{})) return 0;
    const window = self.msgSend(c.id, "window", .{}) orelse return 0;
    const space = obj(window).msgSend(objc.Object, "screen", .{}).msgSend(c.id, "coordinateSpace", .{});
    const k = self.msgSend(CGRect, "convertRect:fromCoordinateSpace:", .{ keyboard_frame, space });
    const left = @max(k.origin.x, b.origin.x);
    const right = @min(k.origin.x + k.size.width, b.origin.x + b.size.width);
    if (right <= left or k.origin.y + k.size.height <= b.origin.y) return 0;
    return @max(0, b.origin.y + b.size.height - k.origin.y);
}

fn impLayoutSubviews(self: c.id, sel: c.SEL) callconv(.c) void {
    _ = sel;
    const view = zigView(self) orelse return;
    const v = obj(self);
    const b = v.msgSend(CGRect, "bounds", .{});
    const safe = v.msgSend(UIEdgeInsets, "safeAreaInsets", .{});
    const w = span(b.size.width);
    const h = span(b.size.height);
    const insets: root.Insets = .{
        .left = span(safe.left),
        .top = span(safe.top),
        .right = span(safe.right),
        .bottom = span(@max(safe.bottom, keyboardOverlap(v, b))),
    };
    view.size_hints[@backingInt(root.SizeHint.current_size)] = .{ .width = w, .height = h };
    dispatch(view, .{ .configure = .{ .x = 0, .y = 0, .width = w, .height = h, .style = view.style, .insets = insets } });
    dispatch(view, .{ .expose = .{ .x = 0, .y = 0, .width = w, .height = h } });
    if (zigView(self)) |shown| syncFocus(shown);
}

fn impKeyboard(self: c.id, _: c.SEL, note: c.id) callconv(.c) void {
    const info = obj(note).msgSend(objc.Object, "userInfo", .{});
    const value = info.msgSend(c.id, "objectForKey:", .{UIKeyboardFrameEndUserInfoKey}) orelse return;
    keyboard_frame = obj(value).msgSend(CGRect, "CGRectValue", .{});
    obj(self).msgSend(void, "setNeedsLayout", .{});
}

fn notificationCenter() objc.Object {
    return cls("NSNotificationCenter").msgSend(objc.Object, "defaultCenter", .{});
}

fn impContainerLayoutSubviews(self: c.id, _: c.SEL) callconv(.c) void {
    const container = obj(self);
    const b = container.msgSend(CGRect, "bounds", .{});
    const subviews = container.msgSend(objc.Object, "subviews", .{});
    const n = subviews.msgSend(NSUInteger, "count", .{});
    var i: NSUInteger = 0;
    while (i < n) : (i += 1) subviews.msgSend(objc.Object, "objectAtIndex:", .{i}).msgSend(void, "setFrame:", .{b});
}

fn setIvar(self: c.id, name: [:0]const u8, value: c.id) void {
    c.object_setIvar(self, c.object_getInstanceVariable(self, name, null), value);
}

fn getIvar(self: c.id, name: [:0]const u8) c.id {
    return c.object_getIvar(self, c.object_getInstanceVariable(self, name, null));
}

fn impViewWillAppear(self: c.id, _: c.SEL, animated: bool) callconv(.c) void {
    obj(self).msgSendSuper(cls("UIViewController"), void, "viewWillAppear:", .{animated});
    setIvar(self, "appearing", self);
}

fn impViewDidAppear(self: c.id, _: c.SEL, animated: bool) callconv(.c) void {
    obj(self).msgSendSuper(cls("UIViewController"), void, "viewDidAppear:", .{animated});
    setIvar(self, "appearing", null);
    const window = obj(getIvar(self, "closeWindow") orelse return);
    setIvar(self, "closeWindow", null);
    closeWindow(window);
}

fn closeWindow(window: objc.Object) void {
    window.msgSend(void, "setHidden:", .{true});
    window.release();
}

fn impResignFirstResponder(self: c.id, _: c.SEL) callconv(.c) bool {
    const done = obj(self).msgSendSuper(cls("UIView"), bool, "resignFirstResponder", .{});
    obj(self).msgSend(void, "setNeedsLayout", .{});
    return done;
}

fn impSetNeedsLayout(self: c.id, _: c.SEL) callconv(.c) void {
    obj(self).msgSend(void, "setNeedsLayout", .{});
}

const Phase = enum { begin, update, end };

fn touchSlot(touch: c.id, phase: Phase) ?u32 {
    for (touch_slots, 0..) |t, i| if (t == touch) {
        if (phase == .end) touch_slots[i] = null;
        return @intCast(i);
    };
    if (phase != .begin) return null;
    for (&touch_slots, 0..) |*t, i| if (t.* == null) {
        t.* = touch;
        return @intCast(i);
    };
    return null;
}

fn touches(self: c.id, set: c.id, phase: Phase) void {
    const view = zigView(self) orelse return;
    const all = obj(set).msgSend(objc.Object, "allObjects", .{});
    const n = all.msgSend(NSUInteger, "count", .{});
    var i: NSUInteger = 0;
    while (i < n) : (i += 1) {
        const touch = all.msgSend(objc.Object, "objectAtIndex:", .{i});
        const id = touchSlot(touch.value, phase) orelse continue;
        const p = touch.msgSend(CGPoint, "locationInView:", .{self});
        const te: root.TouchEvent = .{ .time = touch.msgSend(f64, "timestamp", .{}) - start_time, .id = id, .x = p.x, .y = p.y };
        dispatch(view, switch (phase) {
            .begin => .{ .touch_begin = te },
            .update => .{ .touch_update = te },
            .end => .{ .touch_end = te },
        });
    }
}

fn impTouchesBegan(self: c.id, _: c.SEL, set: c.id, _: c.id) callconv(.c) void {
    touches(self, set, .begin);
}
fn impTouchesMoved(self: c.id, _: c.SEL, set: c.id, _: c.id) callconv(.c) void {
    touches(self, set, .update);
}
fn impTouchesEnded(self: c.id, _: c.SEL, set: c.id, _: c.id) callconv(.c) void {
    touches(self, set, .end);
}

const HeldKey = struct { event: root.KeyEvent, typed: bool = false };
var held_enter: ?HeldKey = null;
var held_backspace: ?HeldKey = null;
var forwarding_presses = false;

fn heldKey(key: u32) ?*?HeldKey {
    return switch (key) {
        @backingInt(root.Key.enter), @backingInt(root.Key.pad_enter) => &held_enter,
        @backingInt(root.Key.backspace) => &held_backspace,
        else => null,
    };
}

fn keyTap(view: *root.View, key: root.Key) void {
    if (heldKey(@backingInt(key)).?.*) |*held| {
        defer held.typed = true;
        if (held.typed) dispatch(view, .{ .key_press = held.event });
        return;
    }
    const ke: root.KeyEvent = .{ .time = getTime(view.world), .x = 0, .y = 0, .root_x = 0, .root_y = 0, .state = .{}, .keycode = 0, .key = @backingInt(key) };
    dispatch(view, .{ .key_press = ke });
    dispatch(view, .{ .key_release = ke });
}

fn mapKey(usage: NSInteger, characters: []const u8) u32 {
    const K = root.Key;
    return switch (usage) {
        0x28 => @backingInt(K.enter),
        0x29 => @backingInt(K.escape),
        0x2A => @backingInt(K.backspace),
        0x2B => @backingInt(K.tab),
        0x39 => @backingInt(K.caps_lock),
        0x3A...0x45 => @backingInt(K.f1) + @as(u32, @intCast(usage - 0x3A)),
        0x46 => @backingInt(K.print_screen),
        0x47 => @backingInt(K.scroll_lock),
        0x48 => @backingInt(K.pause),
        0x49 => @backingInt(K.insert),
        0x4A => @backingInt(K.home),
        0x4B => @backingInt(K.page_up),
        0x4C => @backingInt(K.delete),
        0x4D => @backingInt(K.end),
        0x4E => @backingInt(K.page_down),
        0x4F => @backingInt(K.right),
        0x50 => @backingInt(K.left),
        0x51 => @backingInt(K.down),
        0x52 => @backingInt(K.up),
        0x53 => @backingInt(K.num_lock),
        0x54 => @backingInt(K.pad_divide),
        0x55 => @backingInt(K.pad_multiply),
        0x56 => @backingInt(K.pad_subtract),
        0x57 => @backingInt(K.pad_add),
        0x58 => @backingInt(K.pad_enter),
        0x59...0x61 => @backingInt(K.pad_1) + @as(u32, @intCast(usage - 0x59)),
        0x62 => @backingInt(K.pad_0),
        0x63 => @backingInt(K.pad_decimal),
        0x65, 0x76 => @backingInt(K.menu),
        0x67 => @backingInt(K.pad_equal),
        0xE0 => @backingInt(K.ctrl_l),
        0xE1 => @backingInt(K.shift_l),
        0xE2 => @backingInt(K.alt_l),
        0xE3 => @backingInt(K.super_l),
        0xE4 => @backingInt(K.ctrl_r),
        0xE5 => @backingInt(K.shift_r),
        0xE6 => @backingInt(K.alt_r),
        0xE7 => @backingInt(K.super_r),
        else => {
            var it = (std.unicode.Utf8View.init(characters) catch return 0).iterator();
            const char = it.nextCodepoint() orelse return 0;
            return if (char < 0x80) std.ascii.toLower(@intCast(char)) else char;
        },
    };
}

fn keyPresses(view: *root.View, set: c.id, down: bool) void {
    const all = obj(set).msgSend(objc.Object, "allObjects", .{});
    for (0..all.msgSend(NSUInteger, "count", .{})) |i| {
        const key = obj(all.msgSend(objc.Object, "objectAtIndex:", .{i}).msgSend(c.id, "key", .{}) orelse continue);
        const usage = key.msgSend(NSInteger, "keyCode", .{});
        const characters = std.mem.span(key.msgSend(objc.Object, "charactersIgnoringModifiers", .{}).msgSend([*:0]const u8, "UTF8String", .{}));
        const code = mapKey(usage, characters);
        const flags = key.msgSend(NSInteger, "modifierFlags", .{});
        const ke: root.KeyEvent = .{ .time = getTime(view.world), .x = 0, .y = 0, .root_x = 0, .root_y = 0, .state = .{
            .caps_lock = flags & (1 << 16) != 0,
            .shift = flags & (1 << 17) != 0,
            .ctrl = flags & (1 << 18) != 0,
            .alt = flags & (1 << 19) != 0,
            .super = flags & (1 << 20) != 0,
        }, .keycode = @intCast(usage), .key = code };
        if (heldKey(code)) |held| held.* = if (down) .{ .event = ke } else null;
        dispatch(view, if (down) .{ .key_press = ke } else .{ .key_release = ke });
    }
}

fn Presses(comptime super: [:0]const u8, comptime method: [:0]const u8, comptime down: bool) type {
    return struct {
        fn imp(self: c.id, _: c.SEL, set: c.id, event: c.id) callconv(.c) void {
            const outer = forwarding_presses;
            if (!outer) if (pressTarget(self)) |view| keyPresses(view, set, down);
            forwarding_presses = true;
            defer forwarding_presses = outer;
            obj(self).msgSendSuper(cls(super), void, method, .{ set, event });
        }
    };
}

fn pressTarget(self: c.id) ?*root.View {
    if (!obj(self).msgSend(bool, "isKindOfClass:", .{controller_class.?})) return zigView(self);
    const subviews = obj(self).msgSend(objc.Object, "view", .{}).msgSend(objc.Object, "subviews", .{});
    return zigView(subviews.msgSend(c.id, "firstObject", .{}) orelse return null);
}

fn addPresses(class: objc.Class, comptime super: [:0]const u8) void {
    inline for (.{ .{ "pressesBegan:withEvent:", true }, .{ "pressesEnded:withEvent:", false }, .{ "pressesCancelled:withEvent:", false } }) |m|
        std.debug.assert(class.addMethod(m[0], Presses(super, m[0], m[1]).imp));
}

fn focusController(view: *root.View) void {
    const window = ownedWindow(view) orelse return;
    _ = window.msgSend(objc.Object, "rootViewController", .{}).msgSend(bool, "becomeFirstResponder", .{});
}

fn impInsertText(self: c.id, _: c.SEL, text: c.id) callconv(.c) void {
    const view = zigView(self) orelse return;
    const utf8 = std.mem.span(obj(text).msgSend([*:0]const u8, "UTF8String", .{}));
    var it = (std.unicode.Utf8View.init(utf8) catch return).iterator();
    while (it.nextCodepointSlice()) |cp| {
        if (std.mem.eql(u8, cp, "\n")) {
            keyTap(view, .enter);
            continue;
        }
        var string: [8]u8 = @splat(0);
        @memcpy(string[0..cp.len], cp);
        dispatch(view, .{ .text = .{
            .time = getTime(view.world),
            .x = 0,
            .y = 0,
            .root_x = 0,
            .root_y = 0,
            .state = .{},
            .keycode = 0,
            .character = std.unicode.utf8Decode(cp) catch 0,
            .string = string,
        } });
    }
}

fn impDeleteBackward(self: c.id, _: c.SEL) callconv(.c) void {
    if (zigView(self)) |view| keyTap(view, .backspace);
}

var world_visible = true;

fn setWorldVisible(visible: bool) void {
    world_visible = visible;
    const world = world_ref orelse return;
    for (world.views.items) |view| {
        const v = uiView(view) orelse continue;
        if (v.msgSend(bool, "isHidden", .{})) continue;
        view.visible = visible;
        common.dispatchOccluded(view, !visible);
        syncFocus(view);
        if (visible) dispatch(view, .{ .expose = .{ .x = 0, .y = 0, .width = 0, .height = 0 } });
    }
}

fn syncFocus(view: *root.View) void {
    const v = uiView(view) orelse return;
    const focus = hasFocus(view);
    if (focus == (getIvar(v.value, "focused") != null)) return;
    setIvar(v.value, "focused", if (focus) v.value else null);
    dispatch(view, if (focus) .{ .focus_in = .{ .mode = .normal } } else .{ .focus_out = .{ .mode = .normal } });
}

fn impKeyWindow(self: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    if (zigView(self)) |view| syncFocus(view);
}

fn impDidMoveToWindow(self: c.id, _: c.SEL) callconv(.c) void {
    obj(self).msgSendSuper(cls("UIView"), void, "didMoveToWindow", .{});
    if (zigView(self)) |view| syncFocus(view);
}

fn impDidFinishLaunching(_: c.id, _: c.SEL, _: c.id, _: c.id) callconv(.c) bool {
    return true;
}

fn impConfigurationForScene(_: c.id, _: c.SEL, _: c.id, session: c.id, _: c.id) callconv(.c) c.id {
    const role = obj(session).msgSend(c.id, "role", .{});
    const config = cls("UISceneConfiguration").msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithName:sessionRole:", .{ @as(c.id, null), role });
    config.msgSend(void, "setDelegateClass:", .{scene_delegate_class.?});
    return config.msgSend(c.id, "autorelease", .{});
}

fn impSceneWillConnect(self: c.id, _: c.SEL, scene: c.id, _: c.id, _: c.id) callconv(.c) void {
    window_scene = obj(scene).retain().value;
    obj(self).msgSend(void, "performSelector:withObject:afterDelay:", .{ objc.sel("zpuglRun:").value, @as(c.id, null), @as(f64, 0) });
}

fn impRun(_: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    if (entry_fn) |f| f();
    std.process.exit(0);
}

fn impSceneBackground(_: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    setWorldVisible(false);
}

fn impSceneForeground(_: c.id, _: c.SEL, _: c.id) callconv(.c) void {
    setWorldVisible(true);
}

fn subclass(slot: usize, super: [:0]const u8, base: []const u8) objc.Class {
    return objc.allocateClassPair(cls(super), className(slot, base)).?;
}

fn registerClasses() void {
    if (view_class != null) return;

    const v = subclass(0, "UIView", "ZpuglUIView");
    _ = v.addIvar("zigView");
    _ = v.addIvar("ownedWindow");
    _ = v.addIvar("focused");
    const meta: objc.Class = .{ .value = c.object_getClass(@ptrCast(@alignCast(v.value))) };
    std.debug.assert(meta.addMethod("layerClass", impLayerClass));
    std.debug.assert(v.addMethod("layoutSubviews", impLayoutSubviews));
    std.debug.assert(v.addMethod("safeAreaInsetsDidChange", impSetNeedsLayout));
    std.debug.assert(v.addMethod("zpuglKeyboard:", impKeyboard));
    std.debug.assert(v.addMethod("zpuglKeyWindow:", impKeyWindow));
    std.debug.assert(v.addMethod("didMoveToWindow", impDidMoveToWindow));
    std.debug.assert(v.addMethod("zpuglClient:", impClient));
    std.debug.assert(v.addMethod("canBecomeFirstResponder", impYes));
    std.debug.assert(v.addMethod("resignFirstResponder", impResignFirstResponder));
    std.debug.assert(v.addMethod("hasText", impYes));
    std.debug.assert(v.addMethod("insertText:", impInsertText));
    std.debug.assert(v.addMethod("deleteBackward", impDeleteBackward));
    std.debug.assert(v.addMethod("touchesBegan:withEvent:", impTouchesBegan));
    std.debug.assert(v.addMethod("touchesMoved:withEvent:", impTouchesMoved));
    std.debug.assert(v.addMethod("touchesEnded:withEvent:", impTouchesEnded));
    std.debug.assert(v.addMethod("touchesCancelled:withEvent:", impTouchesEnded));
    addPresses(v, "UIView");
    if (c.objc_getProtocol("UIKeyInput")) |p| _ = c.class_addProtocol(v.value, p);
    objc.registerClassPair(v);
    view_class = v;

    const ct = subclass(1, "UIView", "ZpuglUIContainer");
    std.debug.assert(ct.addMethod("layoutSubviews", impContainerLayoutSubviews));
    objc.registerClassPair(ct);
    container_class = ct;

    const vc = subclass(4, "UIViewController", "ZpuglViewController");
    _ = vc.addIvar("appearing");
    _ = vc.addIvar("closeWindow");
    std.debug.assert(vc.addMethod("viewWillAppear:", impViewWillAppear));
    std.debug.assert(vc.addMethod("viewDidAppear:", impViewDidAppear));
    std.debug.assert(vc.addMethod("canBecomeFirstResponder", impYes));
    addPresses(vc, "UIViewController");
    objc.registerClassPair(vc);
    controller_class = vc;

    const sd = subclass(2, "UIResponder", "ZpuglSceneDelegate");
    std.debug.assert(sd.addMethod("scene:willConnectToSession:options:", impSceneWillConnect));
    std.debug.assert(sd.addMethod("sceneDidEnterBackground:", impSceneBackground));
    std.debug.assert(sd.addMethod("sceneWillEnterForeground:", impSceneForeground));
    std.debug.assert(sd.addMethod("zpuglRun:", impRun));
    if (c.objc_getProtocol("UIWindowSceneDelegate")) |p| _ = c.class_addProtocol(sd.value, p);
    objc.registerClassPair(sd);
    scene_delegate_class = sd;

    const ad = subclass(3, "UIResponder", "ZpuglAppDelegate");
    std.debug.assert(ad.addMethod("application:didFinishLaunchingWithOptions:", impDidFinishLaunching));
    std.debug.assert(ad.addMethod("application:configurationForConnectingSceneSession:options:", impConfigurationForScene));
    if (c.objc_getProtocol("UIApplicationDelegate")) |p| _ = c.class_addProtocol(ad.value, p);
    objc.registerClassPair(ad);
    app_delegate_class = ad;
}

pub fn runApplication(entry: *const fn () void) noreturn {
    entry_fn = entry;
    start_time = CACurrentMediaTime();
    registerClasses();
    const name = c.class_getName(app_delegate_class.?.value);
    std.process.exit(@intCast(UIApplicationMain(0, null, null, nsString(name).value) & 0xff));
}

pub fn createView(view: *root.View) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    registerClasses();
    world_ref = view.world;
    const size = view.size_hints[@backingInt(root.SizeHint.default_size)];
    const frame: CGRect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = @floatFromInt(size.width), .height = @floatFromInt(size.height) } };
    const uiview = view_class.?.msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "initWithFrame:", .{frame});
    setZigView(uiview.value, view);
    uiview.msgSend(void, "setMultipleTouchEnabled:", .{true});
    notificationCenter().msgSend(void, "addObserver:selector:name:object:", .{ uiview, objc.sel("zpuglKeyboard:"), UIKeyboardWillChangeFrameNotification, @as(c.id, null) });
    for ([_]c.id{ UIWindowDidBecomeKeyNotification, UIWindowDidResignKeyNotification }) |name|
        notificationCenter().msgSend(void, "addObserver:selector:name:object:", .{ uiview, objc.sel("zpuglKeyWindow:"), name, @as(c.id, null) });

    if (view.parent != 0) {
        obj(@ptrFromInt(view.parent)).msgSend(void, "addSubview:", .{uiview});
    } else {
        const scene = obj(window_scene orelse return .realize_failed);
        const scale = scene.msgSend(objc.Object, "screen", .{}).msgSend(CGFloat, "nativeScale", .{});
        uiview.msgSend(void, "setContentScaleFactor:", .{scale});
        const window = cls("UIWindow").msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "initWithWindowScene:", .{scene});
        const container = container_class.?.msgSend(objc.Object, "alloc", .{})
            .msgSend(objc.Object, "initWithFrame:", .{window.msgSend(CGRect, "bounds", .{})});
        container.msgSend(void, "setBackgroundColor:", .{cls("UIColor").msgSend(objc.Object, "blackColor", .{})});
        container.msgSend(void, "addSubview:", .{uiview});
        const vc = controller_class.?.msgSend(objc.Object, "alloc", .{}).msgSend(objc.Object, "init", .{});
        vc.msgSend(void, "setView:", .{container});
        window.msgSend(void, "setRootViewController:", .{vc});
        setIvar(uiview.value, "ownedWindow", window.value);
        container.release();
        vc.release();
    }
    if (view.parent == 0) uiview.msgSend(void, "setHidden:", .{true});
    view.handle = uiview.value;
    view.visible = view.parent != 0;
    view.occluded = view.parent == 0 or !world_visible;
    return .success;
}

fn uiView(view: *root.View) ?objc.Object {
    return obj(@ptrCast(@alignCast(view.handle orelse return null)));
}

fn ownedWindow(view: *root.View) ?objc.Object {
    const v = uiView(view) orelse return null;
    return obj(getIvar(v.value, "ownedWindow") orelse return null);
}

pub fn destroyView(view: *root.View) void {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return;
    const window = ownedWindow(view);
    setZigView(v.value, null);
    held_enter = null;
    held_backspace = null;
    notificationCenter().msgSend(void, "removeObserver:", .{v});
    v.msgSend(void, "removeFromSuperview", .{});
    v.release();
    if (window) |w| {
        const vc = w.msgSend(objc.Object, "rootViewController", .{});
        if (getIvar(vc.value, "appearing") != null) setIvar(vc.value, "closeWindow", w.value) else closeWindow(w);
    }
    view.handle = null;
}

pub fn showView(view: *root.View, _: root.ShowCommand) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    if (ownedWindow(view)) |w| w.msgSend(void, "makeKeyAndVisible", .{});
    v.msgSend(void, "setHidden:", .{false});
    if (!v.msgSend(bool, "isFirstResponder", .{})) focusController(view);
    view.visible = true;
    common.dispatchStyle(view, true, false);
    common.dispatchOccluded(view, !world_visible);
    syncFocus(view);
    return .success;
}

pub fn hideView(view: *root.View) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    v.msgSend(void, "setHidden:", .{true});
    view.visible = false;
    common.dispatchStyle(view, false, false);
    common.dispatchOccluded(view, true);
    syncFocus(view);
    return .success;
}

pub fn update(world: *root.World, timeout: f64) root.Status {
    if (world.type == .module) return .success;
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, timeout, 1) == kCFRunLoopRunHandledSource) {
        while (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, 1) == kCFRunLoopRunHandledSource) {}
    }
    var i: usize = 0;
    while (i < world.views.items.len) : (i += 1) {
        if (uiView(world.views.items[i])) |v| v.msgSend(void, "layoutIfNeeded", .{});
    }
    return .success;
}

fn impClient(self: c.id, _: c.SEL, data: c.id) callconv(.c) void {
    const view = zigView(self) orelse return;
    var d: [2]usize = undefined;
    for (&d, 0..) |*x, i| x.* = obj(data).msgSend(objc.Object, "objectAtIndex:", .{i}).msgSend(usize, "unsignedLongValue", .{});
    dispatch(view, .{ .client = .{ .data1 = d[0], .data2 = d[1] } });
}

fn sendClient(v: objc.Object, data: [2]usize) void {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    var numbers: [2]c.id = undefined;
    for (&numbers, data) |*n, x| n.* = cls("NSNumber").msgSend(c.id, "numberWithUnsignedLong:", .{x});
    const array = cls("NSArray").msgSend(c.id, "arrayWithObjects:count:", .{ @as([*]const c.id, &numbers), @as(usize, 2) });
    v.msgSend(void, "performSelectorOnMainThread:withObject:waitUntilDone:", .{ objc.sel("zpuglClient:"), array, false });
}

pub fn getTime(_: *root.World) f64 {
    return CACurrentMediaTime() - start_time;
}

pub fn getScaleFactor(view: *root.View) f64 {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return 1.0;
    return v.msgSend(CGFloat, "contentScaleFactor", .{});
}

pub fn sendEvent(view: *root.View, event: *const root.Event) root.Status {
    const v = uiView(view) orelse return .bad_call;
    switch (event.*) {
        .client => |cl| sendClient(v, .{ cl.data1, cl.data2 }),
        else => return .unsupported,
    }
    return .success;
}

pub fn obscureView(view: *root.View) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    v.msgSend(void, "setNeedsLayout", .{});
    return .success;
}

pub fn obscureRegion(view: *root.View, _: i32, _: i32, _: u32, _: u32) root.Status {
    return obscureView(view);
}

pub fn grabFocus(view: *root.View) root.Status {
    return if (uiView(view) == null) .bad_call else .success;
}

pub fn hasFocus(view: *root.View) bool {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return false;
    const window = v.msgSend(c.id, "window", .{});
    return world_visible and window != null and !v.msgSend(bool, "isHidden", .{}) and obj(window).msgSend(bool, "isKeyWindow", .{});
}

pub fn startTextInput(view: *root.View, _: root.TextInputRect) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    _ = v.msgSend(bool, "becomeFirstResponder", .{});
    return .success;
}

pub fn stopTextInput(view: *root.View) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    _ = v.msgSend(bool, "resignFirstResponder", .{});
    focusController(view);
    return .success;
}

pub fn setTextInputRect(_: *root.View, _: root.TextInputRect) root.Status {
    return .success;
}

pub fn setCursor(_: *root.View, _: root.Cursor) root.Status {
    return .success;
}

pub fn setViewStyle(_: *root.View, _: root.ViewStyleFlags) root.Status {
    return .success;
}

pub fn osStyle(_: *root.View) root.ViewStyleFlags {
    return .{};
}

pub fn applySizeHints(_: *root.View) root.Status {
    return .success;
}

pub fn setViewSize(view: *root.View, w: u32, h: u32) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    if (view.parent == 0) return .success;
    var f = v.msgSend(CGRect, "frame", .{});
    f.size = .{ .width = @floatFromInt(w), .height = @floatFromInt(h) };
    v.msgSend(void, "setFrame:", .{f});
    return .success;
}

pub fn setViewPosition(view: *root.View, x: i32, y: i32) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return .bad_call;
    if (view.parent == 0) return .success;
    var f = v.msgSend(CGRect, "frame", .{});
    f.origin = .{ .x = @floatFromInt(x), .y = @floatFromInt(y) };
    v.msgSend(void, "setFrame:", .{f});
    return .success;
}

pub fn startTimer(_: *root.World, _: *root.View, _: usize, _: f64) root.Status {
    return .unsupported;
}

pub fn stopTimer(_: *root.World, _: *root.View, _: usize) root.Status {
    return .unsupported;
}

pub fn deinitWorld(world: *root.World) void {
    if (world_ref == world) world_ref = null;
    clipboard_buf.deinit(world.allocator);
    clipboard_buf = .empty;
}

pub fn getNativeWorld(_: *root.World) ?*anyopaque {
    return null;
}

fn pasteboard() objc.Object {
    return cls("UIPasteboard").msgSend(objc.Object, "generalPasteboard", .{});
}

pub fn paste(view: *root.View) root.Status {
    if (view.handle == null) return .bad_call;
    dispatch(view, .{ .data_offer = .{ .time = getTime(view.world), .x = 0, .y = 0, .clipboard = .general } });
    return .success;
}

pub fn getNumClipboardTypes(_: *root.View, clipboard: root.Clipboard) u32 {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    if (clipboard != .general) return 0;
    return if (pasteboard().msgSend(bool, "hasStrings", .{})) 1 else 0;
}

pub fn getClipboardType(_: *root.View, clipboard: root.Clipboard, type_index: u32) ?[]const u8 {
    if (clipboard != .general or type_index != 0) return null;
    return "text/plain";
}

pub fn acceptOffer(view: *root.View, offer: *const root.DataOfferEvent, type_index: u32, _: root.DataAction, _: i32, _: i32, _: u32, _: u32) root.Status {
    dispatch(view, .{ .data = .{ .time = offer.time, .x = 0, .y = 0, .clipboard = offer.clipboard, .type_index = type_index } });
    return .success;
}

pub fn rejectOffer(_: *root.View, _: *const root.DataOfferEvent, _: i32, _: i32, _: u32, _: u32) root.Status {
    return .unsupported;
}

pub fn getClipboard(view: *root.View, clipboard: root.Clipboard, type_index: u32) ?[]const u8 {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    if (clipboard != .general or type_index != 0) return null;
    const s = pasteboard().msgSend(c.id, "string", .{}) orelse return null;
    const utf8 = std.mem.span(obj(s).msgSend([*:0]const u8, "UTF8String", .{}));
    clipboard_buf.clearRetainingCapacity();
    clipboard_buf.appendSlice(view.world.allocator, utf8) catch return null;
    return clipboard_buf.items;
}

pub fn setClipboard(_: *root.View, clipboard: root.Clipboard, _: []const u8, data: []const u8) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    if (clipboard != .general) return .unsupported;
    const s = cls("NSString").msgSend(objc.Object, "alloc", .{})
        .msgSend(objc.Object, "initWithBytes:length:encoding:", .{ data.ptr, data.len, @as(NSUInteger, 4) });
    defer s.release();
    pasteboard().msgSend(void, "setString:", .{s});
    return .success;
}

pub fn openUrl(url: [:0]const u8) root.Status {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const nsurl = cls("NSURL").msgSend(c.id, "URLWithString:", .{nsString(url.ptr)}) orelse return .bad_parameter;
    const app = cls("UIApplication").msgSend(objc.Object, "sharedApplication", .{});
    const opts = cls("NSDictionary").msgSend(objc.Object, "dictionary", .{});
    app.msgSend(void, "openURL:options:completionHandler:", .{ nsurl, opts, @as(?*anyopaque, null) });
    return .success;
}

pub fn prefersDark(view: *root.View) ?bool {
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    const v = uiView(view) orelse return null;
    return v.msgSend(objc.Object, "traitCollection", .{}).msgSend(NSInteger, "userInterfaceStyle", .{}) == 2;
}
