import SwiftUI

/// The Help menu: where macOS users look for support, the privacy policy and
/// licence notices. An empty Help menu leaves none of them discoverable.
struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let onboarding: Onboarding
    let whatsNew: WhatsNew

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Welcome to Snippets") {
                MainWindowOpener.activate()
                onboarding.present()
            }
            Button("What's New in Snippets") {
                MainWindowOpener.activate()
                whatsNew.present()
            }
            Divider()
            Link("Snippets Support", destination: AppLinks.support)
            Link("Send Feedback…", destination: AppLinks.feedbackEmail())
            Link("Privacy Policy", destination: AppLinks.privacyPolicy)
            Divider()
            Button("License Agreement") {
                openWindow(id: LicenseAgreementView.windowID)
            }
            Button("Third-Party Notices") {
                openWindow(id: ThirdPartyNoticesView.windowID)
            }
        }
    }
}
