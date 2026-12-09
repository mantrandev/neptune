import AppKit
import ServiceManagement

enum WindowBackground: String, CaseIterable, Identifiable {
    case wallpaper, transparent, solid, trim

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wallpaper: return "Wallpaper"
        case .transparent: return "Transparent"
        case .solid: return "Solid Color"
        case .trim: return "Trim shadow"
        }
    }
}

enum AreaSelectorMode: String {
    case advanced, legacy
}

enum AfterAreaCrop: String {
    case thumbnail, editor
}

enum ImageFormat: String {
    case png, jpeg

    var fileExtension: String { self == .png ? "png" : "jpg" }
    var typeIdentifier: String { self == .png ? "public.png" : "public.jpeg" }
}

enum Keys {
    static let windowBackground = "windowBackground"
    static let solidColor = "solidColor"
    static let scrollMaxHeight = "scrollMaxHeight"
    static let scrollSpeed = "scrollSpeed"
    static let areaSelector = "areaSelector"
    static let showLens = "showLens"
    static let afterShow = "afterShow"
    static let afterCopy = "afterCopy"
    static let afterSave = "afterSave"
    static let afterAreaCrop = "afterAreaCrop"
    static let thumbnailHide = "thumbnailHide"
    static let saveFolder = "saveFolder"
    static let saveFormat = "saveFormat"
    static let filePrefix = "filePrefix"
    static let downscaleRetina = "downscaleRetina"
    static let ocrKeepLineBreaks = "ocrKeepLineBreaks"
    static let showToasts = "showToasts"
    static let lastArea = "lastArea"
}

enum Prefs {
    private static let store = UserDefaults.standard

    static var defaultSaveFolder: String {
        let base = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.path
    }

    static func register() {
        store.register(defaults: [
            Keys.windowBackground: WindowBackground.transparent.rawValue,
            Keys.solidColor: "#3A4254",
            Keys.scrollMaxHeight: 20000,
            Keys.scrollSpeed: 0.66,
            Keys.areaSelector: AreaSelectorMode.advanced.rawValue,
            Keys.showLens: false,
            Keys.afterShow: true,
            Keys.afterCopy: false,
            Keys.afterSave: false,
            Keys.afterAreaCrop: AfterAreaCrop.editor.rawValue,
            Keys.thumbnailHide: "manual",
            Keys.saveFolder: defaultSaveFolder,
            Keys.saveFormat: ImageFormat.png.rawValue,
            Keys.filePrefix: "NEP",
            Keys.downscaleRetina: false,
            Keys.ocrKeepLineBreaks: true,
            Keys.showToasts: true
        ])
    }

    static var windowBackground: WindowBackground {
        WindowBackground(rawValue: store.string(forKey: Keys.windowBackground) ?? "") ?? .transparent
    }

    static var solidColor: NSColor {
        NSColor(hex: store.string(forKey: Keys.solidColor) ?? "") ?? .darkGray
    }

    static var scrollMaxHeight: Int {
        min(200_000, max(1000, store.integer(forKey: Keys.scrollMaxHeight)))
    }

    static var scrollSpeed: Double {
        min(1, max(0, store.double(forKey: Keys.scrollSpeed)))
    }

    static var areaSelector: AreaSelectorMode {
        AreaSelectorMode(rawValue: store.string(forKey: Keys.areaSelector) ?? "") ?? .advanced
    }

    static var showLens: Bool { store.bool(forKey: Keys.showLens) }
    static var afterShow: Bool { store.bool(forKey: Keys.afterShow) }
    static var afterCopy: Bool { store.bool(forKey: Keys.afterCopy) }
    static var afterSave: Bool { store.bool(forKey: Keys.afterSave) }

    static var afterAreaCrop: AfterAreaCrop {
        AfterAreaCrop(rawValue: store.string(forKey: Keys.afterAreaCrop) ?? "") ?? .editor
    }

    static var thumbnailHideDelay: TimeInterval? {
        Double(store.string(forKey: Keys.thumbnailHide) ?? "")
    }

    static var saveFolder: URL {
        let path = store.string(forKey: Keys.saveFolder) ?? ""
        return URL(fileURLWithPath: path.isEmpty ? defaultSaveFolder : path)
    }

    static var saveFormat: ImageFormat {
        ImageFormat(rawValue: store.string(forKey: Keys.saveFormat) ?? "") ?? .png
    }

    static var filePrefix: String {
        let value = store.string(forKey: Keys.filePrefix) ?? ""
        return value.isEmpty ? "NEP" : value
    }

    static var downscaleRetina: Bool { store.bool(forKey: Keys.downscaleRetina) }
    static var ocrKeepLineBreaks: Bool { store.bool(forKey: Keys.ocrKeepLineBreaks) }
    static var showToasts: Bool { store.bool(forKey: Keys.showToasts) }

    static var lastArea: CGRect? {
        get {
            guard let text = store.string(forKey: Keys.lastArea) else { return nil }
            let rect = NSRectFromString(text)
            return rect.width > 0 && rect.height > 0 ? rect : nil
        }
        set {
            if let newValue {
                store.set(NSStringFromRect(newValue), forKey: Keys.lastArea)
            } else {
                store.removeObject(forKey: Keys.lastArea)
            }
        }
    }
}

enum LoginItem {
    static var enabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ on: Bool) -> Bool {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            return false
        }
    }
}
