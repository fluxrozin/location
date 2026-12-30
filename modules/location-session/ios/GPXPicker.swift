import ExpoModulesCore
import UIKit
import UniformTypeIdentifiers

final class GPXPicker: NSObject, UIDocumentPickerDelegate {
  private var pending: Promise?

  func open(from presenter: UIViewController?, promise: Promise) {
    guard pending == nil, let presenter, presenter.view.window != nil else {
      promise.reject("ERR_PICKER", "ファイル選択を開けません")
      return
    }
    pending = promise
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
    picker.delegate = self
    picker.isModalInPresentation = true
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pending?.resolve([[String: Double]]())
    pending = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let promise = pending else { return }
    pending = nil
    DispatchQueue.global(qos: .userInitiated).async {
      guard let url = urls.first, url.pathExtension.lowercased() == "gpx" else {
        promise.reject("ERR_GPX", "GPXファイルを選択してください")
        return
      }
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 5_000_001) ?? Data()
        guard let points = GPXReader.parse(data) else {
          promise.reject("ERR_GPX", "GPX形式または点数を確認してください")
          return
        }
        promise.resolve(points.map { $0.values })
      } catch {
        promise.reject("ERR_GPX", "ファイルを読み込めません")
      }
    }
  }
}
