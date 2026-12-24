import SwiftUI
import UIKit

struct DictateView: View {
    @Environment(AppModel.self) private var model
    @State private var recorder = Recorder()
    @State private var transcript = ""
    @State private var isTranscribing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    RecordButton(recorder: recorder)
                        .disabled(isTranscribing)
                    if isTranscribing { ProgressView("Transcribing…") }
                    ErrorText(message: errorMessage ?? recorder.errorMessage)
                }
                if !transcript.isEmpty {
                    Section("Text") {
                        Text(transcript).textSelection(.enabled)
                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = transcript }
                        ShareLink("Share", item: transcript)
                    }
                }
            }
            .navigationTitle("Dictate")
            .onChange(of: recorder.recording) { _, audio in
                if let audio { Task { await transcribe(audio) } }
            }
            .onChange(of: recorder.isRecording) { _, recording in
                if recording { errorMessage = nil }
            }
            .onDisappear { recorder.stop() }
        }
    }

    private func transcribe(_ audio: Data) async {
        guard let client = model.client else { return }
        isTranscribing = true
        defer { isTranscribing = false }
        do {
            transcript = try await client.transcribe(audio: audio)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
