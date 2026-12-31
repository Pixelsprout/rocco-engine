#+build darwin
#+test
package engine

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import ObjC "core:sys/darwin/ObjectiveC"
import "core:testing"

// The panel gives an NSURL. AppKit can split é into e and U+0301, and macOS opens
// both forms.
@(test)
test_the_url_of_the_panel_gives_the_path :: proc(t: ^testing.T) {
	NS.scoped_autoreleasepool()
	for path in ([]string{"/", "/Library", "/a b/e\u0301 😀/50% #1?"}) {
		testing.expect_value(t, folder_panel_choice(folder_panel_url(path)), Folder_Choice{kind = .Chosen, text = path})
	}
	bytes := intrinsics.objc_send(^NS.Object, (^NS.Object)(ObjC.objc_lookUpClass("NSURL")), "URLWithString:", folder_panel_string("file:///a/%ff"))
	testing.expect_value(t, folder_panel_choice(bytes), Folder_Choice{kind = .Not_Utf8})
	testing.expect_value(t, folder_panel_choice(nil).kind, Folder_Choice_Kind.Not_Available)
}
