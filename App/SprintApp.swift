import SwiftData
import SwiftUI

@main
struct SprintApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(
                for: Schema(versionedSchema: SchemaV1.self),
                migrationPlan: SprintMigrationPlan.self,
                configurations: [ModelConfiguration()]
            )
        } catch {
            // Everything is stored on the device. If the store cannot open
            // there is nothing useful the app can do.
            fatalError("Could not open the on-device store: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            Tab("Athletes", systemImage: "person.2") {
                NavigationStack {
                    AthleteListView()
                }
            }
            Tab("Runs", systemImage: "stopwatch") {
                NavigationStack {
                    RunListView()
                }
            }
            Tab("New Test", systemImage: "camera") {
                NavigationStack {
                    NewTestView()
                }
            }
            Tab("Settings", systemImage: "gearshape") {
                NavigationStack {
                    SettingsView()
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
    }
}
