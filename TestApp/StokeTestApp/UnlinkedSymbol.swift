import SwiftUI

/// A function declared here and defined nowhere, like a C function in a header whose source file is not in the target.
/// The app never calls it, so it links. stoke's tests call it from an edited body: the replacement compiles and links,
/// and the loader's dlopen then fails on the missing symbol, which must answer "rebuild needed" with the load error.
@_silgen_name("stoke_test_app_unlinked_color")
func unlinkedColor() -> Color
