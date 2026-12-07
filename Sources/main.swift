import AppKit
import AVFoundation
import ScreenCaptureKit
import OSLog

let pipTitles: Set<String> = {
    let url = Bundle.main.url(forResource: "PiPTitles", withExtension: "txt")
    let strings = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    return Set(strings.components(separatedBy: .newlines).filter { !$0.isEmpty })
        .union(["Picture in Picture", "Picture-in-Picture", "화면 속 화면"])
}()

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    let title: String
    let frame: CGRect
    init?(_ row: [String: Any]) {
        guard let id = row[kCGWindowNumber as String] as? UInt32,
              let pid = row[kCGWindowOwnerPID as String] as? Int32,
              let layer = row[kCGWindowLayer as String] as? Int,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              (row[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
        self.id = id; self.pid = pid; self.layer = layer; self.frame = frame
        title = row[kCGWindowName as String] as? String ?? ""
    }
    var display: NSScreen? {
        NSScreen.screens.max { intersectionArea($0) < intersectionArea($1) }
    }
    private func intersectionArea(_ display: NSScreen) -> CGFloat {
        let part = frame.intersection(display.quartzBounds)
        return part.isNull ? 0 : part.width * part.height
    }
}
extension NSScreen {
    var quartzBounds: CGRect {
        let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber
        return CGDisplayBounds(number.uint32Value)
    }
}

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    let view: VideoView
    private var configuredPixels = CGSize.zero
    private var wantedPixels = CGSize.zero
    private var resizeTask: Task<Void, Never>?
    private(set) var lastOutputAt = ProcessInfo.processInfo.systemUptime
    var receivedFrame: Bool { watchdog.lastFrame != nil }
    private var droppedFrame = false
    var watchdog = CaptureWatchdog()

    init(view: VideoView, hasDisplayedFrame: Bool = false, presentationSize: CGSize? = nil) {
        self.view = view
        self.hasFrame = hasDisplayedFrame
        self.presentationSize = presentationSize
        super.init()
    }
    var stream: SCStream?
    var onFrame: (() -> Void)?
    var onStop: (() -> Void)?
    private(set) var cancelled = false
    var starting = false
    private(set) var hasFrame = false
    private(set) var presentationSize: CGSize?

    @MainActor func start(source: WindowInfo, protection: CaptureGuard) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard !cancelled, !protection.isBlockingCapture, let window = content.windows.first(where: {
            $0.windowID == source.id && SupportedBrowser.contains($0.owningApplication?.bundleIdentifier)
                && $0.owningApplication?.processID == source.pid && pipTitles.contains($0.title ?? "")
        }) else { throw CancellationError() }
        try await start(filter: SCContentFilter(desktopIndependentWindow: window))
    }

    @MainActor func start(filter: SCContentFilter) async throws {
        configuredPixels = pixelSize(filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
        wantedPixels = configuredPixels
        let stream = SCStream(filter: filter, configuration: configuration(for: configuredPixels), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        self.stream = stream
        starting = true
        do {
            try await stream.startCapture()
        } catch {
            starting = false
            throw error
        }
        starting = false
        lastOutputAt = ProcessInfo.processInfo.systemUptime
        if cancelled { try? await stream.stopCapture() }
    }

    private func pixelSize(_ points: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: max(2, (points.width * scale).rounded()),
               height: max(2, (points.height * scale).rounded()))
    }

    private func configuration(for pixels: CGSize) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = Int(pixels.width)
        config.height = Int(pixels.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.captureResolution = .best
        return config
    }

    private func followSourceResolution(_ info: [SCStreamFrameInfo: Any], stream: SCStream) {
        // screenRect is the original window in points, even when the current buffer is downscaled.
        guard let raw = info[.screenRect] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: raw as CFDictionary),
              !rect.isEmpty, !rect.isInfinite, let scale = info[.scaleFactor] as? CGFloat,
              scale > 0, scale.isFinite else { return }
        wantedPixels = pixelSize(rect.size, scale: scale)
        guard wantedPixels != configuredPixels, resizeTask == nil else { return }
        resizeTask = Task { @MainActor in
            defer { resizeTask = nil }
            do {
                while !cancelled && wantedPixels != configuredPixels {
                    // Coalesce live resize frames and apply only one configuration at a time.
                    try await Task.sleep(for: .milliseconds(120))
                    let target = wantedPixels
                    guard !cancelled, target != configuredPixels else { return }
                    if starting { continue }
                    try await stream.updateConfiguration(configuration(for: target))
                    configuredPixels = target
                }
            } catch {
                if !cancelled { onStop?() }
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !cancelled, type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
              let info = (attachments as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        // Keep the last ordinary frame during a Space transition. Ending the session
        // or switching to protected playback detaches and clears the display layer.
        if status == .idle, receivedFrame, !droppedFrame {
            // The stream is responsive and the source image has not changed.
            lastOutputAt = ProcessInfo.processInfo.systemUptime
        }
        guard status == .complete, sample.imageBuffer != nil else { return }
        followSourceResolution(info, stream: stream)
        let renderer = view.video.sampleBufferRenderer
        if renderer.requiresFlushToResumeDecoding { renderer.flush() }
        if renderer.status == .failed { onStop?(); return }
        guard renderer.isReadyForMoreMediaData else { droppedFrame = true; return }
        let metadata = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(metadata, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                             Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        renderer.enqueue(sample)
        var sizeChanged = false
        if let format = sample.formatDescription {
            let size = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: true, useCleanAperture: true)
            if size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, size != presentationSize {
                presentationSize = size
                sizeChanged = true
            }
        }
        droppedFrame = false
        lastOutputAt = ProcessInfo.processInfo.systemUptime
        watchdog.recordFrame(at: lastOutputAt)
        if !hasFrame || sizeChanged { hasFrame = true; onFrame?() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled else { return }
            self.onStop?()
        }
    }
    func stop() {
        guard !cancelled else { return }
        cancelled = true
        resizeTask?.cancel()
        onFrame = nil; onStop = nil
        if let stream, !starting { Task { try? await stream.stopCapture() } }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let state = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Edge PiP 일시중지", action: #selector(togglePause), keyEquivalent: "")
    private var appPaused = false
    var panel: NSPanel!
    private var parked: ParkedPiP?
    private var parkAgainAfter: TimeInterval = 0
    private var toolbar: NSPanel!
    private let toolbarControls = VideoView(frame:.zero)
    var capture: Capture?
    var source: WindowInfo?
    private let updater = AppUpdater()
    let link = MediaLink()
    var listening = false
    private var setupError: Error?
    var savedFrame: NSRect?
    private enum Placement { case automatic, manual, topRightTile }
    private var placement = Placement.automatic
    private var appliedTileFrame: NSRect?
    private var pendingTileMove: (frame: NSRect, since: TimeInterval)?
    var lastRepaired: TimeInterval = 0
    var offDisplaySince: TimeInterval?
    var nativeVisibleSince: TimeInterval?
    var presentMirror = false
    var retryAfter: TimeInterval = 0
    var timer: Timer?
    var spaceObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: "local.edgepip.companion", category: "capture")
    let captureGuard = CaptureGuard()
    var resumeAfter: TimeInterval = 0
    var allowed = false
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func makeVideoPanel(frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Edge PiP Mirror"
        panel.isFloatingPanel = true
        panel.level = .statusBar
        // Mission Control already shows Edge's source window in its overview.
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width:270,height:105)
        panel.delegate = self
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        return panel
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let releaseBuild = Bundle.main.object(forInfoDictionaryKey: "EdgePiPReleaseBuild") as? Bool == true
        if releaseBuild && AppInstaller.needsInstallation(Bundle.main.bundleURL) {
            if CommandLine.arguments.contains("--browser-setup") {
                AppInstaller.showTranslocationError()
            } else {
                AppInstaller.show(from: Bundle.main.bundleURL)
            }
            return
        }
        panel = makeVideoPanel(frame: .zero)
        toolbar = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        toolbar.title = "Edge PiP Controls"
        toolbar.level = .statusBar
        toolbar.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        toolbar.hidesOnDeactivate = false
        toolbar.isOpaque = false
        toolbar.backgroundColor = .clear
        toolbar.hasShadow = true
        toolbar.isReleasedWhenClosed = false
        toolbar.becomesKeyOnlyIfNeeded = true
        toolbarControls.compact = true
        toolbarControls.command = { [weak self] action,value in self?.link.send(action,value) }
        toolbar.contentView = toolbarControls
        listening = link.start()
        link.onState = { [weak self] state in
            guard let self else { return }
            self.capture?.view.update(state)
            if self.source == nil || state.useNativePiP { self.tick() }
        }
        link.onDisconnect = { [weak self] in
            self?.toolbar.orderOut(nil)
            self?.capture?.view.showWindowControls()
            self?.tick()
        }
        let menuIcon = NSImage(named: "MenuBarTemplate") ?? NSImage(systemSymbolName: "pip", accessibilityDescription: "Edge PiP")
        menuIcon?.isTemplate = true
        menuItem.button?.image = menuIcon
        menuItem.button?.setAccessibilityLabel("Edge PiP")
        let menu = NSMenu()
        menu.addItem(state)
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Edge PiP 정보…", action: #selector(showAbout), keyEquivalent: "").target = self
        updater.start(menu: menu, idle: { [weak self] in
            guard let self else { return false }
            return self.listening && !self.link.hasPlayerConnection && !self.captureGuard.isBlockingCapture
        }, suspendLink: { [weak self] suspend in
            guard let self else { return }
            if suspend {
                self.listening = false
                self.link.stop()
                self.reset()
            } else {
                self.listening = self.link.start()
            }
        })
        menu.addItem(withTitle: "손쉬운 사용 권한 설정…", action: #selector(accessibilitySettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "화면 기록 권한 설정…", action: #selector(settings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "브라우저 확장 설정…", action: #selector(showBrowserSetup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Edge PiP 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menuItem.menu = menu
        var showSetupOnLaunch = false
        if releaseBuild && listening {
            let browsers = BrowserSetup.installed
            showSetupOnLaunch = browsers.isEmpty || CommandLine.arguments.contains("--browser-setup")
            var hasRegistration = false
            for target in browsers {
                do {
                    let fresh = try BrowserSetup.register(target.browser)
                    showSetupOnLaunch = showSetupOnLaunch || fresh
                    hasRegistration = true
                } catch {
                    setupError = error
                }
            }
            if hasRegistration { setupError = nil }
        }
        if !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: "askedToMovePiP") {
            UserDefaults.standard.set(true, forKey: "askedToMovePiP")
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        allowed = CGPreflightScreenCaptureAccess()
        if !allowed { allowed = CGRequestScreenCaptureAccess() }
        logger.notice("Capture permissions at startup: screen recording = \(self.allowed, privacy: .public), accessibility = \(AXIsProcessTrusted(), privacy: .public)")
        captureGuard.observe { [weak self] in self?.tick() }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.offDisplaySince != nil { self.offDisplaySince = self.now }
            self.appliedTileFrame = nil
            self.pendingTileMove = nil
            self.capture?.watchdog.spaceChanged(at: self.now)
            self.tick()
        }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.capture?.view.finishWindowDrag()
            self?.updater.installIfIdle()
            self?.tick()
        }
        timer.tolerance = 0.06
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick()
        if showSetupOnLaunch {
            DispatchQueue.main.async { [weak self] in self?.showBrowserSetup() }
        }
    }
    @objc private func showBrowserSetup() {
        do {
            guard listening else { throw AppInstaller.Failure.appRunning }
            try BrowserSetup.show()
            setupError = nil
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "브라우저 연결을 설정할 수 없습니다"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
    // Hand every PiP back to the browser and stop capturing until resumed.
    @objc private func togglePause() {
        appPaused.toggle()
        pauseItem.title = appPaused ? "Edge PiP 다시 시작" : "Edge PiP 일시중지"
        if appPaused { reset(); message("일시중지됨 · 브라우저 PiP 사용 중") }
        else { retryAfter = 0; tick() }
    }
    @objc private func showAbout() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let alert = NSAlert()
        alert.messageText = "Edge PiP"
        alert.informativeText = "버전 \(version) (빌드 \(build))"
        alert.icon = NSApp.applicationIconImage
        alert.addButton(withTitle: "닫기")
        if updater.isAvailable { alert.addButton(withTitle: "업데이트 확인") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { updater.checkFromAbout() }
    }
    @objc func accessibilitySettings() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc func settings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
    func message(_ text: String) {
        if state.title != text { state.title = text; menuItem.button?.toolTip = text }
    }
    func tick() {
        guard !updater.relaunching else { return }
        guard listening else { message("Edge PiP 연결을 시작할 수 없습니다"); return }
        guard !appPaused else { return }
        if captureGuard.isBlockingCapture || link.state?.useNativePiP == true {
            resumeAfter = now + 0.55
            toolbar.orderOut(nil)
            stopCapture()
            source = nil
            presentMirror = false
            nativeVisibleSince = nil
            message("보호 영상 · 화면 캡처 일시 중지")
            return
        }
        guard now >= resumeAfter else { return }
        if !allowed {
            allowed = CGPreflightScreenCaptureAccess()
            if !allowed { message("화면 기록 권한이 필요합니다"); return }
        }
        // The extension identifies the active video before the app touches its PiP window.
        guard let media = link.state, let browserPID = link.browserPID else {
            reset()
            if setupError != nil { message("브라우저 연결 설정 실패 · 확장 설정에서 다시 시도하십시오") }
            return
        }
        defer {
            if presentMirror, let capture, !capture.cancelled, let pip = source, let screen = pip.display {
                checkCapture(capture, source: pip, screen: screen, media: media)
            }
        }
        if let held = parked {
            if !held.running {
                held.restore()
                parked = nil
                parkAgainAfter = now + 1
            } else if held.ready {
                presentMirror = true
                toolbar.orderOut(nil)
                let visible = presentIfReady()
                if !visible {
                    if offDisplaySince == nil { offDisplaySince = now }
                    if now - (offDisplaySince ?? now) >= 2 {
                        held.restore()
                        parked = nil
                        parkAgainAfter = now + 1.2
                        message("브라우저 PiP로 복귀 중")
                    }
                    return
                }
                if let size = savedFrame?.size { held.resize(to: size) }
                capture?.view.update(media)
                return
            }
        }
        let visible = windowsOnScreen()
        func matches(_ w: WindowInfo) -> Bool {
            w.pid == browserPID &&
                w.layer == CGWindowLevelForKey(.floatingWindow) && pipTitles.contains(w.title)
                && w.frame.width > 32 && w.frame.height > 24
        }
        let native = visible.first { matches($0) && source?.id == $0.id } ?? visible.first(where:matches)
        if let native, let previous=source, native.id != previous.id {
            stopCapture()
            source = native
        }
        if source == nil {
            let all = CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],0) as? [[String:Any]] ?? []
            let hidden = all.compactMap(WindowInfo.init).filter(matches)
            guard let candidate = native ?? (hidden.count == 1 ? hidden.first : nil) else {
                message("브라우저 영상 창을 찾는 중"); return
            }
            source = candidate
        }
        guard let pip = source, let screen = pip.display else { return }
        let display = screen.quartzBounds
        let active = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let foreignFullscreen = visible.contains {
            $0.pid == active && $0.pid != pip.pid && $0.layer == 0 &&
                $0.frame.contains(display.insetBy(dx:4,dy:4))
        }
        // WindowServer can report a window as on-screen while sliding it past
        // the display edge. Never place the mirror at those transient coordinates.
        let nativeOnDisplay = native.map { display.insetBy(dx:-2,dy:-2).contains($0.frame) } ?? false
        let obscured = visible.prefix(while: { $0.id != pip.id }).contains {
            $0.pid != pip.pid && $0.layer == 0 && $0.frame.contains(display.insetBy(dx:4,dy:4))
        }
        let needsMirror = !nativeOnDisplay || foreignFullscreen || obscured
        if needsMirror { nativeVisibleSince=nil }
        else if nativeVisibleSince==nil { nativeVisibleSince=now }
        let handingBack = presentMirror && now-(nativeVisibleSince ?? now)<0.35
        let canTakeOver = AXIsProcessTrusted() && now >= parkAgainAfter
        presentMirror = needsMirror || handingBack || parked != nil || canTakeOver
        // Prime the first frame while Edge is still on screen. A Space handoff
        // can then display an existing frame without waiting for capture setup.
        if now >= retryAfter && (capture == nil || capture?.cancelled == true) {
            beginCapture(pip, screen: screen, reusing: capture)
        }
        if presentMirror {
            if toolbar.isVisible { toolbar.orderOut(nil) }
            if presentIfReady(), capture?.receivedFrame == true, parked == nil, canTakeOver {
                // Keep Edge visible until the compositor has actually presented its replacement.
                parked = ParkedPiP(source: pip)
                if parked == nil { parkAgainAfter = now + 1 }
            }
        } else {
            offDisplaySince=nil
            if panel.isVisible {panel.orderOut(nil)}
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            message("브라우저에서 PiP 재생 중")
            if let native {
                if parked == nil { source = native }
                updateToolbar(for:native,on:screen,media:media)
            }
        }
        if capture?.view.window != nil { capture?.view.update(media) }
    }
    private func windowsOnScreen() -> [WindowInfo] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
        return raw.compactMap(WindowInfo.init)
    }

    private func isFullscreen(_ screen: NSScreen) -> Bool {
        let windows = windowsOnScreen().filter { $0.pid != getpid() && $0.layer == 0 }
        return Dictionary(grouping: windows, by: \.pid).values.contains { app in
            PiPPlacement.coversFullscreenDisplay(screen.quartzBounds, windows: app.map(\.frame))
        }
    }
    // Keep the original window's own drag and resize handles accessible. The
    // extra controls sit against its nearest free edge and appear on hover.
    private func updateToolbar(for native:WindowInfo,on screen:NSScreen,media:MediaState) {
        let q=screen.quartzBounds, safe=screen.visibleFrame
        let video=NSRect(x:screen.frame.minX+native.frame.minX-q.minX,
                         y:screen.frame.maxY-(native.frame.maxY-q.minY),
                         width:native.frame.width,height:native.frame.height)
        let width=min(safe.width,max(270,video.width)), height:CGFloat=84
        let x=min(max(video.midX-width/2,safe.minX),safe.maxX-width)
        let below=video.minY-height
        let y=below>=safe.minY ? below:min(video.maxY,safe.maxY-height)
        let frame=NSRect(x:x,y:y,width:width,height:height)
        let mouse=NSEvent.mouseLocation
        guard video.contains(mouse) || toolbarControls.menuOpen ||
            (toolbar.isVisible && frame.insetBy(dx:-2,dy:-3).contains(mouse)) else {
            if toolbar.isVisible { toolbar.orderOut(nil) }
            return
        }
        if toolbar.frame != frame { toolbar.setFrame(frame,display:true) }
        toolbarControls.update(media)
        if !toolbar.isVisible {
            toolbar.orderFrontRegardless()
            toolbarControls.refreshHover()
        }
    }
    private func checkCapture(_ capture: Capture, source: WindowInfo, screen: NSScreen, media: MediaState) {
        let time = now
        guard let recovery = capture.watchdog.recovery(mediaTime: media.time, paused: media.paused, now: time,
                                                        lastOutput: capture.lastOutputAt,
                                                        starting: capture.stream == nil || capture.starting) else { return }
        switch recovery {
        case .restoreNative:
            logger.notice("Capture did not resume during playback. Restoring native PiP before retry.")
            if capture.hasFrame {
                // The native PiP can be on another Space. Keep the existing
                // image there until Edge is visible here or capture resumes.
                parked?.restore()
                parked = nil
                capture.stop()
                retryAfter = time + 2
                parkAgainAfter = time + 15
            } else {
                failed()
                retryAfter = time + 15
            }
        case .reconnect:
            logger.notice("Capture output stalled during playback. Reconnecting the stream.")
            capture.stop()
            capture.view.video.sampleBufferRenderer.flush()
            beginCapture(source, screen: screen, reusing: capture)
        }
    }
    func beginCapture(_ pip:WindowInfo, screen:NSScreen, reusing previous:Capture?=nil) {
        guard !captureGuard.isBlockingCapture else { tick(); return }
        let capture = Capture(view: previous?.view ?? VideoView(frame: .zero),
                              hasDisplayedFrame: previous?.hasFrame == true,
                              presentationSize: previous?.presentationSize)
        if let previous { capture.watchdog = previous.watchdog.replacement() }
        self.capture=capture
        if savedFrame == nil {
            let safe=screen.visibleFrame.insetBy(dx:12,dy:12)
            let ratio=pip.frame.width/max(1,pip.frame.height)
            let width=min(max(270,pip.frame.width),min(safe.width,safe.height*ratio))
            let size=NSSize(width:width,height:width/ratio)
            let quartz=screen.quartzBounds
            let wantedX=screen.frame.minX+pip.frame.minX-quartz.minX
            let wantedY=screen.frame.maxY-(pip.frame.maxY-quartz.minY)
            let x=(wantedX >= safe.minX && wantedX+width<=safe.maxX) ? wantedX:safe.maxX-width
            let y=min(max(wantedY,safe.minY),safe.maxY-size.height)
            panel.setFrame(NSRect(origin:NSPoint(x:x,y:y),size:size),display:false)
            panel.contentAspectRatio=size
            panel.minSize=NSSize(width:270,height:270/ratio)
            savedFrame=panel.frame
        }
        if panel.contentView !== capture.view { panel.contentView=capture.view }
        capture.view.didPlace = { [weak self] in self?.rememberUserFrame() }
        capture.view.didDrag = { [weak self] in self?.rememberDrag() }
        capture.view.command = { [weak self] action, value in self?.link.send(action, value) }
        if let state=link.state {capture.view.update(state)} else {capture.view.showWindowControls()}
        capture.view.layoutSubtreeIfNeeded()
        capture.onFrame={ [weak self] in self?.presentIfReady() }
        capture.onStop={ [weak self] in self?.failed() }
        Task { @MainActor in
            do { try await capture.start(source:pip,protection:self.captureGuard) }
            catch { if self.capture === capture { self.failed() } }
        }
    }
    @discardableResult
    func presentIfReady() -> Bool {
        guard presentMirror, let capture, capture.hasFrame, savedFrame != nil else { return false }
        if capture.view.placingWindow || panel.inLiveResize { return panel.isVisible }
        if placement == .topRightTile && !settleExternalTileMove() { return true }
        // System tiling shortcuts can reposition the panel without a view drag.
        if panel.isVisible, placement != .topRightTile { rememberTopRightTile() }
        guard let requested = savedFrame else { return false }
        let screen = NSScreen.screens.max { lhs, rhs in
            let a = lhs.frame.intersection(requested), b = rhs.frame.intersection(requested)
            return (a.isNull ? 0 : a.width * a.height) < (b.isNull ? 0 : b.width * b.height)
        }
        guard let screen else { return false }
        let target: NSRect
        let manualFrame: CGRect?
        switch placement {
        case .topRightTile:
            target = topRightTile(on: screen, fullscreen: isFullscreen(screen))
            manualFrame = nil
        case .manual where PiPPlacement.hasVisibleArea(requested, on: screen.frame):
            target = requested
            manualFrame = PiPPlacement.quartzFrame(requested, screen: screen.frame, quartzScreen: screen.quartzBounds)
        default:
            placement = .automatic
            target = fitted(requested, to: screen.visibleFrame)
            savedFrame = target
            manualFrame = nil
        }
        capture.view.isTopRightTiled = placement == .topRightTile
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if !panel.isVisible || panel.alphaValue == 0 {
            panel.setFrame(target, display: true)
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
            capture.view.refreshHover()
        } else if placement == .topRightTile, NSEvent.pressedMouseButtons & 1 == 0, panel.frame != target {
            panel.setFrame(target, display: true)
        }
        if placement == .topRightTile { appliedTileFrame = panel.frame }
        if !isPresented(panel, on: screen, matching: manualFrame) {
            let missingSince = offDisplaySince ?? now
            offDisplaySince = missingSince
            guard now - missingSince >= 0.9, now - lastRepaired >= 1 else {
                message("현재 데스크톱에 PiP 연결 중")
                return false
            }
            lastRepaired = now
            // Reuse the decoded video and controls in a new all-Spaces window.
            // Reordering the stranded window can bind it back to its original Space.
            let previous = panel!
            let replacement = makeVideoPanel(frame: target)
            replacement.contentAspectRatio = previous.contentAspectRatio
            replacement.minSize = previous.minSize
            if manualFrame != nil { replacement.setFrame(target, display: false) }
            replacement.contentView = capture.view
            panel = replacement
            replacement.orderFrontRegardless()
            previous.close()
            capture.view.refreshHover()
            if placement == .topRightTile { appliedTileFrame = replacement.frame }
            guard isPresented(replacement, on: screen, matching: manualFrame) else {
                message("현재 데스크톱에 PiP 연결 중")
                return false
            }
        }
        offDisplaySince = nil
        message(parked?.ready == true ? "모든 데스크톱에 Edge PiP 표시 중" : "현재 데스크톱에 PiP 표시 중")
        return true
    }

    private func settleExternalTileMove() -> Bool {
        let frame = panel.frame
        guard let appliedTileFrame, frame != appliedTileFrame, panel.isVisible, panel.isOnActiveSpace,
              let screen = panel.screen, screen.frame.contains(frame),
              isPresented(panel, on: screen, matching: nil) else {
            pendingTileMove = nil
            return true
        }
        if let pendingTileMove, pendingTileMove.frame == frame {
            guard now - pendingTileMove.since >= 0.2 else { return false }
            rememberDrag()
            return true
        }
        pendingTileMove = (frame, now)
        return false
    }

    private func isPresented(_ window: NSWindow, on screen: NSScreen, matching manualFrame: CGRect?) -> Bool {
        let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]]
        guard let row = rows?.first, row[kCGWindowIsOnscreen as String] as? Bool == true,
              let info = WindowInfo(row) else { return false }
        return PiPPlacement.isPresented(info.frame, on: screen.quartzBounds, matching: manualFrame)
    }
    private func fitted(_ frame: NSRect, to bounds: NSRect) -> NSRect {
        let factor = min(1, bounds.width / frame.width, bounds.height / frame.height)
        let width = frame.width * factor, height = frame.height * factor
        return NSRect(x:min(max(frame.minX,bounds.minX),bounds.maxX-width),
                      y:min(max(frame.minY,bounds.minY),bounds.maxY-height),width:width,height:height)
    }
    func rememberDrag() {
        let frame = panel.frame
        appliedTileFrame = nil
        pendingTileMove = nil
        guard NSScreen.screens.contains(where: { PiPPlacement.hasVisibleArea(frame, on: $0.frame) }) else {
            rememberUserFrame()
            return
        }
        offDisplaySince = nil
        if rememberTopRightTile() { return }
        placement = .manual
        savedFrame = frame
    }

    @discardableResult
    private func rememberTopRightTile() -> Bool {
        let frame = panel.frame
        guard let screen = panel.screen,
              PiPPlacement.isSystemTopRightTile(frame, display: screen.frame, visibleFrame: screen.visibleFrame,
                                                aspect: panel.contentAspectRatio),
              isFullscreen(screen) else { return false }
        placement = .topRightTile
        savedFrame = topRightTile(on: screen, fullscreen: true)
        return true
    }

    private func topRightTile(on screen: NSScreen, fullscreen: Bool) -> CGRect {
        let aspect = capture?.presentationSize ?? panel.contentAspectRatio
        return PiPPlacement.topRightTile(of: fullscreen ? screen.frame : screen.visibleFrame,
                                         aspect: aspect, backingScale: screen.backingScaleFactor)
    }

    func rememberUserFrame() {
        if placement == .manual,
           NSScreen.screens.contains(where: { PiPPlacement.hasVisibleArea(panel.frame, on: $0.frame) }) {
            savedFrame = panel.frame
            return
        }
        placement = .automatic
        guard let screen=panel.screen else { return }
        // Size is valid even if a concurrent Space animation offsets the origin.
        if screen.visibleFrame.insetBy(dx:-2,dy:-2).contains(panel.frame) {
            savedFrame=panel.frame
        } else if let previous=savedFrame {
            savedFrame=fitted(NSRect(origin:previous.origin,size:panel.frame.size),to:screen.visibleFrame)
        }
    }
    func windowDidEndLiveResize(_ notification:Notification) { rememberUserFrame() }
    func failed() {
        stopCapture()
        retryAfter = now + 2
        message("영상 창을 다시 연결하는 중")
    }
    func stopCapture() {
        parked?.restore()
        parked = nil
        guard let capture else { return }
        self.capture = nil
        panel.orderOut(nil)
        capture.stop()
        capture.view.video.sampleBufferRenderer.flush(removingDisplayedImage:true, completionHandler:nil)
        panel.contentView = nil
    }
    func reset() {
        toolbar?.orderOut(nil)
        nativeVisibleSince=nil; offDisplaySince=nil
        stopCapture()
        source = nil; savedFrame = nil; presentMirror = false; retryAfter = 0
        placement = .automatic
        appliedTileFrame = nil
        pendingTileMove = nil
        message("Edge PIP 대기 중")
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        updater.relaunching ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        updater.stop()
        link.stop()
        timer?.invalidate()
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        stopCapture()
    }
}
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--hold-pip",
   let pid = Int32(CommandLine.arguments[2]), let id = UInt32(CommandLine.arguments[3]) {
    _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
    exit(ParkedPiP.hold(pid: pid, id: id))
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
#if CAPTURE_RESOLUTION_TEST
Task { @MainActor in
    do { try await testCaptureResolution(); exit(0) }
    catch { print(error); exit(1) }
}
#else
let delegate = AppDelegate()
app.delegate = delegate
#endif
app.run()
