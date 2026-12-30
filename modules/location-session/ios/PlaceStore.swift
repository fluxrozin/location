import Foundation

// Keep place data out of the USB file-sharing directory and device backups.
struct PlaceStore {
  private let directory: URL
  private let file: URL
  private let limit: Int

  init(routes: Bool = false, root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
    let folder = root.appendingPathComponent("SavedPlaces", isDirectory: true)
    directory = folder
    file = folder.appendingPathComponent(routes ? "routes.json" : "places.json")
    limit = routes ? 12 * 1024 * 1024 : 512 * 1024
  }

  func read() -> String? {
    do { return try String(contentsOf: file, encoding: .utf8) }
    catch let error as CocoaError where error.code == .fileReadNoSuchFile { return "" }
    catch { return nil }
  }

  func write(_ value: String) -> Bool {
    let data = Data(value.utf8)
    guard data.count <= limit else { return false }
    do {
      var folder = directory
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var options = URLResourceValues()
      options.isExcludedFromBackup = true
      try folder.setResourceValues(options)
      try data.write(to: file, options: [.atomic, .completeFileProtection])
      return true
    } catch { return false }
  }
}
