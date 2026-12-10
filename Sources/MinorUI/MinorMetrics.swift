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

        /// For code in a row of an otherwise proportional list.
        public var codeFont: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }

        /// Applies the row height, the spacing and, in an outline, the indentation. The font of a
        /// cell is up to the caller.
        @MainActor
        public func apply(to table: NSTableView) {
            table.rowSizeStyle = .custom
            table.rowHeight = rowHeight
            table.intercellSpacing = NSSize(width: table.intercellSpacing.width, height: rowSpacing)
            (table as? NSOutlineView)?.indentationPerLevel = MinorMetrics.indentation
        }
    }

    /// Rows of one line: files, database objects, symbols, changes, search results.
    public static let list = List(fontSize: 12, rowHeight: 20, rowSpacing: 0, monospaced: false)
    /// Rows with a title and a line of detail below it, in `detailFont`.
    public static let twoLineList = List(fontSize: 12, rowHeight: 40, rowSpacing: 0, monospaced: false)
    /// Rows of a result, a log or a response.
    public static let dataGrid = List(fontSize: 12, rowHeight: 20, rowSpacing: 0, monospaced: true)

    /// The second line of a row and other secondary text.
    public static var detailFont: NSFont { .systemFont(ofSize: 11) }
    /// Indentation of one level of a tree.
    public static let indentation: CGFloat = 14
    /// Width and height of the icon of a row.
    public static let iconSize: CGFloat = 16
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
