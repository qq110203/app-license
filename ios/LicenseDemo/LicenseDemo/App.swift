import SwiftUI

@main
struct LicenseDemoApp: App {
    @StateObject private var license = LicenseManager()

    var body: some Scene {
        WindowGroup {
            // 未激活时 LicenseGate 会把里面的内容整体换成激活页
            LicenseGate(manager: license) {
                ContentView().environmentObject(license)
            }
        }
    }
}
