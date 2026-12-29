// ShellCore — the SF Symbol a leaf shows when its slot id alone says too little (docs/19 §9's verbs share four ids): snap with
// its direction, screenshot, workspace, back, link, file and folder. Display only. The selftest asks macOS for every name.

extension MenuAction {
    /// nil: the slot id's own symbol (InkRing.symbol), or an app's icon. "": none.
    public var symbol: String? {
        switch self {
        case .snapWindow(let to): return SnapPlace(rawValue: to)?.symbol
        case .openSet: return "rectangle.3.group"
        case .screenshotArea: return "camera.viewfinder"
        case .back(let k):
            switch k {
            case .backToApp: return "arrow.uturn.backward"
            case .unhideLast: return "eye"
            case .reopenLastQuit: return "arrow.counterclockwise"
            }
        case .shelf: return "tray.full"
        case .openURL: return "link"
        case .openFile(let path): return MenuAction.readsAsFolder(path) ? "folder" : "doc"
        case .appCommand: return ""      // its shortcut stands there (SlotFace.key)
        default: return nil
        }
    }

    /// shortcut: told by the name (no extension), never by asking the disk, which can hang on a lost network volume; a file with no
    /// extension shows a folder. A node's own `icon` corrects it.
    static func readsAsFolder(_ path: String) -> Bool {
        guard let last = path.split(separator: "/").last, let dot = last.lastIndex(of: ".") else { return true }
        return dot == last.startIndex || last.index(after: dot) == last.endIndex      // ".config", "name."
    }
}

extension SnapPlace {
    public var symbol: String {
        switch self {
        case .left: return "rectangle.lefthalf.filled"
        case .right: return "rectangle.righthalf.filled"
        case .top: return "rectangle.tophalf.filled"
        case .bottom: return "rectangle.bottomhalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .maximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .restore: return "arrow.down.right.and.arrow.up.left"
        case .nextDisplay: return "rectangle.righthalf.inset.filled.arrow.right"
        case .previousDisplay: return "rectangle.lefthalf.inset.filled.arrow.left"
        }
    }
}
