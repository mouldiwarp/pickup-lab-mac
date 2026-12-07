import AppKit
import SwiftUI

/// A plain AppKit pop-up button for table cells. It draws exactly like SwiftUI's default `Picker`
/// (which is an `NSPopUpButton` underneath), but builds its menu directly instead of through SwiftUI's
/// menu machinery, and only rebuilds it when the items change. Bulk Edit shows a dozen of these per row,
/// and SwiftUI's Pickers made opening it take about a second.
struct FastPopUp: NSViewRepresentable {
    struct Item: Equatable {
        var title: String
        var tag: String
    }

    var items: [Item]
    @Binding var selection: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: false)
        b.target = context.coordinator
        b.action = #selector(Coordinator.picked(_:))
        b.setContentHuggingPriority(.defaultLow, for: .horizontal)
        b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return b
    }

    func updateNSView(_ b: NSPopUpButton, context: Context) {
        let c = context.coordinator
        c.selection = $selection
        if c.items != items {
            c.items = items
            b.removeAllItems()
            // Add items one by one: addItems(withTitles:) drops duplicate titles.
            for item in items {
                let mi = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                b.menu?.addItem(mi)
            }
        }
        let i = items.firstIndex { $0.tag == selection } ?? -1
        if b.indexOfSelectedItem != i { b.selectItem(at: i) }
        b.isEnabled = context.environment.isEnabled
        b.controlSize = context.environment.controlSize.appKit
    }

    @MainActor final class Coordinator: NSObject {
        var items: [Item] = []
        var selection: Binding<String>?

        @objc func picked(_ sender: NSPopUpButton) {
            let i = sender.indexOfSelectedItem
            guard items.indices.contains(i) else { return }
            selection?.wrappedValue = items[i].tag
        }
    }
}

private extension ControlSize {
    var appKit: NSControl.ControlSize {
        switch self {
        case .mini: .mini
        case .small: .small
        case .large: .large
        default: .regular
        }
    }
}
