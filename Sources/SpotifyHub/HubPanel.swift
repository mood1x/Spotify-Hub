import AppKit
import SwiftUI
import OSLog
import QuartzCore

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PointerView: NSView {
    var onPointerChanged: (() -> Void)?
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let tracking = NSTrackingArea(rect: .zero, options: [
            .activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved
        ], owner: self)
        addTrackingArea(tracking)
        area = tracking
    }

    override func mouseEntered(with event: NSEvent) { onPointerChanged?() }
    override func mouseExited(with event: NSEvent) { onPointerChanged?() }
    override func mouseMoved(with event: NSEvent) { onPointerChanged?() }
}

@MainActor
final class HubPanel: NSObject {
    private let panel = FloatingPanel(
        contentRect: NSRect(x: 0, y: 0, width: 48, height: 48),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let model = HubModel()
    private let pointer = PointerView()
    private var hosting: NSView?
    private var monitor: Any?
    private var hover: Task<Void, Never>?
    private var collapse: Task<Void, Never>?
    private var animation: Timer?
    private var lastTick: TimeInterval = 0
    private let measureAnimation = CommandLine.arguments.contains("--measure-animation")
    private let topEdgeMask = CAGradientLayer()
    private let animationLog = Logger(subsystem: "local.spotifyhub.prototype", category: "Animation")
    private var animationStart: TimeInterval = 0
    private var maximumFrameInterval: TimeInterval = 0
    private var lateFrames = 0
    private var position: CGFloat = 0
    private var velocity: CGFloat = 0
    private var libraryPosition: CGFloat = 0
    private var libraryVelocity: CGFloat = 0
    private var anchor = NSPoint.zero
    private var drag: (start: NSPoint, anchor: NSPoint, moved: Bool, opens: Bool)?
    private var suppressHover = false
    private var pointerInside = false
    private var editingVolume = false

    var isVisible: Bool { panel.isVisible }

    override init() {
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.title = "Spotify Hub"
        pointer.wantsLayer = true
        pointer.layer?.cornerCurve = .continuous
        pointer.layer?.masksToBounds = true

        let hosted = NSHostingView(rootView: HubView(
            model: model, open: { [weak self] in self?.openForKeyboard() },
            togglePicker: { [weak self] in self?.togglePicker() },
            volumeEditingChanged: { [weak self] in self?.volumeEditingChanged($0) },
            connect: { [weak self] in
                guard let self else { return }
                if self.model.standalone { self.authorizeStandalone() } else { self.connectSpotify() }
            },
            editPin: { [weak self] in self?.editPin($0) },
            selectPin: { [weak self] in self?.selectPin($0) },
            openPin: { [weak self] in self?.openPin($0) }
        ))
        hosted.sizingOptions = []
        hosted.autoresizingMask = [.width, .height]
        hosted.frame = pointer.bounds
        pointer.addSubview(hosted)
        hosting = hosted
        panel.contentView = pointer
        pointer.onPointerChanged = { [weak self] in self?.syncPointer() }

        if let saved = UserDefaults.standard.string(forKey: "restingAnchor") {
            anchor = NSPointFromString(saved)
        } else {
            let visible = screen(at: NSEvent.mouseLocation).visibleFrame
            anchor = NSPoint(x: visible.maxX - 24, y: visible.maxY - 24)
        }
        screenChanged()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
            [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    func show() {
        suppressHover = false
        panel.orderFrontRegardless()
        model.visible = true
        syncPointer()
    }

    func hide() {
        panel.orderOut(nil)
        pointerInside = false
        model.visible = false
        hover?.cancel()
        collapse?.cancel()
        animation?.invalidate()
        animation = nil
        drag = nil
        editingVolume = false
        model.expanded = false
        model.picker = false
        model.keyboardSelection = nil
        settle(at: 0)
    }

    var spotifyConnected: Bool { model.connected }

    var standaloneEnabled: Bool { model.standalone }

    func connectStandalone(remember: Bool = true) {
        openForKeyboard()
        model.connectStandalone(remember: remember)
    }

    func authorizeStandalone() {
        let alert = NSAlert()
        alert.messageText = "Authorize Spotify"
        alert.informativeText = "Enter the Client ID from your Spotify Developer Dashboard. Register http://127.0.0.1:8765/callback as a redirect URI."
        alert.addButton(withTitle: "Open Browser")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: UserDefaults.standard.string(forKey: "spotifyDeveloperClientID") ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        field.placeholderString = "Spotify Client ID"
        field.setAccessibilityLabel("Spotify Client ID")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let clientID = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clientID.utf8.count == 32, clientID.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else {
            model.report("Enter the 32-character Client ID from your Spotify Developer Dashboard.")
            return
        }
        model.authorizeStandalone(clientID: clientID)
    }

    func showStandalonePlayer() { model.showStandalonePlayer() }

    func connectSpotify() {
        openForKeyboard()
        model.connect()
    }

    func useDemo() { model.useDemo() }

    func editPin(_ existing: PinnedPlaylist? = nil) {
        let alert = NSAlert()
        alert.messageText = existing == nil ? "Pin Spotify Playlist" : "Edit Spotify Playlist"
        alert.informativeText = "Paste a playlist link or URI and give it a label."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if existing != nil { alert.addButton(withTitle: "Remove") }

        let label = NSTextField(string: existing?.label ?? "")
        label.placeholderString = "Playlist label"
        label.setAccessibilityLabel("Playlist label")
        let link = NSTextField(string: existing?.url.absoluteString ?? "")
        link.placeholderString = "Spotify playlist link or URI"
        link.setAccessibilityLabel("Spotify playlist link or URI")
        let fields = NSStackView(views: [label, link])
        fields.orientation = .vertical
        fields.spacing = 8
        fields.frame = NSRect(x: 0, y: 0, width: 320, height: 56)
        for field in [label, link] { field.widthAnchor.constraint(equalToConstant: 320).isActive = true }
        alert.accessoryView = fields
        alert.window.initialFirstResponder = label

        NSApp.activate()
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard let pin = PinnedPlaylist(label: label.stringValue, link: link.stringValue) else {
                    alert.informativeText = "Enter a label and a valid Spotify playlist link or URI."
                    continue
                }
                guard !model.pins.contains(where: { $0.id == pin.id && $0.id != existing?.id }) else {
                    alert.informativeText = "That playlist is already pinned. Edit its existing pin to change the label."
                    continue
                }
                model.setPin(pin, replacing: existing?.id)
            case .alertThirdButtonReturn:
                model.setPin(nil, replacing: existing?.id)
            default:
                break
            }
            model.keyboardSelection = nil
            if isVisible && model.picker { panel.makeKey() }
            return
        }
    }

    private func selectPin(_ pin: PinnedPlaylist) {
        if model.connected && model.canControl {
            model.send(.playPlaylist(pin.uri.absoluteString))
            togglePicker()
        } else {
            openPin(pin)
        }
    }

    private func openPin(_ pin: PinnedPlaylist) {
        if NSWorkspace.shared.open(pin.uri) {
            togglePicker()
        } else {
            togglePicker()
            model.report("Install or open Spotify to use this playlist.")
        }
    }

    func openForKeyboard() {
        if !isVisible { show() }
        hover?.cancel()
        collapse?.cancel()
        setExpanded(true)
        panel.makeKey()
        panel.makeFirstResponder(hosting)
    }

    @objc private func screenChanged() {
        anchor = clamped(anchor, width: 48, height: 48, to: screen(at: anchor).visibleFrame)
        updateFrame()
    }

    @objc private func accessibilityChanged() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            settle(at: model.expanded ? 1 : 0, library: model.expanded && model.picker ? 1 : 0)
        }
    }

    private func screen(at point: NSPoint) -> NSScreen {
        let screens = NSScreen.screens
        return screens.first { $0.frame.contains(point) } ?? screens.min {
            distance(from: point, to: $0.frame) < distance(from: point, to: $1.frame)
        }!
    }

    private func distance(from point: NSPoint, to frame: NSRect) -> CGFloat {
        let x = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let y = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return x * x + y * y
    }

    private func clamped(_ point: NSPoint, width: CGFloat, height: CGFloat, to frame: NSRect) -> NSPoint {
        NSPoint(x: min(frame.maxX, max(frame.minX + width, point.x)),
                y: min(frame.maxY, max(frame.minY + height, point.y)))
    }

    private func updateFrame() {
        let visible = screen(at: anchor).visibleFrame
        let (frame, presentation) = HubPresentation.layout(progress: position, libraryProgress: libraryPosition,
                                                           anchor: anchor, visible: visible)
        if model.presentation != presentation { model.presentation = presentation }
        if let layer = pointer.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.cornerRadius = presentation.radius
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if presentation.playerOpacity > 0 {
                // Mask the composited glass edge, including the system's navigation glint.
                let top = CGColor(gray: 0, alpha: 1 - presentation.playerOpacity)
                topEdgeMask.frame = pointer.bounds
                let topY: CGFloat = pointer.isFlipped ? 0 : 1
                topEdgeMask.startPoint = CGPoint(x: 0.5, y: topY)
                topEdgeMask.endPoint = CGPoint(x: 0.5, y: 1 - topY)
                topEdgeMask.colors = [top, top, CGColor(gray: 0, alpha: 1)]
                let height = max(5, pointer.bounds.height)
                topEdgeMask.locations = [0, NSNumber(value: 2 / height), NSNumber(value: 5 / height)]
                if layer.mask !== topEdgeMask { layer.mask = topEdgeMask }
            } else if layer.mask === topEdgeMask {
                layer.mask = nil
            }
            CATransaction.commit()
        } else if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        syncPointer()
    }

    private func containsPointer(_ point: NSPoint = NSEvent.mouseLocation) -> Bool {
        let frame = panel.frame
        guard frame.contains(point) else { return false }
        let radius = model.presentation.radius
        let centerX = min(frame.maxX - radius, max(frame.minX + radius, point.x))
        let centerY = min(frame.maxY - radius, max(frame.minY + radius, point.y))
        return hypot(point.x - centerX, point.y - centerY) <= radius
    }

    private func syncPointer() {
        guard isVisible else { return }
        let inside = containsPointer()
        guard pointerInside != inside else { return }
        pointerInside = inside
        if inside { entered() } else { exited() }
    }

    private func entered() {
        collapse?.cancel()
        hover?.cancel()
        guard !suppressHover, drag == nil, !model.expanded else { return }
        if animation != nil {
            setExpanded(true)
            return
        }
        hover = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled, let self, self.isVisible,
                  self.containsPointer() else { return }
            self.setExpanded(true)
        }
    }

    private func exited() {
        suppressHover = false
        hover?.cancel()
        collapse?.cancel()
        guard model.expanded, !model.picker, !editingVolume, drag == nil else { return }
        collapse = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, !self.model.picker,
                  !self.containsPointer() else { return }
            self.setExpanded(false)
        }
    }

    private func volumeEditingChanged(_ editing: Bool) {
        editingVolume = editing
        if editing {
            collapse?.cancel()
        } else if !containsPointer() {
            exited()
        }
    }

    private func togglePicker() {
        model.picker.toggle()
        animatePresentation()
        if model.keyboardSelection != nil { model.keyboardSelection = 0 }
        if model.picker {
            collapse?.cancel()
        } else if !containsPointer() && !panel.isKeyWindow {
            exited()
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard model.expanded != expanded else { return }
        model.expanded = expanded
        if !expanded {
            editingVolume = false
            model.keyboardSelection = nil
            if panel.isKeyWindow { panel.resignKey() }
        }
        animatePresentation()
    }

    private func animatePresentation() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            settle(at: model.expanded ? 1 : 0, library: model.expanded && model.picker ? 1 : 0)
        } else if animation == nil {
            lastTick = ProcessInfo.processInfo.systemUptime
            if measureAnimation {
                animationStart = lastTick
                maximumFrameInterval = 0
                lateFrames = 0
            }
            let timer = Timer(timeInterval: 1.0 / 60, target: self,
                              selector: #selector(tick), userInfo: nil, repeats: true)
            animation = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    @objc private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let frameInterval = now - lastTick
        if measureAnimation {
            maximumFrameInterval = max(maximumFrameInterval, frameInterval)
            if frameInterval > 0.025 { lateFrames += 1 }
        }
        let dt = min(frameInterval, 1.0 / 30)
        lastTick = now
        let target: CGFloat = model.expanded ? 1 : 0
        let libraryTarget: CGFloat = model.expanded && model.picker ? 1 : 0
        let panelAtRest = Self.step(&position, velocity: &velocity, toward: target,
                                    rate: model.expanded ? 25 : 31, elapsed: dt)
        let libraryAtRest = Self.step(&libraryPosition, velocity: &libraryVelocity, toward: libraryTarget,
                                      rate: libraryTarget == 1 ? 29 : 34, elapsed: dt)
        if panelAtRest && libraryAtRest {
            if measureAnimation {
                let elapsed = Int((now - animationStart) * 1_000)
                let longest = Int((maximumFrameInterval * 1_000).rounded())
                animationLog.notice("target=\(target, privacy: .public) duration_ms=\(elapsed, privacy: .public) max_tick_ms=\(longest, privacy: .public) late_ticks=\(self.lateFrames, privacy: .public)")
            }
            settle(at: target, library: libraryTarget)
        } else {
            updateFrame()
        }
    }

    // A critically damped step preserves momentum when either transition reverses.
    private static func step(_ position: inout CGFloat, velocity: inout CGFloat,
                             toward target: CGFloat, rate: CGFloat, elapsed: TimeInterval) -> Bool {
        let offset = position - target
        let component = velocity + rate * offset
        let decay = exp(-rate * elapsed)
        let next = (offset + component * elapsed) * decay
        velocity = component * decay - rate * next
        position = target + next
        return abs(next) < 0.0035 && abs(velocity) < 0.08
    }

    private func settle(at target: CGFloat, library: CGFloat = 0) {
        animation?.invalidate()
        animation = nil
        position = target
        velocity = 0
        libraryPosition = library
        libraryVelocity = 0
        if target == 0 { model.picker = false }
        updateFrame()
    }

    private func handlePlayerKey(_ event: NSEvent) -> Bool {
        if model.expanded, model.picker,
           event.modifierFlags.intersection([.command, .control, .option]) == .option,
           !(panel.firstResponder is NSTextView), [123, 124].contains(event.keyCode),
           let timeline = model.playback.timeline, let target = timeline.target {
            let delta = event.keyCode == 123 ? -5.0 : 5.0
            model.send(.seek(min(timeline.duration, max(0, model.playback.position + delta)), target))
            return true
        }
        if model.expanded, model.picker, model.collection != nil,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "f" {
            model.librarySearchFocusRequest.toggle()
            return true
        }
        guard model.expanded, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if model.picker, model.collection != nil {
            let editingSearch = panel.firstResponder is NSTextView
            if editingSearch, ![36, 76, 125, 126].contains(event.keyCode) { return false }
            switch event.keyCode {
            case 51: model.closeCollection()
            case 15: model.refreshCollection() // R
            case 36, 49, 76:
                if let selected = model.keyboardSelection {
                    model.playLibraryTrack(at: selected)
                }
            case 48, 123, 124, 125, 126:
                let positions = model.visibleLibraryRows.compactMap { $0.uri == nil ? nil : $0.id }
                guard !positions.isEmpty else { return true }
                let back = event.modifierFlags.contains(.shift) || event.keyCode == 123 || event.keyCode == 126
                let current = model.keyboardSelection.flatMap { positions.firstIndex(of: $0) }
                let index = min(positions.count - 1, max(0, (current ?? (back ? positions.count : -1)) + (back ? -1 : 1)))
                let position = positions[index]
                model.keyboardSelection = position
                if !model.searchingLibrary, let prefetchPosition = model.libraryRows.suffix(5).first?.id,
                   position >= prefetchPosition, model.libraryError == nil {
                    model.loadMoreTracks()
                }
            default: return false
            }
            return true
        }
        let progressIndex = model.playerCommands.count
        let volumeIndex = progressIndex + 1
        let count = model.picker ? model.playlistCount + 2 : volumeIndex + 1
        if !model.picker, model.keyboardSelection == progressIndex,
           [123, 124].contains(event.keyCode) {
            if let timeline = model.playback.timeline, let target = timeline.target {
                let delta = event.keyCode == 123 ? -5.0 : 5.0
                model.send(.seek(min(timeline.duration, max(0, model.playback.position + delta)), target))
            }
            return true
        }
        if !model.picker, model.keyboardSelection == volumeIndex {
            switch event.keyCode {
            case 123, 125:
                model.send(.setVolume(model.playback.volume - 5))
                return true
            case 124, 126:
                model.send(.setVolume(model.playback.volume + 5))
                return true
            default:
                break
            }
        }
        switch event.keyCode {
        case 48, 123, 124, 125, 126: // Tab and arrow keys
            let backward = event.modifierFlags.contains(.shift) || event.keyCode == 123 || event.keyCode == 126
            let step = backward ? -1 : 1
            let current = model.keyboardSelection ?? (backward ? 0 : -1)
            model.keyboardSelection = (current + step + count) % count
        case 36, 49, 76: // Return, Space, and keypad Enter
            let selected = model.keyboardSelection ?? (model.picker ? 0 : 2)
            if model.picker {
                if selected < model.playlistCount {
                    if model.usesDemoPlaylists {
                        model.send(.playlist(selected))
                        togglePicker()
                    } else if model.standalone {
                        model.browse(selected == 0 ? .liked : .pin(model.pins[selected - 1]))
                    } else {
                        selectPin(model.pins[selected])
                    }
                } else if selected == model.playlistCount {
                    editPin()
                } else {
                    togglePicker()
                }
            } else if selected == volumeIndex || selected == progressIndex {
                return true
            } else if let command = model.playerCommands[selected] {
                model.send(command)
            } else {
                model.keyboardSelection = selected
                togglePicker()
            }
        case 14: // E edits a focused pinned playlist.
            guard model.picker, !model.usesDemoPlaylists, let selected = model.keyboardSelection else { return false }
            let pinIndex = selected - (model.standalone ? 1 : 0)
            guard model.pins.indices.contains(pinIndex) else { return false }
            editPin(model.pins[pinIndex])
        default:
            return false
        }
        return true
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel else { return event }
        if event.type == .keyDown, event.keyCode == 53 {
            hover?.cancel()
            collapse?.cancel()
            suppressHover = containsPointer()
            setExpanded(false)
            if panel.isKeyWindow { panel.resignKey() }
            return nil
        }

        if event.type == .keyDown, handlePlayerKey(event) { return nil }

        let mouse = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            guard containsPointer(mouse) else { return event }
            let resting = !model.presentation.controlsReady
            let header = model.presentation.controlsReady && event.locationInWindow.y > panel.frame.height - 38
                && event.locationInWindow.x > panel.frame.width * 0.62
            guard resting || header else { return event }
            hover?.cancel()
            collapse?.cancel()
            drag = (mouse, anchor, false, resting)
            return nil
        case .leftMouseDragged:
            guard var gesture = drag else { return event }
            let dx = mouse.x - gesture.start.x
            let dy = mouse.y - gesture.start.y
            if gesture.moved || hypot(dx, dy) >= 3 {
                gesture.moved = true
                let proposed = NSPoint(x: gesture.anchor.x + dx, y: gesture.anchor.y + dy)
                anchor = clamped(proposed, width: 48, height: 48, to: screen(at: mouse).visibleFrame)
                updateFrame()
            }
            drag = gesture
            return nil
        case .leftMouseUp:
            guard let gesture = drag else { return event }
            drag = nil
            if gesture.moved {
                UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: "restingAnchor")
                if !containsPointer(mouse) { exited() }
            } else if gesture.opens {
                openForKeyboard()
            }
            return nil
        default:
            return event
        }
    }
}
