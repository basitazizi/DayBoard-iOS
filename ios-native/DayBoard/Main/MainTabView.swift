import SwiftUI

/// The app's frame: four tabs like the web/Android app (Today, Calendar, Tasks, More) in Apple's
/// Liquid Glass tab bar, with a separate round + button beside them for "Add anything".
/// The person's look (accent, font, text size, density, background) is applied here for every screen.
struct MainTabView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var router = Router()

    var body: some View {
        @Bindable var router = router
        // The + sits apart from the tabs, on the right of the tab bar. Picking it opens Add anything
        // instead of switching tabs.
        let selection = Binding<Router.AppTab> {
            router.tab
        } set: { tab in
            if tab == .add {
                Haptics.tap()
                router.showAdd = true
            } else {
                router.tab = tab
            }
        }
        TabView(selection: selection) {
            Tab("Today", systemImage: "house", value: Router.AppTab.today) {
                TodayView()
            }
            Tab("Calendar", systemImage: "calendar", value: Router.AppTab.calendar) {
                CalendarView()
            }
            Tab("Tasks", systemImage: "checkmark.square", value: Router.AppTab.tasks) {
                TasksView()
            }
            Tab("More", systemImage: "square.grid.2x2", value: Router.AppTab.more) {
                MoreView()
            }
            Tab("Add anything", systemImage: "plus", value: Router.AppTab.add, role: .search) {
                Color.clear
            }
        }
        .tint(store.palette.accent)
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: router.tab) { Haptics.select() }
        .overlay { UndoBar() }
        .overlay { ConfettiOverlay() }
        .task(id: auth.userID) {
            await store.load(userID: auth.userID)
            await store.applyPendingSetup(auth: auth)
        }
        .task { await PhoneCalendars.shared.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await PhoneCalendars.shared.refresh() } }
            if phase == .active, store.phase != .loading, store.phase != .idle {
                Task {
                    await store.load(userID: auth.userID)
                    await store.applyPendingSetup(auth: auth)
                }
            }
            if phase == .background { store.commitPendingRemoval() }
        }
        .sheet(isPresented: $router.showAdd) {
            QuickAddSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .modifier(LookAndFeel())
        }
        .environment(router)
        .modifier(LiveActivitySync())
        .modifier(LookAndFeel())
    }
}

/// Applies the person's DayBoard look: accent colour, density, font style and text size.
struct LookAndFeel: ViewModifier {
    @Environment(DataStore.self) private var store

    func body(content: Content) -> some View {
        content
            .environment(\.palette, store.palette)
            .environment(\.density, Density(compact: store.compact))
            .fontDesign(fontDesign)
            .modifier(TextSize(size: store.textSize))
    }

    private var fontDesign: Font.Design {
        switch store.font {
        case "friendly": .rounded
        case "classic": .serif
        case "mono": .monospaced
        default: .default
        }
    }
}

private struct TextSize: ViewModifier {
    let size: String
    func body(content: Content) -> some View {
        switch size {
        case "small": content.dynamicTypeSize(.medium)
        case "large": content.dynamicTypeSize(.xLarge)
        case "xlarge": content.dynamicTypeSize(.xxLarge)
        default: content
        }
    }
}
