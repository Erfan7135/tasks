import SwiftUI
import TaskCore

@main
struct TasksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let model = delegate.model
        Window("Tasks", id: "main") {
            ContentView(model: model).frame(minWidth: 820, minHeight: 480)
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Task") { model.compose(in: model.selected?.project ?? model.composeProject) }.keyboardShortcut("n")
                Button("New Project…") { model.projectForm = Project(name: "") }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Choose Tasks Folder…") { model.chooseRoot() }
                Button("Edit Task Template") { NSWorkspace.shared.open(model.store.template) }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }.keyboardShortcut("s").disabled(model.document?.isDirty != true)
                Button("Commit Changes…") { model.closedSections.remove(PanelSection.changes.rawValue); model.focusCommit = true }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(model.selected == nil)
            }
            CommandGroup(after: .pasteboard) {
                Button("Copy Agent Prompt") { if let t = model.selected { model.copyPrompt(t) } }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(model.selected == nil)
                Button("Copy Task Name") { if let t = model.selected { copyText(t.name) } }.keyboardShortcut("c", modifiers: [.command, .option]).disabled(model.selected == nil)
                Divider()
                Button("Search Tasks") { model.focusSearch = true }.keyboardShortcut("k")
                Button("Find in File…") {
                    let item = NSMenuItem(); item.tag = NSTextFinder.Action.showFindInterface.rawValue
                    NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
                }.keyboardShortcut("f")
            }
            CommandGroup(before: .sidebar) {
                Toggle("Markdown Preview", isOn: Binding(get: { model.preview }, set: { model.preview = $0 })).keyboardShortcut("v", modifiers: [.command, .shift])
                Divider()
            }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    func applicationDidFinishLaunching(_ n: Notification) { NSWindow.allowsAutomaticWindowTabbing = false }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply { model.confirmLeave() ? .terminateNow : .terminateCancel }
}

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 230, ideal: 290, max: 420)
        } detail: {
            if let task = model.selected { TaskDetail(model: model, task: task) }
            else { StartPage(model: model) }
        }
        .overlay(alignment: .bottom) {
            if let notice = model.notice {
                Label(notice, systemImage: "checkmark.circle.fill").font(.callout)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.15), radius: 10, y: 3)
                    .padding(.bottom, 20)
            }
        }
        .navigationTitle(model.selected?.id ?? "")
        .sheet(item: $model.projectForm) { ProjectForm(model: model, project: $0) }
        .alert("Something went wrong", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
}
