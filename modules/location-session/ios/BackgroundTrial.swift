import Foundation
import BackgroundTasks

// All callbacks, probes and explicit stop commands use the session's serial queue.
final class BackgroundTrial {
  private let queue: DispatchQueue
  private let session: Session
  private let identifier = (Bundle.main.bundleIdentifier ?? "") + ".dvtTrial"
  private var registered = false
  private var waiting = false
  private var current: BGTask?
  private var timer: DispatchSourceTimer?
  private var samples = TrialSamples()
  private var started = ContinuousClock.now
  private var note: String
  var running: Bool { waiting || current != nil }

  init(queue: DispatchQueue, session: Session) {
    self.queue = queue
    self.session = session
    note = session.lastTrial
  }

  func report() -> [String: String] {
    ["trial": note, "trialState": waiting ? "waiting" : current == nil ? "idle" : "running"]
  }

  func reset() {
    guard !running else { return }
    note = ""
    session.saveTrial("")
  }

  func start(minutes: Int) {
    guard !running, session.status["state"] == "active",
          let length = TrialLength(rawValue: minutes) else { return }
    samples = TrialSamples(length: length)
    guard #available(iOS 26.0, *) else {
      note = "バックグラウンド診断はiOS 26以降で利用できます"
      return
    }
    let scheduler = BGTaskScheduler.shared
    if !registered {
      registered = scheduler.register(forTaskWithIdentifier: identifier, using: queue) { [weak self] job in
        guard let self, self.waiting, let task = job as? BGContinuedProcessingTask else {
          job.setTaskCompleted(success: false)
          return
        }
        self.begin(task)
      }
    }
    guard registered else {
      note = "診断の登録失敗。再署名後のアプリIDとバックグラウンド設定を確認してください"
      return
    }
    let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: "Location・DVT診断",
                                                   subtitle: "\(minutes)分間の接続確認")
    request.strategy = .fail
    do {
      waiting = true
      note = "iOSの開始待ちです。開始までこの画面を開いてください"
      try scheduler.submit(request)
      let timeout = DispatchSource.makeTimerSource(queue: queue)
      timeout.schedule(deadline: .now() + 15)
      timeout.setEventHandler { [weak self] in
        self?.stop("開始待ちが時間切れになりました")
      }
      timer = timeout
      timeout.resume()
    } catch {
      waiting = false
      let code = (error as NSError).code
      note = "iOSが診断を開始できませんでした（\(code)）。再署名後のアプリID・バックグラウンド更新設定を確認してください"
    }
  }

  @available(iOS 26.0, *)
  private func begin(_ task: BGContinuedProcessingTask) {
    timer?.cancel()
    waiting = false
    current = task
    started = .now
    task.progress.totalUnitCount = Int64(samples.length.count)
    task.expirationHandler = { [weak self, weak task] in
      guard let self else { return }
      self.queue.async { [weak self, weak task] in
        guard let self, let task, self.current === task else { return }
        self.stop("iOSによる終了またはキャンセル")
      }
    }
    let clock = DispatchSource.makeTimerSource(queue: queue)
    clock.schedule(deadline: .now(), repeating: .seconds(15))
    clock.setEventHandler { [weak self, weak task] in
      guard let self, let task, self.current === task else { return }
      self.sample(task)
    }
    timer = clock
    clock.resume()
  }

  @available(iOS 26.0, *)
  private func sample(_ task: BGContinuedProcessingTask) {
    guard session.status["state"] == "active" else { stop("設定セッション終了"); return }
    let elapsed = Int(started.duration(to: .now).components.seconds)
    if elapsed > samples.length.seconds + 10 { stop("時間超過・測定に空白あり"); return }
    let inBackground = session.inBackground
    let reply = session.checkDVT()
    samples.add(elapsed: elapsed, background: inBackground, replied: reply == .replied)
    task.progress.completedUnitCount = Int64(samples.total)
    if reply == .closed { stop("DVT切断を検知"); return }
    if reply != .replied { stop("DVT応答未確認"); return }
    if samples.total >= samples.length.count || elapsed >= samples.length.seconds {
      stop(samples.complete ? "測定完了" : "測定に空白あり", success: samples.complete)
      return
    }
    note = "測定中・" + samples.summary
    session.saveTrial("前回の測定は終了未確認・" + samples.summary)
  }

  func stop(_ reason: String = "手動停止", success: Bool = false) {
    guard running else { return }
    timer?.cancel()
    timer = nil
    if waiting {
      waiting = false
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
      note = reason
      return
    }
    let task = current
    current = nil
    task?.expirationHandler = nil
    task?.setTaskCompleted(success: success)
    note = reason + "・" + samples.summary
    session.saveTrial(note)
  }
}
