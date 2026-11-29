import AppKit
import SwiftUI

struct AboutView: View {
    private var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 14) {
            appIconImage
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)

            VStack(spacing: 4) {
                Text("Colimastal")
                    .font(.title2.weight(.semibold))

                Text(versionString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("A minimalistic native macOS UI for Colima with Docker and Docker Compose.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)

            Divider()
                .padding(.horizontal, 16)

            VStack(spacing: 4) {
                Text("Released under the MIT License")
                    .font(.caption.weight(.medium))
                Link("Github", destination: URL(string: "https://github.com/hubabuba100/colimastal")!)
                    .font(.caption.weight(.medium))
                Text("Copyright © 2026 Huba Gergely Nagy")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(24)
        .frame(width: 340)
    }

    private var appIconImage: Image {
        if let url = Bundle.main.url(forResource: "AppLogo", withExtension: "png"),
           let nsImage = NSImage(contentsOf: url) {
            return Image(nsImage: nsImage)
        }
        return Image(nsImage: NSApp.applicationIconImage)
    }
}
