import SwiftUI

/// How to get a watch or a scale into Apple Health, and what Health holds so far.
/// Google's menu names stay in English: they were read on an iPhone set to English.
struct RecapGuide: View {
    let year: Int
    let language: AppLanguage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var sources: [RecapHealth.Source] = []

    private func t(_ key: String) -> String { RecapText.t(key, language, ["year": String(year)]) }

    var body: some View {
        NavigationStack {
            List {
                if !sources.isEmpty {
                    Section {
                        ForEach(sources) { source in
                            LabeledContent(source.name) {
                                Text((source.first..<max(source.last, source.first.addingTimeInterval(1))).formatted(days))
                            }
                        }
                    } header: { Text(t("ui.sources")) } footer: { Text(t("ui.sourcesNote")) }
                }
                Section {
                    ForEach(1..<6) { step in
                        Label { Text(t("ui.google\(step)")) } icon: { Image(systemName: "\(step).circle.fill") }
                    }
                } header: { Text(verbatim: "Google Health (Fitbit)") } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(["ui.google30", "ui.googleCheck", "ui.googlePrivacy"], id: \.self) { Text(t($0)) }
                    }
                }
                Section(t("ui.otherTitle")) { Text(t("ui.otherNote")) }
            }
            .navigationTitle(t("ui.guide"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("ui.done")) { dismiss() }.accessibilityIdentifier("recap.guide.done")
                }
            }
        }
        .environment(\.layoutDirection, RecapText.isRightToLeft(language) ? .rightToLeft : .leftToRight)
        // Read again on return: the other app may have sent more days meanwhile.
        .task(id: scenePhase) { if scenePhase == .active { sources = await RecapHealth().sources(year) } }
    }

    private var days: Date.IntervalFormatStyle {
        Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: RecapText.locale(language), calendar: RecapCalendar.make())
    }
}
