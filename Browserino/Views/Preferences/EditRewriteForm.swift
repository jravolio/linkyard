import SwiftUI

struct RewriteForm: View {
    var rewrite: Rewrite?

    var onCancel: () -> Void
    var onSave: (Rewrite) -> Void
    var onDelete: (() -> Void)? = nil

    @State private var pattern = ""
    @State private var replacement = ""
    @State private var testLink = "https://app.slack.com/client/T123/C456"

    private var draft: Rewrite {
        Rewrite(pattern: pattern, replacement: replacement)
    }

    private var patternIsValid: Bool {
        draft.regex != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Pattern") {
                        TextField("Pattern", text: $pattern, prompt: Text("A regular expression"))
                            .labelsHidden()
                            .font(.body.monospaced())
                            .multilineTextAlignment(.trailing)
                    }

                    if !pattern.isEmpty && !patternIsValid {
                        Text("This isn't a valid regular expression.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    LabeledContent("Replacement") {
                        TextField("Replacement", text: $replacement, prompt: Text("Like slack://channel?team=$1&id=$2"))
                            .labelsHidden()
                            .font(.body.monospaced())
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Rewrite links")
                } footer: {
                    Text("The pattern is matched anywhere in the link, ignoring case. In the replacement, $1, $2 and so on stand for the parts of the pattern in parentheses.")
                }

                Section("Try it") {
                    LabeledContent("Try a link") {
                        TextField("Try a link", text: $testLink, prompt: Text("Paste a link"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                    }

                    LabeledContent("Becomes") {
                        result
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            SettingsSheetFooter(
                saveTitle: rewrite == nil ? "Add Rewrite" : "Save",
                canSave: !pattern.isEmpty && patternIsValid,
                deleteTitle: "Delete Rewrite",
                onDelete: onDelete,
                onCancel: onCancel,
                onSave: { onSave(draft) }
            )
        }
        .frame(width: 540, height: 400)
        .onAppear {
            pattern = rewrite?.pattern ?? ""
            replacement = rewrite?.replacement ?? ""
        }
    }

    @ViewBuilder
    private var result: some View {
        if let replaced = draft.replacingMatches(in: testLink) {
            if let url = draft.rewritten(testLink) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(url.absoluteString)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    if !url.isWebLink, let scheme = url.scheme {
                        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
                            Text("Opens in the app for \(scheme) links, without your rules.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("No app on this Mac opens \(scheme) links, so the link goes on unchanged.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            } else {
                Text("\(replaced) isn't a link this rewrite can open, so it's skipped.")
                    .foregroundStyle(.red)
            }
        } else {
            Text("No change")
                .foregroundStyle(.secondary)
        }
    }
}
