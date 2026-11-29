import SwiftUI

/// Use AppKit's own screen-aware frame restoration and split-divider autosave.
struct WindowPreferences: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> Observer { Observer(name: name) }
    func updateNSView(_ view: Observer, context: Context) { view.install() }

    final class Observer: NSView {
        let name: String
        init(name: String) {
            self.name = name
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }
        func install() {
            guard let window else { return }
            DispatchQueue.main.async { [weak window, name] in
                guard let window else { return }
                if window.frameAutosaveName != name {
                    _ = window.setFrameUsingName(name)
                    window.setFrameAutosaveName(name)
                }
                func findSplit(_ view: NSView) -> NSSplitView? {
                    if let split = view as? NSSplitView, split.isVertical { return split }
                    return view.subviews.lazy.compactMap(findSplit).first
                }
                if let root = window.contentView, let split = findSplit(root), split.autosaveName != name + ".columns" {
                    split.autosaveName = name + ".columns"
                }
            }
        }
    }
}
