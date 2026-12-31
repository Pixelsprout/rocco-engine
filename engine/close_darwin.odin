package engine

import sapp "../sokol-odin/sokol/app"
import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import ObjC "core:sys/darwin/ObjectiveC"

// NSApplicationTerminateReply.
TERMINATE_CANCEL :: NS.UInteger(0)
TERMINATE_NOW :: NS.UInteger(1)

// Quit in the Dock ends the app without an event from sokol, so the host adds
// the question of AppKit to sokol's delegate. Call it before sapp.run, because
// AppKit can keep what a delegate answers to.
platform_watch_app_quit :: proc() {
	delegate := ObjC.objc_lookUpClass("_sapp_macos_app_delegate")
	added := ObjC.class_addMethod(delegate, ObjC.sel_registerName("applicationShouldTerminate:"), auto_cast app_should_terminate, "Q@:@")
	assert(bool(added), "sokol's app delegate has no place for applicationShouldTerminate:")
}

// AppKit also asks this after the last window closed.
@(private = "file")
app_should_terminate :: proc "c" (self: ObjC.id, cmd: ObjC.SEL, app: ^NS.Object) -> NS.UInteger {
	context = g_state.ctx
	if !host_close(&g_state) { return TERMINATE_NOW }
	// The Dock does not bring the window forward, and the game now asks in it.
	window := (^NS.Object)(sapp.macos_get_window())
	intrinsics.objc_send(nil, app, "activateIgnoringOtherApps:", NS.BOOL(true))
	if intrinsics.objc_send(NS.BOOL, window, "isMiniaturized") {
		intrinsics.objc_send(nil, window, "deminiaturize:", app)
	}
	intrinsics.objc_send(nil, window, "makeKeyAndOrderFront:", app)
	return TERMINATE_CANCEL
}
