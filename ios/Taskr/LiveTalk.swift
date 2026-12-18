import AVFoundation
import Combine
import SwiftUI
import UIKit
import UserNotifications
import WebRTC

private struct LiveReady: Decodable {
    let ready: Bool
}

private struct LiveAnswer: Decodable {
    let sdp: String
    let sessionId: String
    let conversationId: String
    let personalityId: String
}

private struct LivePoll: Decodable {
    let changeSeq: Int
}

private struct LiveConversation: Decodable {
    let id: String
    let personalityId: String
    let messages: [LiveLine]
}

private struct LiveLine: Decodable, Identifiable {
    let id: String
    let role: String
    let content: String
    var channel: String?

    init(id: String, role: String, content: String, channel: String? = nil) {
        self.id = id
        self.role = role
        self.content = content
        self.channel = channel
    }

    var isChat: Bool { channel != "system" }
}

struct LiveActionRow: Decodable, Identifiable {
    struct Undo: Codable { let kind: String; let taskId: String }
    let id: String
    let summary: String
    let undo: Undo?
}

private struct LiveTextResult: Decodable {
    let message: LiveLine
    let tasksChanged: Bool
}

private struct PersonalityOption: Decodable, Identifiable {
    let id: String
    let name: String
}

enum LivePhase: String {
    case connecting, listening, speaking, thinking, reconnecting, ended, failed
}

