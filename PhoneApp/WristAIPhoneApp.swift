import SwiftUI

@main
struct WristAIPhoneApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                PhoneDocumentView()
            }
            .tint(.mint)
        }
    }
}
