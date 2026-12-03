import Darwin
import Foundation

// A share extension's process starts in Foundation's NSExtensionMain, which loads the principal class its Info.plist
// names (`AmbientShareViewController`). SwiftPM builds an executable with a `main`, so this one hands over at once.
typealias ExtensionMain = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "NSExtensionMain") else {  // RTLD_DEFAULT
    fputs("AmbientShare: NSExtensionMain isn't available\n", stderr)
    exit(1)
}
// Keeps the view controller's class in the binary: nothing else refers to it by name.
_ = ShareViewController.self
exit(unsafeBitCast(symbol, to: ExtensionMain.self)(CommandLine.argc, CommandLine.unsafeArgv))
