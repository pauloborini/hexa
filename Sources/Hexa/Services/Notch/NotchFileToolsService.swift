// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Paulo Borini

import AppKit
import Combine
import Darwin

struct NotchMediaSession: Identifiable {
    let id = UUID()
    let inputs: [URL]
    let tool: MediaTool
}

final class NotchFileToolsService: ObservableObject {
    static let shared = NotchFileToolsService()
    let media = MediaService(replacesExistingOutputs: false, activity: .islandMedia)
    @Published private(set) var mediaSession: NotchMediaSession?
    @Published private(set) var mediaPresented = false
    @Published private(set) var mediaContentHeight: CGFloat?
    var mediaSelection: MediaWorkspaceSelection { media.workspace }

    private init() {}

    var offersMediaDrop: Bool {
        NotchSupport.showsFiles() && AppFeature.mediaTools.isAvailable
    }

    var canAcceptMediaDrop: Bool {
        if media.isRunning { return false }
        return offersMediaDrop
    }

    func mediaDropContent(for pasteboard: NSPasteboard) -> (tool: MediaTool, inputs: [URL])? {
        guard offersMediaDrop,
              !pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) else { return nil }
        let inputs = (pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?
            .filter { $0.isFileURL } ?? []
        // Mixed payloads (files and non-files) are not a media drop.
        guard inputs.count >= (pasteboard.pasteboardItems?.count ?? 0) else { return nil }
        guard let tool = NotchFileToolsSupport.optimizationTool(for: inputs) else { return nil }
        return (tool, inputs)
    }

    func openMediaDrop(_ pasteboard: NSPasteboard) -> Bool {
        guard canAcceptMediaDrop, let content = mediaDropContent(for: pasteboard) else { return false }
        return openMedia(content.tool, inputs: content.inputs)
    }

    func updateMediaHeight(id: UUID, height: CGFloat) {
        guard mediaSession?.id == id, height.isFinite, height > 0 else { return }
        let measured = ceil(height)
        if mediaContentHeight != measured { mediaContentHeight = measured }
    }

    func showMedia() {
        guard offersMediaDrop, mediaSession != nil else { return }
        mediaPresented = true
    }

    /// A retomada aponta para a sessão da ilha, mesmo com outra ferramenta aberta na janela.
    func resumeMedia() -> Bool {
        guard offersMediaDrop, mediaSession != nil else { return false }
        let island = NotchService.shared
        guard island.captureControls == nil, !island.choosingFileDropDestination,
              !island.fullscreenCompact else { return false }
        mediaSelection.revealResult = true
        showMedia()
        island.open(.files)
        return island.expanded && island.selected == .files && island.selectedMetric == nil
            && !island.showingAppPanel && !island.showingSections
            && island.captureControls == nil && !island.choosingFileDropDestination && !island.fullscreenCompact
    }

    func hideMedia() {
        mediaPresented = false
    }

    func syncWithPreferences() {
        guard NotchSupport.showsFiles(), AppFeature.mediaTools.isAvailable else {
            stop()
            return
        }
    }

    /// A real stop, including application termination.
    func stop() {
        media.cancel(immediately: true)
        ActivityCenter.shared.update(.islandMedia, .cancelled)
        ActivityCenter.shared.dismiss(.islandMedia)
        media.resetWorkspace()
        mediaSession = nil
        mediaPresented = false
        mediaContentHeight = nil
    }

    @discardableResult
    func openMedia(_ tool: MediaTool, inputs: [URL]) -> Bool {
        guard canAcceptMediaDrop,
              NotchFileToolsSupport.accepts(inputs, for: tool) else { return false }
        closeMedia()
        mediaSession = NotchMediaSession(inputs: inputs, tool: tool)
        mediaPresented = true
        return true
    }

    func closeMedia() {
        if media.isRunning {
            hideMedia()
            return
        }
        media.reset()
        media.resetWorkspace()
        mediaSession = nil
        mediaPresented = false
        mediaContentHeight = nil
    }
}
