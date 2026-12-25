import AppKit
import SwiftUI

struct AboutPrivacyView: View {
    let version: String
    let storagePath: String
    let savedCount: Int
    let onRevealStorage: () -> Void
    let onClose: () -> Void

    @State private var copiedEmail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("OfflineCopy")
                        .font(.title2.weight(.semibold))
                    Text("Version \(version) · Free & 100% Offline for Mac")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Privacy & Low-Permission Promise")
                    .font(.headline)
                promiseRow("lock.shield", "Zero network connections", "Everything stays on your Mac. No accounts, no cloud, and no telemetry.")
                promiseRow("hand.raised", "Zero Accessibility access", "Never simulates keystrokes. Press Return to copy, then press ⌘V to paste.")
                promiseRow("keyboard", "Zero Input Monitoring", "Global shortcuts register only the two hotkeys you choose.")
                promiseRow("key.slash", "Password-manager shield", "Concealed and temporary items from password managers are skipped.")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Local Storage (\(savedCount) saved)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Reveal in Finder") { onRevealStorage() }
                        .controlSize(.small)
                }
                Text(storagePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Built by")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Offline Mac Tools") { open("https://offlinemactools.com") }
                        .buttonStyle(.link)
                        .font(.caption.weight(.medium))
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(copiedEmail ? "Copied hello@offlinemactools.com" : "hello@offlinemactools.com") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("hello@offlinemactools.com", forType: .string)
                        copiedEmail = true
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                HStack(spacing: 12) {
                    Text("More offline Mac apps:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("OfflinePhotos") { open("https://offlinephotos.app") }
                        .buttonStyle(.link)
                        .font(.caption)
                    Button("OfflineStatements") { open("https://offlinestatements.app") }
                        .buttonStyle(.link)
                        .font(.caption)
                    Button("MailCage") { open("https://offlinemactools.com/mailcage/") }
                        .buttonStyle(.link)
                        .font(.caption)
                    Spacer()
                    Button("Done") { onClose() }
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.small)
                }
            }
        }
        .padding(18)
        .frame(width: 500)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func promiseRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
