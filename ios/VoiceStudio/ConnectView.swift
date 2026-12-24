import SwiftUI

struct ConnectView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    TextField("Address, for example 192.168.1.5", text: $model.address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("PIN", text: $model.pin)
                        .keyboardType(.asciiCapableNumberPad)
                } header: {
                    Text("Your computer")
                } footer: {
                    Text("On your computer, open VoiceStudio and turn on “Share on your network”. Enter the address and PIN it shows. Both devices need the same Wi-Fi.")
                }
                Section {
                    Button {
                        Task { await model.connect() }
                    } label: {
                        if model.isConnecting { ProgressView() } else { Text("Connect") }
                    }
                    .disabled(model.isConnecting || model.address.trimmingCharacters(in: .whitespaces).isEmpty)
                    ErrorText(message: model.errorMessage)
                }
            }
            .navigationTitle("VoiceStudio")
        }
    }
}
