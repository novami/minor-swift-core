import AppKit

/// Sizes of lists and tables shared by the Minor apps, so the same kind of panel looks the same everywhere.
public enum MinorMetrics {
    public struct List: Sendable, Equatable {
        public let fontSize: CGFloat
        public let rowHeight: CGFloat
        /// Space between rows.
        public let rowSpacing: CGFloat
        /// Whether the text is monospaced.
        public let monospaced: Bool

        public var font: NSFont {
            monospaced ? .monospacedSystemFont(ofSize: fontSize, weight: .regular) : .systemFont(ofSize: fontSize)
        }

        public var boldFont: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }

        /// Applies the row height and spacing to a table or outline.
        @MainActor
        public func apply(to table: NSTableView) {
            table.rowSizeStyle = .custom
            table.rowHeight = rowHeight
            table.intercellSpacing = NSSize(width: table.intercellSpacing.width, height: rowSpacing)
        }
    }

    /// Files and folders of a project.
    public static let fileTree = List(fontSize: 12, rowHeight: 18, rowSpacing: 0, monospaced: false)
    /// Tables, columns, indexes and other objects of a database, symbols and servers.
    public static let objectTree = List(fontSize: 11, rowHeight: 20, rowSpacing: 0, monospaced: false)
    /// Rows of a result, a log or a response.
    public static let dataGrid = List(fontSize: 12, rowHeight: 20, rowSpacing: 0, monospaced: true)
}

/// Lines and result symbols shared by the Minor apps.
public enum MinorStyle {
    /// Dividers between panels, easier to see than the system's faint line.
    public static let divider = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.28) : NSColor(white: 0, alpha: 0.3)
    }

    /// Lines between the cells of a grid.
    public static let gridLine = NSColor.separatorColor

    /// A green check for a success and a red cross for a failure.
    @MainActor
    public static func resultIcon(ok: Bool) -> (image: NSImage?, tint: NSColor) {
        let symbol = ok ? "checkmark.circle.fill" : "xmark.circle.fill"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        return (image, ok ? .systemGreen : .systemRed)
    }
}
