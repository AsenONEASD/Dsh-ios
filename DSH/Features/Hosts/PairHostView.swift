import SwiftUI
import UIKit

@MainActor
struct PairHostView: View {
    @ObservedObject var model: HostListModel
    @Environment(\.dismiss) private var dismiss
    @State private var linkString = ""
    @State private var relayPayloadString = ""
    @State private var isWorking = false

    var body: some View {
        NavigationView {
            Form {
                Section("局域网主机") {
                    TextField("启动链接（http://主机/?token=…）", text: $linkString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("添加局域网主机") {
                        isWorking = true
                        let link = linkString
                        Task {
                            await model.addLanHost(linkString: link)
                            isWorking = false
                            if model.pairingError == nil {
                                linkString = ""
                                dismiss()
                            }
                        }
                    }
                    .disabled(isWorking || linkString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section("Relay 主机") {
                    TextField("Relay 配对码（二维码内容）", text: $relayPayloadString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Relay 配对") {
                        isWorking = true
                        let payload = relayPayloadString
                        let deviceName = UIDevice.current.name
                        Task {
                            await model.addRelayHost(payloadString: payload, deviceName: deviceName)
                            isWorking = false
                            if model.pairingError == nil {
                                relayPayloadString = ""
                                dismiss()
                            }
                        }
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
        }
    }
}
