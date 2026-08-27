import ReconComposition
import SwiftUI

/// Точка входа приложения.
///
/// Здесь нет ни одной зависимости от домена, парсера или экранов напрямую —
/// всё, что нужно, собирает `AppComposition`.
@main
struct ReconApp: App {
    @State private var composition = AppComposition()

    var body: some Scene {
        WindowGroup {
            composition.rootView()
        }
    }
}