/// Full-duplex GPT-Live call. The server holds the API key and the sideband.
@MainActor
final class LiveCall: NSObject, ObservableObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    @Published var phase: LivePhase = .ended {
        didSet {
            guard phase != oldValue else { return }
            if phase == .listening { armSilence() } else { silence?.cancel() }
        }
    }
    @Published var caption = ""
    /// The turn still being spoken. Older turns stay in `lines`.
    @Published var liveRole: String?
    @Published var liveText = ""
    @Published fileprivate var lines: [LiveLine] = []
    @Published var personalityName = "Puck"
    @Published var errorText: String?
    /// What Puck changed since this call opened, each with one-tap undo.
    @Published var actions: [LiveActionRow] = []
    @Published var undone: Set<String> = []
    private let openedAt = ISO8601DateFormatter().string(from: Date())
    let conversationId: String

    private let api: APIClient
    private var factory: RTCPeerConnectionFactory?
    private var pc: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var sessionId: String?
    private var attempts = 0
    private var poll: Task<Void, Never>?
    private var seenChange = -1
    var accentHex = "#2f5bd3"
    var onTasksChanged: (() -> Void)?
    var onSilence: (() -> Void)?
    var mode = "add"
    /// Mic level lives here so a loud frame does not redraw the whole transcript.
    let meter = TalkMeter()
    let mic: HeldMic
    private var hearReset: Task<Void, Never>?
    private var speakReset: Task<Void, Never>?
    private var paintTail: Task<Void, Never>?
    private var stagedTail = ""
    private var silence: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var generation = 0
    private var stopped = false
    private var iceWait: CheckedContinuation<Void, Never>?
    private var audioWatch: [AnyCancellable] = []

    init(api: APIClient, conversationId: String, mic: HeldMic) {
        self.api = api
        self.conversationId = conversationId
        self.mic = mic
        super.init()
        mic.onLevel = { [weak self] value in
            guard let self else { return }
            self.meter.level = value
            if value > 0.12 {
                self.meter.hearing = true
                self.hearReset?.cancel()
                self.hearReset = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard let self, self.meter.level < 0.12 else { return }
                    self.meter.hearing = false
                }
            }
        }
    }

    func start() {
        generation += 1
        let gen = generation
        stopped = false
        attempts = 0
        watchAudio()
        mic.start()
        mic.hold()
        connectTask?.cancel()
        connectTask = Task { await connect(retry: false, generation: gen) }
    }

    func stop() {
        generation += 1
        stopped = true
        connectTask?.cancel()
        silence?.cancel()
        audioWatch.removeAll()
        poll?.cancel()
        speakReset?.cancel()
        paintTail?.cancel()
        commitSpoken()
        let id = sessionId
        sessionId = nil
        channel?.delegate = nil
        channel = nil
        pc?.delegate = nil
        pc?.close()
        pc = nil
        factory = nil
        mic.stop()
        phase = .ended
        if let id {
            Task { try? await api.delete("assistant/live/sessions/\(id)") }
        }
    }

    /// Nobody has spoken for 20s. End the paid line.
    private func armSilence() {
        silence?.cancel()
        guard !stopped, sessionId != nil else { return }
        silence = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled, !self.stopped, self.phase == .listening else { return }
            self.stop()
            self.onSilence?()
        }
    }

    func interrupt() {
        sendEvent([
            "type": "session.instructions.append",
            "event_id": "stop-\(Int(Date().timeIntervalSince1970))",
            "delegation_id": NSNull(),
            "content": "The user interrupted. Stop speaking now and listen.",
        ])
        commitSpoken()
        phase = .listening
    }

    /// New session for a mode change. The mic stays up so the route does not tear down mid-tap.
    func applyMode(_ next: String) {
        guard mode != next else { return }
        mode = next
        guard phase == .listening || phase == .speaking || phase == .thinking else { return }
        generation += 1
        let gen = generation
        connectTask?.cancel()
        poll?.cancel()
        silence?.cancel()
        let id = sessionId
        sessionId = nil
        channel?.delegate = nil
        channel = nil
        pc?.delegate = nil
        pc?.close()
        pc = nil
        factory = nil
        phase = .connecting
        mic.hold()
        if let id {
            Task { try? await api.delete("assistant/live/sessions/\(id)") }
        }
        connectTask = Task { await connect(retry: false, generation: gen) }
    }

    private func connect(retry: Bool, generation gen: Int) async {
        guard gen == generation else { return }
        phase = retry ? .reconnecting : .connecting
        mic.hold()
        errorText = nil
        let watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, gen == self.generation else { return }
            guard self.phase == .connecting || self.phase == .reconnecting else { return }
            self.phase = .failed
            self.errorText = "Voice didn't connect. You can still type."
        }
        defer { watchdog.cancel() }
        let ready: LiveReady? = try? await api.get("assistant/live/ready")
        if stopped || gen != generation { return }
        if ready?.ready != true {
            phase = .failed
            errorText = "Voice needs the server key. You can still type."
            return
        }
        mic.reactivate()
        // Tear down any prior WebRTC factory before building a new one — reuse races abort().
        channel?.delegate = nil
        channel = nil
        pc?.delegate = nil
        pc?.close()
        pc = nil
        factory = nil

        let factory = RTCPeerConnectionFactory(encoderFactory: nil, decoderFactory: nil, audioDevice: mic)
        self.factory = factory
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            phase = .failed
            errorText = "Could not open audio."
            return
        }
        self.pc = pc
        let audio = factory.audioTrack(with: factory.audioSource(with: constraints), trackId: "taskr-mic")
        audio.isEnabled = true
        pc.add(audio, streamIds: ["taskr"])
        let dcConfig = RTCDataChannelConfiguration()
        dcConfig.isOrdered = true
        channel = pc.dataChannel(forLabel: "oai-events", configuration: dcConfig)
        channel?.delegate = self
        let offerConstraints = RTCMediaConstraints(
            mandatoryConstraints: ["OfferToReceiveAudio": "true"],
            optionalConstraints: nil
        )
        let offer: RTCSessionDescription? = await withCheckedContinuation { continuation in
            pc.offer(for: offerConstraints) { sdp, _ in continuation.resume(returning: sdp) }
        }
        guard let offer else {
            phase = .failed
            errorText = "Could not start the call."
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(offer) { _ in continuation.resume() }
        }
        await waitForIce()
        guard !stopped, gen == generation else { return }
        guard let sdp = pc.localDescription?.sdp else {
            phase = .failed
            errorText = "Could not start the call."
            return
        }
        do {
            let answer: LiveAnswer = try await api.post(
                "assistant/live/sessions",
                body: LiveOffer(sdp: sdp, conversationId: conversationId, mode: mode)
            )
            if stopped || gen != generation {
                try? await api.delete("assistant/live/sessions/\(answer.sessionId)")
                return
            }
            sessionId = answer.sessionId
            let remote = RTCSessionDescription(type: .answer, sdp: answer.sdp)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                pc.setRemoteDescription(remote) { _ in continuation.resume() }
            }
            await waitUntilSendable()
            guard !stopped, gen == generation else { return }
            mic.forward()
            mic.setSpeaker(mic.speakerOn)
            pushMode()
            phase = .listening
            attempts = 0
            startPoll()
        } catch {
            phase = .failed
            let text = error.localizedDescription
            errorText = text.contains("live_unavailable") ? "Voice needs the server key. You can still type." : text
        }
    }

    private func configureAudio() {
        mic.reactivate()
    }

    /// Hold captured speech until the transport can actually carry it.
    private func waitUntilSendable() async {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if stopped { return }
            let ice = pc?.iceConnectionState
            let link = pc?.connectionState
            if ice == .connected || ice == .completed || link == .connected { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Leaving the app interrupts the audio route. Turn it back on instead of ending the call.
    private func watchAudio() {
        audioWatch.removeAll()
        let names = [
            UIApplication.didEnterBackgroundNotification,
            UIApplication.willEnterForegroundNotification,
            AVAudioSession.interruptionNotification,
        ]
        for name in names {
            audioWatch.append(NotificationCenter.default.publisher(for: name).sink { [weak self] note in
                Task { @MainActor in self?.resumeAudio(note) }
            })
        }
    }

    private func resumeAudio(_ note: Notification) {
        guard !stopped else { return }
        if note.name == AVAudioSession.interruptionNotification {
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw == AVAudioSession.InterruptionType.began.rawValue { return }
        }
        configureAudio()
    }

    private func waitForIce() async {
        if pc?.iceGatheringState == .complete { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            iceWait = continuation
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                self.finishIce()
            }
        }
    }

    private func finishIce() {
        guard let waiting = iceWait else { return }
        iceWait = nil
        waiting.resume()
    }

    private func startPoll() {
        poll?.cancel()
        seenChange = -1
        // Poll tasks only. Never rewrite the on-screen chat mid-call — that was scrambling bubbles.
        poll = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let id = self.sessionId else { return }
                if let row: LivePoll = try? await self.api.get("assistant/live/sessions/\(id)") {
                    if self.seenChange >= 0, row.changeSeq != self.seenChange {
                        self.onTasksChanged?()
                        await self.refreshActions()
                        await TodayGlance.refresh(api: self.api, accentHex: self.accentHex)
                        if self.mode == "add" { AddedNote.ping() }
                    }
                    self.seenChange = row.changeSeq
                }
            }
        }
    }

    /// The speaking model hears the mode even when the session was opened earlier.
    private func pushMode() {
        let content = mode == "add"
            ? "Mode Add. A list is an order. Create every item before you speak. Then say only: Those were added. Do not ask permission. Do not read the list back. Speak briskly."
            : "Mode Talk. Answer questions with useful content. Create clear task requests when asked. Confirm adds in one short line. Do not dodge with 'leave notes'. Speak in complete thoughts."
        sendEvent([
            "type": "session.instructions.append",
            "event_id": "mode-\(Int(Date().timeIntervalSince1970))",
            "delegation_id": NSNull(),
            "content": content,
        ])
    }

    private func sendEvent(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        channel?.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    /// Seed history once. During the call, the data channel owns the transcript.
    func loadChatHistory() async {
        guard let conversation: LiveConversation = try? await api.get("assistant/live/conversation"),
              conversation.id == conversationId else { return }
        lines = conversation.messages.filter(\.isChat).map {
            LiveLine(id: $0.id, role: $0.role, content: $0.content.trimmingCharacters(in: .whitespacesAndNewlines))
        }.filter { !$0.content.isEmpty }
    }

    private func appendSpoken(role: String, delta: String) {
        guard !delta.isEmpty else { return }
        if let liveRole, liveRole != role {
            commitSpoken()
        }
        liveRole = role
        stagedTail += delta
        guard paintTail == nil else { return }
        paintTail = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard let self, !Task.isCancelled else { return }
            self.paintTail = nil
            let next = self.stagedTail
            guard !next.isEmpty, next != self.liveText else { return }
            self.liveText = next
            self.caption = next
        }
    }

    /// Seal the live caption into one bubble. Only extends the last bubble when it is the same utterance.
    private func commitSpoken() {
        paintTail?.cancel()
        paintTail = nil
        liveText = stagedTail
        caption = stagedTail
        stagedTail = ""
        let text = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let liveRole, !text.isEmpty {
            if let idx = lines.indices.last, lines[idx].role == liveRole {
                let prior = lines[idx].content
                if text.hasPrefix(prior) || prior.hasPrefix(text) {
                    let best = text.count >= prior.count ? text : prior
                    if best != prior {
                        lines[idx] = LiveLine(id: lines[idx].id, role: liveRole, content: best)
                    }
                } else {
                    lines.append(LiveLine(id: "live-\(UUID().uuidString)", role: liveRole, content: text))
                }
            } else {
                lines.append(LiveLine(id: "live-\(UUID().uuidString)", role: liveRole, content: text))
            }
        }
        liveRole = nil
        liveText = ""
        caption = ""
        stagedTail = ""
    }

    func refreshActions() async {
        let since = openedAt.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? openedAt
        if let rows: [LiveActionRow] = try? await api.get("assistant/live/conversation/\(conversationId)/actions?since=\(since)") {
            actions = Array(rows.suffix(4))
        }
    }

    func undo(_ row: LiveActionRow) async -> Bool {
        guard let undo = row.undo else { return false }
        do {
            try await api.postVoid("assistant/undo", body: undo)
            undone.insert(row.id)
            return true
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    func sendText(_ text: String) async -> Bool {
        struct Body: Encodable { let text: String; let conversationId: String; let mode: String }
        do {
            let result: LiveTextResult = try await api.post(
                "assistant/live/text",
                body: Body(text: text, conversationId: conversationId, mode: mode)
            )
            lines.append(result.message)
            if result.tasksChanged { await refreshActions() }
            return result.tasksChanged
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    private func handle(_ raw: String) {
        guard let data = raw.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = event["type"] as? String else { return }
        if type == "session.output_transcript.delta", let delta = event["delta"] as? String {
            phase = .speaking
            appendSpoken(role: "assistant", delta: delta)
            speakReset?.cancel()
            // Do not commit on a short pause mid-sentence — that split Puck into broken bubbles.
            // Commit when the user starts talking, on idle pause, or when the call ends.
            speakReset = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                guard let self, self.phase == .speaking else { return }
                self.phase = .listening
            }
        } else if type == "session.input_transcript.delta" {
            if phase != .speaking { phase = .listening }
            appendSpoken(role: "user", delta: event["delta"] as? String ?? "")
        } else if type == "session.delegation.created" {
            phase = .thinking
        } else if type == "session.paused" {
            commitSpoken()
            phase = .listening
        } else if type == "session.resumed" {
            phase = .listening
        }
    }

    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        if newState == .complete {
            Task { @MainActor in self.finishIce() }
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        guard newState == .failed || newState == .disconnected else { return }
        Task { @MainActor in
            guard !self.stopped else { return }
            if self.phase == .listening {
                self.stop()
                self.onSilence?()
                return
            }
            if self.attempts >= 3 {
                self.phase = .failed
                self.errorText = "The call dropped. Try again."
                return
            }
            self.attempts += 1
            let id = self.sessionId
            let gen = self.generation
            self.sessionId = nil
            self.pc?.close()
            if let id { try? await self.api.delete("assistant/live/sessions/\(id)") }
            await self.connect(retry: true, generation: gen)
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {}
    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let text = String(data: buffer.data, encoding: .utf8) else { return }
        Task { @MainActor in self.handle(text) }
    }
}

private struct LiveOffer: Encodable {
    let sdp: String
    let conversationId: String
    let mode: String
}

private enum AddedNote {
    static func ping() {
        let content = UNMutableNotificationContent()
        content.title = "Tasks added"
        content.body = "They're on your list."
        content.categoryIdentifier = "added"
        let request = UNNotificationRequest(identifier: "taskr.added.\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

struct LiveTalkSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @StateObject private var callHolder = LiveCallHolder()
    @State private var draft = ""
    @State private var ready = false
    @State private var bootError: String?
    @State private var speakerOn = false
    @AppStorage("taskr.callMode") private var callMode = "add"
    @State private var earlyMic = HeldMic()

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
            conversation
                .padding(.top, 72)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await boot() }
        .onChange(of: callMode) { _, next in
            callHolder.call?.applyMode(next)
        }
        .onDisappear {
            if callHolder.call != nil {
                callHolder.call?.stop()
            } else {
                earlyMic.stop()
            }
        }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            CallPresence(
                meter: callHolder.call?.meter ?? TalkMeter(),
                phase: callHolder.call?.phase ?? .connecting,
                name: callHolder.call?.personalityName ?? "Puck",
                mode: callMode,
                error: bootError ?? callHolder.call?.errorText,
                onMode: { callMode = $0 },
                onStop: { callHolder.call?.interrupt() }
            )

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(spokenLines) { line in
                            bubble(line.content, role: line.role, live: line.id == "live-tail").id(line.id)
                        }
                        if let call = callHolder.call {
                            ActionStrip(call: call) {
                                model.boardRevision += 1
                                await TodayGlance.refresh(api: model.api, accentHex: model.accentHex)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: spokenLines.count) { _, _ in scroll(proxy, animated: true) }
                .onChange(of: callHolder.call?.liveText) { _, _ in scroll(proxy, animated: false) }
            }

            HStack(spacing: 8) {
                TextField("Or type", text: $draft)
                    .submitLabel(.send)
                    .onSubmit { Task { await send() } }
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(palette.accent)
                        .foregroundStyle(palette.onAccent)
                        .clipShape(Circle())
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send")
            }
            .padding(8)
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.border))
            .padding(.horizontal, 16)

            HStack(spacing: 12) {
                Button { toggleSpeaker() } label: {
                    Image(systemName: speakerOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 56, height: 56)
                        .background(palette.surface, in: Circle())
                        .overlay(Circle().stroke(palette.border))
                        .foregroundStyle(speakerOn ? palette.accent : palette.ink)
                }
                .accessibilityLabel(speakerOn ? "Speaker, the room can hear" : "Earpiece")
                Button { model.talkOpen = false } label: {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(palette.accent, in: Capsule())
                        .foregroundStyle(palette.onAccent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bg)
        .clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 28, bottomLeading: 0, bottomTrailing: 0, topTrailing: 28)))
    }

    /// Saved lines plus the line still being spoken. Ids stay unique so the list cannot crash.
    private var spokenLines: [LiveLine] {
        var rows = callHolder.call?.lines ?? []
        let tail = callHolder.call?.liveText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let role = callHolder.call?.liveRole ?? "assistant"
        if !tail.isEmpty {
            if let last = rows.last, last.role == role,
               tail.hasPrefix(last.content) || last.content.hasPrefix(tail) {
                rows.removeLast()
            }
            rows.append(LiveLine(id: "live-tail", role: role, content: tail))
        }
        var seen = Set<String>()
        return rows.enumerated().map { index, line in
            if seen.insert(line.id).inserted { return line }
            return LiveLine(id: "\(line.id)#\(index)", role: line.role, content: line.content)
        }
    }

    private func toggleSpeaker() {
        speakerOn.toggle()
        earlyMic.setSpeaker(speakerOn)
        callHolder.call?.mic.setSpeaker(speakerOn)
    }

    private func bubble(_ text: String, role: String, live: Bool) -> some View {
        Text(text)
            .multilineTextAlignment(role == "user" ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(role == "user" ? palette.onAccent : palette.ink)
            .background(role == "user" ? palette.accent : palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay {
                if role != "user" {
                    RoundedRectangle(cornerRadius: 18).stroke(palette.border)
                }
            }
            .frame(maxWidth: 300, alignment: role == "user" ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: role == "user" ? .trailing : .leading)
            .animation(live ? .easeOut(duration: 0.18) : nil, value: text)
    }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let target = spokenLines.last?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(target, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(target, anchor: .bottom)
        }
    }

    private func boot() async {
        guard !ready else { return }
        ready = true
        earlyMic.start()
        do {
            let conversation: LiveConversation = try await model.api.get("assistant/live/conversation")
            let people: [PersonalityOption] = (try? await model.api.get("assistant/personalities")) ?? []
            let call = LiveCall(api: model.api, conversationId: conversation.id, mic: earlyMic)
            call.mode = callMode
            call.lines = conversation.messages.filter(\.isChat).map {
                LiveLine(id: $0.id, role: $0.role, content: $0.content.trimmingCharacters(in: .whitespacesAndNewlines))
            }.filter { !$0.content.isEmpty }
            call.accentHex = model.accentHex
            call.onTasksChanged = { model.boardRevision += 1 }
            call.onSilence = { model.talkOpen = false }
            call.personalityName = people.first { $0.id == conversation.personalityId }?.name ?? "Puck"
            callHolder.call = call
            call.start()
        } catch {
            bootError = "Voice couldn't reach the server. You can still type."
        }
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let call = callHolder.call else { return }
        draft = ""
        let changed = await call.sendText(text)
        if changed {
            model.boardRevision += 1
            await TodayGlance.refresh(api: model.api, accentHex: model.accentHex)
        }
    }
}

/// Puck's changes in this call, each with Undo.
private struct ActionStrip: View {
    @ObservedObject var call: LiveCall
    var onUndo: () async -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        if !call.actions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(call.actions) { row in
                    let gone = call.undone.contains(row.id)
                    HStack {
                        Text(gone ? "Undone: \(row.summary)" : row.summary)
                            .font(.caption)
                            .foregroundStyle(palette.muted)
                        Spacer(minLength: 8)
                        if row.undo != nil, !gone {
                            Button("Undo") {
                                Task { if await call.undo(row) { await onUndo() } }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}

/// Mic energy for the orb. Kept off the call's main publisher.
@MainActor
final class TalkMeter: ObservableObject {
    @Published var level = 0.0
    @Published var hearing = false
}

/// Orb, status, and Add / Talk. Observes the meter on its own.
private struct CallPresence: View {
    @Environment(\.palette) private var palette
    @ObservedObject var meter: TalkMeter
    var phase: LivePhase
    var name: String
    var mode: String
    var error: String?
    var onMode: (String) -> Void
    var onStop: () -> Void

    private var canTalk: Bool { phase == .listening && !meter.hearing }

    private var status: String {
        switch phase {
        case .connecting, .reconnecting: return "Connecting…"
        case .thinking: return mode == "add" ? "Adding them" : "One moment"
        case .speaking: return "\(name) is talking"
        case .listening: return meter.hearing ? "Hearing you" : "Listening"
        case .failed: return "Voice is down"
        case .ended: return "Ended"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            PersonaOrb(
                name: name,
                level: meter.level,
                live: phase == .listening || phase == .speaking || phase == .thinking,
                speaking: phase == .speaking,
                mini: true
            )
            .scaleEffect(2.4)
            .frame(width: 88, height: 88)
            Text(name).font(.headline)
            Text(status)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(canTalk ? palette.accent : palette.muted)
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(palette.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            HStack(spacing: 10) {
                modeButton("Add", value: "add")
                modeButton("Talk", value: "talk")
            }
            if phase == .speaking {
                Button("Stop", action: onStop)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.muted)
            }
        }
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    private func modeButton(_ title: String, value: String) -> some View {
        let on = mode == value
        return Button {
            onMode(value)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 72, minHeight: 40)
                .padding(.horizontal, 8)
                .foregroundStyle(on ? palette.onAccent : palette.ink)
                .background(on ? palette.accent : palette.surface, in: Capsule())
                .overlay(Capsule().stroke(on ? palette.accent : palette.border))
        }
        .buttonStyle(.plain)
    }
}

/// Holds the call so the view can create it after the conversation id arrives.
@MainActor
final class LiveCallHolder: ObservableObject {
    @Published var call: LiveCall? {
        didSet { observeCall() }
    }

    private var sink: AnyCancellable?

    private func observeCall() {
        sink = call?.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}
