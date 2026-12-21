import SwiftUI
import UIKit

@MainActor
struct PairHostView: View {
    @ObservedObject var model: HostListModel
    @Environment(\.dismiss) private var dismiss
    @State private var linkString = ""
    @State private var relayPayloadString = ""
    @State private var isWorking = false
    @State private var isPresentingScanner = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Button {
                        isPresentingScanner = true
                    } label: {
                        Label("扫码添加", systemImage: "qrcode.viewfinder")
                    }
                    .disabled(isWorking)
                }

                Section("局域网主机") {
                    TextField("启动链接（http://主机/?token=…）", text: $linkString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("添加局域网主机") {
                        let link = linkString
                        startPairing { await model.addLanHost(linkString: link) }
                    }
                    .disabled(isWorking || linkString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section("Relay 主机") {
                    TextField("Relay 配对码（二维码内容）", text: $relayPayloadString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Relay 配对") {
                        let payload = relayPayloadString
                        let deviceName = UIDevice.current.name
                        startPairing { await model.addRelayHost(payloadString: payload, deviceName: deviceName) }
                    }
                    .disabled(isWorking || relayPayloadString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let error = model.pairingError {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }
            }
            .onAppear {
                model.pairingError = nil
            }
            .navigationTitle("添加主机")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .fullScreenCover(isPresented: $isPresentingScanner) {
                QRScannerScreen { code in
                    handleScannedCode(code)
                }
            }
        }
    }

    private func handleScannedCode(_ code: String) {
        switch PairingScanRouter.route(code) {
        case .lan:
            let link = code.trimmingCharacters(in: .whitespacesAndNewlines)
            startPairing { await model.addLanHost(linkString: link) }
        case .relay:
            let payload = code.trimmingCharacters(in: .whitespacesAndNewlines)
            let deviceName = UIDevice.current.name
            startPairing { await model.addRelayHost(payloadString: payload, deviceName: deviceName) }
        case .invalid:
            model.pairingError = "二维码不是有效的 DSH 启动链接或 Relay 配对码"
        }
    }

    private func startPairing(_ operation: @escaping @MainActor () async -> Void) {
        isWorking = true
        Task { @MainActor in
            await operation()
            isWorking = false
            if model.pairingError == nil {
                linkString = ""
                relayPayloadString = ""
                dismiss()
            }
        }
    }
}
