import SwiftUI

@main
struct LicenseDemoApp: App {
    @StateObject private var license = LicenseManager()

    var body: some Scene {
        WindowGroup {
            // 硬门禁：第一帧就用同步判定（验签 + 设备 + 过期）决定显示谁。
            // 没有有效授权时，根视图只能是激活页，主界面代码根本不会被执行，
            // 也不存在“先渲染主界面再切走”的时序问题。
            if license.hasValidLocalLicense {
                ContentView()
                    .environmentObject(license)
                    .overlay(alignment: .bottom) {
                        Text(appBuildStamp)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    .task { license.start() }   // 进主界面后仍然在后台复核一次
            } else {
                ActivationView(manager: license)
                    .overlay(alignment: .bottom) {
                        Text("未授权 · " + appBuildStamp)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 2)
                    }
                    .task { license.start() }
            }
        }
    }
}
