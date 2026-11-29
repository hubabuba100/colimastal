import SwiftUI

struct ColimaLogPanel: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if appState.isActivityRunning {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "terminal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(appState.colimaActionTitle ?? "Activity Output")
                    .font(.caption.weight(.semibold))

                Spacer()

                if !appState.isActivityRunning {
                    Button {
                        appState.dismissColimaLogs()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(appState.colimaLogs.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 160)
                .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onChange(of: appState.colimaLogs.count) { _, newCount in
                    if newCount > 0 {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(newCount - 1, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
