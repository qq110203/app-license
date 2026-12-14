import SwiftUI

/// 演示用主界面：展示授权信息 + 一个被授权的功能入口。
/// 接你自己的 app 时，把这个文件的内容换成你的业务代码，
/// 保留「关键功能入口检查 license.isUnlocked」这个习惯即可。
struct ContentView: View {
    @EnvironmentObject private var license: LicenseManager
    @State private var showPro = false

    private var statusText: String {
        switch license.state {
        case .checking:      return "校验中"
        case .activated:     return "已激活"
        case .grace:         return "离线宽限中"
        case .expired:       return "已过期"
        case .revoked:       return "已吊销"
        case .needsActivation: return "未激活"
        }
    }

    private var expText: String {
        guard let d = license.expireDate else { return "—" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("授权信息") {
                    LabeledContent("状态", value: statusText)
                    LabeledContent("套餐", value: license.plan)
                    LabeledContent("到期", value: expText)
                    LabeledContent("设备指纹", value: String(DeviceIdentity.fingerprint().prefix(12)) + "…")
                }

                Section("功能演示") {
                    Button {
                        showPro = true
                    } label: {
                        Label("打开 Pro 功能", systemImage: "star.fill")
                    }
                    .disabled(!license.isUnlocked)

                    if !license.isUnlocked {
                        Text("未解锁：请先激活")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button("重新校验授权") {
                        license.start()
                    }
                }
            }
            .navigationTitle("License Demo")
            .sheet(isPresented: $showPro) {
                NavigationStack {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.green)
                        Text("这是付费功能").font(.title3.bold())
                        Text("能看到这个页面，说明 license.isUnlocked == true")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .navigationTitle("Pro")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showPro = false }
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    ContentView().environmentObject(LicenseManager())
}
