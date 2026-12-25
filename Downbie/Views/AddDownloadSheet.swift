import SwiftUI

struct AddDownloadSheet: View {
    @Environment(\.dismiss) private var dismiss

    let settings: AppSettings
    let onSubmit: (String, DownloadOptions) -> Void

    @State private var urlText = ""
    @State private var quality: QualityPreset
    @State private var audioFormat: AudioFormat
    @State private var subtitleMode: SubtitleMode
    @State private var postprocess: PostprocessMode

    init(settings: AppSettings, onSubmit: @escaping (String, DownloadOptions) -> Void) {
        self.settings = settings
        self.onSubmit = onSubmit
        _quality = State(initialValue: settings.defaultQuality)
        _audioFormat = State(initialValue: settings.defaultAudioFormat)
        _subtitleMode = State(initialValue: settings.defaultSubtitleMode)
        _postprocess = State(initialValue: settings.defaultPostprocess)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新增下載任務")
                .font(.title2.bold())

            VStack(alignment: .leading, spacing: 6) {
                Text("貼上一個或多個影片網址（每行一個）")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                TextEditor(text: $urlText)
                    .font(.body.monospaced())
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.separator, lineWidth: 1)
                    )
            }

            Form {
                Picker("畫質", selection: $quality) {
                    ForEach(QualityPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                if quality == .audioOnly {
                    Picker("音訊格式", selection: $audioFormat) {
                        ForEach(AudioFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }
                } else {
                    Picker("後製封裝", selection: $postprocess) {
                        ForEach(PostprocessMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                }

                Picker("字幕下載", selection: $subtitleMode) {
                    ForEach(SubtitleMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("從剪貼簿貼上") {
                    if let text = NSPasteboard.general.string(forType: .string) {
                        urlText = text
                    }
                }

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("開始下載") {
                    let options = DownloadOptions(
                        quality: quality,
                        audioFormat: audioFormat,
                        subtitleMode: subtitleMode,
                        subtitleLanguages: settings.subtitleLanguages,
                        postprocess: postprocess,
                        outputDirectory: settings.outputDirectoryURL
                    )
                    onSubmit(urlText, options)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(DownloadManager.extractURLs(from: urlText).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
