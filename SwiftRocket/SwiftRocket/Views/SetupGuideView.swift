import SwiftUI
import UIKit

/// Step-by-step instructions for pointing the system proxy at this app.
struct SetupGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var proxy: ProxyManager

    @State private var copied = false

    private var address: String {
        if case .running(let port, _) = proxy.status {
            return "127.0.0.1:\(port)"
        }
        return "127.0.0.1:\(proxy.listenPort)"
    }

    private var port: String {
        "\(proxy.listenPort)"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(address)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        Button {
                            UIPasteboard.general.string = address
                            withAnimation { copied = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                withAnimation { copied = false }
                            }
                        } label: {
                            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.footnote)
                        }
                        .buttonStyle(.bordered)
                    }
                } header: {
                    Text("代理地址")
                } footer: {
                    Text("同一端口同时支持 SOCKS5 与 HTTP。iOS 系统设置只提供 HTTP 代理，所以填这个地址即可。")
                }

                Section {
                    step(1, "打开「设置」→「无线局域网」")
                    step(2, "点当前 Wi-Fi 右侧的 ⓘ 图标")
                    step(3, "滑到底部，点「配置代理」")
                    step(4, "选择「手动」")
                    step(5, "「服务器」填 127.0.0.1，「端口」填 \(port)")
                    step(6, "打开「鉴权」开关？—— 保持关闭")
                } header: {
                    Text("iOS 设置")
                }

                Section {
                    bullet("App 必须保持在前台：iOS 会挂起后台 App，代理会随之断开。")
                    bullet("只对 Wi-Fi 生效，蜂窝网络不支持系统代理。")
                    bullet("部分 App 不读取系统代理设置（例如自带网络栈的 App）。")
                    bullet("关闭代理后记得回「配置代理」选「关闭」，否则会断网。")
                } header: {
                    Text("注意事项")
                }

                Section {
                    Text("想要真正的全局代理（后台常驻、蜂窝也生效），需要 NetworkExtension 权限，也就是付费的 Apple 开发者账号。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("如何在本机使用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))
            Text(text).font(.subheadline)
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 4))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            Text(text).font(.footnote)
        }
    }
}
