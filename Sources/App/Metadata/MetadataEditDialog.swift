import AppKit

/// Image > Edit Metadata: author, copyright, description, keywords, comment, date taken, date shift, GPS.
/// Fields start with the first file's values; only fields the user changes are written.
public final class MetadataEditDialog {
    let initial: MetadataSnapshot
    public internal(set) var values: MetadataSnapshot
    public internal(set) var shiftHours = 0.0
    public internal(set) var latitude = ""
    public internal(set) var longitude = ""
    public internal(set) var removeGPS = false
    public internal(set) var removeAll = false
    public let form: FormDialog

    public init(urls: [URL], apply: @escaping (MetadataEdit) -> Void) {
        let snapshot = MetadataSnapshot(properties: urls.first.flatMap { try? ImageDecoder.info(for: $0).properties } ?? [:])
        initial = snapshot
        values = snapshot
        var this: MetadataEditDialog?
        func field(_ value: String, _ set: @escaping (inout MetadataSnapshot, String) -> Void) -> NSTextField {
            FileSearchDialog.text { text in this.map { set(&$0.values, text) } }.withValue(value)
        }
        let title = urls.count == 1 ? "Edit metadata of “\(urls[0].lastPathComponent)”" : "Edit metadata of \(urls.count) files"
        form = FormDialog(title: title, rows: [
            ("Author:", field(snapshot.artist) { $0.artist = $1 }), ("Copyright:", field(snapshot.copyright) { $0.copyright = $1 }),
            ("Description:", field(snapshot.description) { $0.description = $1 }), ("Keywords:", field(snapshot.keywords) { $0.keywords = $1 }),
            ("Comment:", field(snapshot.comment) { $0.comment = $1 }), ("Date taken:", field(snapshot.dateTaken) { $0.dateTaken = $1 }),
            ("Shift all dates (hours):", Controls.number(0) { this?.shiftHours = $0 }),
            ("GPS latitude:", FileSearchDialog.text { this?.latitude = $0 }), ("GPS longitude:", FileSearchDialog.text { this?.longitude = $0 }),
            ("", Controls.checkbox("Remove GPS location", on: false) { this?.removeGPS = $0 }),
            ("", Controls.checkbox("Remove ALL metadata (EXIF, IPTC, XMP)", on: false) { this?.removeAll = $0 })
        ], okTitle: "Write")
        this = self
        form.onOK = { this.map { apply($0.edit) } }
    }

    /// The changes to write.
    public var edit: MetadataEdit {
        var edit = MetadataEdit()
        edit.artist = changed(\.artist)
        edit.copyright = changed(\.copyright)
        edit.description = changed(\.description)
        edit.comment = changed(\.comment)
        edit.keywords = changed(\.keywords).map(MetadataEditDialog.keywordList)
        edit.dateTaken = changed(\.dateTaken).flatMap(ExifTags.date)
        edit.shiftSeconds = shiftHours == 0 ? nil : shiftHours * 3600
        edit.gps = gps
        edit.removeGPS = removeGPS
        edit.removeAll = removeAll
        return edit
    }

    func changed(_ field: KeyPath<MetadataSnapshot, String>) -> String? {
        values[keyPath: field] == initial[keyPath: field] ? nil : values[keyPath: field]
    }

    var gps: GPSCoordinate? {
        guard let lat = Double(latitude), let lon = Double(longitude), abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return GPSCoordinate(latitude: lat, longitude: lon)
    }

    static func keywordList(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Runs the metadata editor for files and writes the result after confirmation.
public enum MetadataEditing {
    public static func confirmText(_ urls: [URL], _ edit: MetadataEdit) -> String {
        let what = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) files"
        return edit.removeAll ? "Remove all metadata from \(what)?" : "Write the new metadata to \(what)?"
    }

    /// Writes `edit` to `urls` (after confirmation) and reports failures. Returns whether anything was written.
    @discardableResult
    public static func write(_ edit: MetadataEdit, to urls: [URL], window: NSWindow?) -> Bool {
        guard !edit.isEmpty, !urls.isEmpty else { return false }
        guard Dialogs.confirm(confirmText(urls, edit), info: "The files are changed in place. Pixels are not re-compressed.", ok: "Write") else { return false }
        let errors = MetadataWriter.apply(edit, to: urls)
        if !errors.isEmpty { Dialogs.showError(MetadataReport(lines: errors), in: window) }
        return errors.count < urls.count
    }
}

struct MetadataReport: Error, LocalizedError {
    let lines: [String]
    var errorDescription: String? { lines.joined(separator: "\n") }
}

extension ViewerWindowController {
    @objc func editMetadata(_ sender: Any?) {
        guard let url = navigator.current, confirmDiscardChanges() else { return }
        let dialog = MetadataEditDialog(urls: [url]) { [weak self] edit in
            self?.metadataEdited(edit, url: url)
        }
        activeDialog = dialog
        dialog.form.present(in: window)
    }

    func metadataEdited(_ edit: MetadataEdit, url: URL) {
        guard MetadataEditing.write(edit, to: [url], window: window) else { return }
        loader.invalidate(url)
        showCurrent()
    }
}

extension ThumbnailBrowserWindowController {
    @objc func editMetadata(_ sender: Any?) {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        let dialog = MetadataEditDialog(urls: urls) { [weak self] edit in
            guard MetadataEditing.write(edit, to: urls, window: self?.window) else { return }
            self?.refresh()
        }
        activeDialog = dialog
        dialog.form.present(in: window)
    }
}
