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
  private var hold = false
  private var autoClear = false
  private var note: String
  private var elapsed: Int { Int(started.duration(to: .now).components.seconds) }
  private var title: String { hold ? "Location・位置維持" : "Location・DVT診断" }
  private var ending: String { autoClear ? "終了時に解除" : "手動解除" }
  var onFinish: (() -> Void)?
  var executing: Bool { current != nil }
  var running: Bool { waiting || current != nil }

  init(queue: DispatchQueue, session: Session) {
    self.queue = queue
    self.session = session
    note = session.lastTrial
  }

  func report() -> [String: String] {
    var status = ["trial": note, "trialState": waiting ? "waiting" : current == nil ? "idle" : "running"]
    if running {
      status["trialMode"] = hold ? "hold" : "diagnostic"
      status["trialEnding"] = ending
      if current != nil {
        status["remainingSeconds"] = String(samples.length.remaining(elapsed))
      }
    }
    return status
  }

  func reset() {
    guard !running else { return }
    note = ""
    session.saveTrial("")
  }

  func start(minutes: Int, hold: Bool = false, autoClear: Bool = false) {
    guard !running, session.status["state"] == "active",
          let length = TrialLength(rawValue: minutes) else { return }
    self.hold = hold
    self.autoClear = hold && autoClear
    samples = TrialSamples(length: length)
    defer {
      if !waiting {
        note += "。位置は手動で解除してください"
        session.saveTrial(note)
      }
    }
    guard #available(iOS 26.0, *) else {
      note = "バックグラウンド処理はiOS 26以降で利用できます"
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
      note = "タスクの登録失敗。再署名後のアプリIDとバックグラウンド設定を確認してください"
      return
    }
    let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title,
                                                   subtitle: "\(length.label)・\(ending)")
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
      note = "iOSがタスクを開始できませんでした（\(code)）。再署名後のアプリID・バックグラウンド更新設定を確認してください"
    }
  }

  @available(iOS 26.0, *)
  private func begin(_ task: BGContinuedProcessingTask) {
    timer?.cancel()
    waiting = false
    current = task
    started = .now
    task.progress.totalUnitCount = Int64(samples.length.count + (autoClear ? 1 : 0))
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
    let seconds = elapsed
    let length = samples.length
    if seconds > length.seconds + 10 {
      finish(task, reason: "時間超過・測定に空白あり", success: false)
      return
    }
    let inBackground = session.inBackground
    let reply = session.checkDVT()
    samples.add(elapsed: seconds, background: inBackground, replied: reply == .replied)
    task.progress.completedUnitCount = Int64(min(samples.total, length.count))
    if reply == .closed { stop("DVT切断を検知"); return }
    if seconds >= length.seconds {
      let reason = samples.complete ? (hold ? "維持時間終了" : "測定完了") : "測定に空白または応答不足"
      finish(task, reason: reason, success: samples.complete)
      return
    }
    if reply != .replied { stop("DVT応答未確認"); return }
    task.updateTitle(title, subtitle: "残り \(length.countdown(seconds))・\(ending)")
    note = (hold ? "維持中・" : "測定中・") + samples.summary
    session.saveTrial("前回の終了未確認。位置を確認して解除してください・" + samples.summary)
  }

  @available(iOS 26.0, *)
  private func finish(_ task: BGContinuedProcessingTask, reason: String, success: Bool) {
    guard autoClear else { stop(reason, success: success); return }
    task.updateTitle(title, subtitle: "自動解除中")
    let cleared = session.clearAtDeadline()
    if cleared { task.progress.completedUnitCount = task.progress.totalUnitCount }
    stop(reason + (cleared ? "・自動解除応答あり" : "・自動解除未確認"), success: success && cleared)
  }

  func stop(_ reason: String = "手動停止", success: Bool = false) {
    guard running else { return }
    onFinish?()
    timer?.cancel()
    timer = nil
    if waiting {
      waiting = false
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
      note = reason + "。位置を確認して解除してください"
      session.saveTrial(note)
      return
    }
    let task = current
    current = nil
    task?.expirationHandler = nil
    task?.setTaskCompleted(success: success)
    note = reason + "・" + samples.summary
    if session.status["clearedAt"] == nil && !reason.hasPrefix("解除のため") {
      note += "。位置を確認して手動で解除してください"
    }
    session.saveTrial(note)
  }
}
