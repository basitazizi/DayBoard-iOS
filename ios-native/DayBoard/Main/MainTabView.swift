import SwiftUI

/// The app's frame: four tabs like the web/Android app (Today, Calendar, Tasks, More) in Apple's
/// Liquid Glass tab bar, with the + "Add anything" bar sitting just above it.
/// The person's look (accent, font, text size, density, background) is applied here for every screen.
struct MainTabView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var router = Router()

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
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
        }
        .tint(store.palette.accent)
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(AddAccessory(enabled: !(router.tab == .more && router.morePath.last.map { [.assistant, .settings].contains($0) } == true)) {
            Button {
                Haptics.tap()
                router.showAdd = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .fontWeight(.bold)
                        .rotationEffect(.degrees(router.showAdd ? 135 : 0))
                        .scaleEffect(router.showAdd ? 1.2 : 1)
                    Text("Add anything")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .animation(.spring(response: 0.45, dampingFraction: 0.6), value: router.showAdd)
            }
            .tint(.primary)
        })
        .onChange(of: router.tab) { Haptics.select() }
        .overlay { UndoBar() }
        .overlay { ConfettiOverlay() }
        .task(id: auth.userID) { await store.load(userID: auth.userID) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, store.phase == .ready { Task { await store.load(userID: auth.userID) } }
            if phase == .background { store.commitPendingRemoval() }
        }
        .sheet(isPresented: $router.showAdd) {
            QuickAddSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .modifier(LookAndFeel())
        }
        .environment(router)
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

/// The "Add anything" bar above the tab bar. Hidden in the chat and Settings (from iOS 26.1).
private struct AddAccessory<Bar: View>: ViewModifier {
    let enabled: Bool
    @ViewBuilder var bar: Bar

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: enabled) { bar }
        } else {
            content.tabViewBottomAccessory { bar }
        }
    }
}
