import Testing
@testable import RecordCallCore

@Test func helperProcessResolvesToOutermostApp() {
    let path = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/131.0/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
    #expect(AppResolver.owningAppPath(executablePath: path) == "/Applications/Google Chrome.app")
}

@Test func plainAppResolvesToItself() {
    #expect(AppResolver.owningAppPath(executablePath: "/Applications/Microsoft Teams.app/Contents/MacOS/MSTeams") == "/Applications/Microsoft Teams.app")
}

@Test func processOutsideAnyAppHasNoOwningApp() {
    let path = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU"
    #expect(AppResolver.owningAppPath(executablePath: path) == nil)
}

@Test func webKitGPUProcessIsAttributedToSafari() {
    #expect(AppResolver.knownOwner(ofBundleID: "com.apple.WebKit.GPU") == AudioProcess(bundleID: "com.apple.Safari", name: "Safari"))
    #expect(AppResolver.knownOwner(ofBundleID: "com.example.autre") == nil)
}
