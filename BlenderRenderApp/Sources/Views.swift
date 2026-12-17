import SwiftUI
import UniformTypeIdentifiers

// Motion: critically damped springs for UI state (no overshoot – nothing here is flicked),
// replaced by plain cross-fades when Reduce Motion is on.
extension Animation {
    static let ui = Animation.spring(response: 0.35, dampingFraction: 1)
}

private func uiAnimation(_ reduceMotion: Bool) -> Animation { reduceMotion ? .easeInOut(duration: 0.2) : .ui }

// MARK: - Window

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var picking = Box(false)
    @StateObject private var dropTargeted = Box(false)
    @AppStorage("showPCs") private var showPCs = true

    var body: some View {
        // The Render PCs panel is a plain column, not .inspector: under this toolbar the inspector's
        // buttons took clicks about a toolbar's height above where they were drawn.
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if showPCs && state.cfg.isConfigured {
                Divider()
                ScrollView { PCCards().padding(12) }
                    .frame(width: 320)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(uiAnimation(reduceMotion), value: showPCs)
            .frame(minWidth: 800, minHeight: 460)
            .overlay { if dropTargeted.value { DropOverlay(host: state.cfg.displayHost).transition(dropTransition) } }
            .animation(uiAnimation(reduceMotion), value: dropTargeted.value)
            .dropDestination(for: URL.self) { urls, _ in
                state.add(urls)
                return urls.contains { $0.pathExtension.lowercased() == "blend" }
            } isTargeted: { dropTargeted.value = $0 }
            .toolbar {
                ToolbarItem(placement: .automatic) { ConnectionPill() }
                ToolbarItem(placement: .automatic) {
                    // Its own box with the words showing: a toolbar hides a bare toggle's label.
                    HStack(spacing: 8) {
                        Text("Allow Render Jobs").font(.callout.weight(.medium)).fixedSize()
                        Toggle("Allow Render Jobs", isOn: Binding(get: { state.cfg.shareThisMac }, set: { state.setShareThisMac($0) }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    }
                    .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary.opacity(0.6)))
                    .help("Allow this computer to do render jobs: other Macs with BlenderRender on this network can render on this Mac's GPU")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { picking.value = true } label: { Label("Add Files", systemImage: "plus") }
                        .labelStyle(.titleAndIcon)
                        .help("Add .blend files to the render queue")
                        .disabled(!state.cfg.isConfigured)
                }
                ToolbarItem(placement: .primaryAction) {  // last, at the far right, above the panel it opens
                    Toggle(isOn: $showPCs) { Label("Render PCs", systemImage: "sidebar.right") }
                        .help(showPCs ? "Hide the render PCs" : "Show what each render PC is doing")
                        .disabled(!state.cfg.isConfigured)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if state.update != nil { UpdateBanner() }
                    if state.pausedAll { PausedBanner() }
                    if state.cfg.shareThisMac && !state.isRenderMachine { SharingBar() }  // a render machine's window says it all
                }
            }
            .animation(uiAnimation(reduceMotion), value: state.pausedAll)
            .animation(uiAnimation(reduceMotion), value: state.cfg.shareThisMac)
            .animation(uiAnimation(reduceMotion), value: state.update)
            .navigationTitle("BlenderRender")
            .navigationSubtitle(state.summary)
            .sheet(item: Binding(get: { state.setups.first }, set: { _ in })) { SetupSheet(setup: $0) }
            .sheet(item: $state.logRequest) { LogView(job: $0) }
            .sheet(isPresented: $state.showGuide) { GuideView() }
            .fileImporter(isPresented: $picking.value, allowedContentTypes: [UTType(filenameExtension: "blend") ?? .data],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { state.add(urls) }
            }
            .alert("BlenderRender", isPresented: Binding(get: { state.alert != nil }, set: { if !$0 { state.alert = nil } })) {
                Button("OK") { state.alert = nil }
            } message: { Text(state.alert ?? "") }
            .onOpenURL { state.add([$0]) }
    }

    // The overlay materializes (scale + fade together) rather than just fading in.
    private var dropTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97))
    }

    @ViewBuilder private var content: some View {
        if state.isRenderMachine {
            RenderMachineView()
        } else if !state.cfg.isConfigured {
            SetUpPCView()
        } else if state.uploads.isEmpty && state.jobs.isEmpty {
            EmptyQueueView(choose: { picking.value = true })
        } else {
            JobList(logJob: $state.logRequest)
        }
    }
}

/// Full-window drop target shown while a file is dragged over the window.
struct UpdateBanner: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
            Text("BlenderRender \(state.update?.version ?? "") is available").font(.callout.weight(.medium))
            Spacer()
            if state.installingUpdate { ProgressView().controlSize(.small) }
            Button("Later") { state.update = nil }.disabled(state.installingUpdate)
            Button("Update & Restart") { state.installUpdate() }
                .buttonStyle(.borderedProminent).disabled(state.installingUpdate)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// A Mac that only renders for others: what it's doing, in place of the setup screen.
struct RenderMachineView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: state.sharing.rendering ? "cpu.fill" : "desktopcomputer")
                .font(.system(size: 40)).foregroundStyle(state.sharing.rendering ? Color.accentColor : .secondary)
            Text("This Mac Is a Render Machine").font(.title2.weight(.semibold))
            VStack(spacing: 6) {
                Text(state.sharing.headline).font(.headline).multilineTextAlignment(.center)
                if state.sharing.rendering, let job = state.sharing.job {
                    ProgressView(value: job.progress ?? 0).frame(width: 320)
                    Text(job.progressText).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                Text(state.sharing.connectedText).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 460)
            Text("Other Macs with BlenderRender on this network send it render jobs. Switch off Allow Render Jobs in the toolbar to stop.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Render your own files too: add render computers…") { openSettings() }.buttonStyle(.link)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Pause All is on: easy to forget, so it stays in sight until resumed.
struct PausedBanner: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Rendering is paused on every PC").font(.callout.weight(.medium))
                Text("Renders are frozen where they are, and nothing new starts.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Resume All") { state.setPausedAll(false) }.buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// This Mac allows render jobs: standby, or what it renders for which Mac, and who's connected.
struct SharingBar: View {
    @EnvironmentObject var state: AppState

    private var job: PCJob? { state.sharing.job }
    private var rendering: Bool { state.sharing.rendering }
    private var headline: String { state.sharing.headline }
    private var detail: String { state.sharing.detail }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: rendering ? "cpu.fill" : "checkmark.circle")
                .foregroundStyle(rendering ? Color.accentColor : .green)
            VStack(alignment: .leading, spacing: 1) {
                Text(headline).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if rendering, let job { ProgressView(value: job.progress ?? 0).frame(width: 120) }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct DropOverlay: View {
    let host: String

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(16)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to Render")
                    .font(.title2.weight(.semibold)).tracking(-0.3)
                Text("Textures are packed on this Mac, then the file renders on \(host).")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .allowsHitTesting(false)
    }
}

struct EmptyQueueView: View {
    @EnvironmentObject var state: AppState
    let choose: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Drop .blend Files to Render", systemImage: "square.and.arrow.down.on.square")
        } description: {
            Text("Each file renders on \(state.cfg.displayHost) with its own camera and render settings. When it's done, download the images here.")
        } actions: {
            Button("Choose Files…", action: choose).buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
}

struct SetUpPCView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer.and.arrow.down").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Add Your Render Computers").font(.title2.weight(.semibold))
            Text("BlenderRender sends your .blend files to other computers to render: Windows PCs with BlenderRender PC, and Macs with BlenderRender. Those on this network show up here.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            if !state.nearbyToAdd.isEmpty {
                VStack(spacing: 10) {
                    ForEach(state.nearbyToAdd) { n in NearbyRow(n: n) { state.addToPool(n) } }
                }
                .padding(12)
                .frame(width: 400)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
            }
            Button("Set Up a New PC") { state.showGuide = true }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("Open Settings") { openSettings() }.buttonStyle(.link)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Connection status (toolbar)

struct ConnectionPill: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openSettings) private var openSettings
    @StateObject private var showing = Box(false)

    var body: some View {
        Button { showing.value.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                    .shadow(color: color.opacity(0.6), radius: 3)
                Text(short).font(.callout.weight(.medium))
            }
            .padding(.horizontal, 4)
        }
        .help("Render PC status")
        .popover(isPresented: $showing.value, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: "desktopcomputer").font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if state.cfg.allPCs.count > 1 {
                    Divider()
                    ForEach(state.cfg.allPCs) { pc in
                        Label(pc.displayName, systemImage: state.pcVersions[pc.id] == nil ? "circle" : "circle.fill")
                            .font(.callout).foregroundStyle(state.pcVersions[pc.id] == nil ? .secondary : .primary)
                    }
                }
                Divider()
                HStack {
                    Button("Reconnect") { state.reconnect(); showing.value = false }
                    Button("Setup Guide") { state.showGuide = true; showing.value = false }
                    Spacer()
                    Button("Settings…") { openSettings(); showing.value = false }
                }
            }
            .padding(16)
            .frame(width: 320)
        }
    }

    private var color: Color {
        switch state.status {
        case .online: return .green  // an idle worker is fine: it starts with the next job
        case .connecting: return .yellow
        case .offline, .notConfigured: return .red
        }
    }
    private var short: String {
        switch state.status {
        case .online where state.isRenderMachine: return state.sharing.rendering ? "Rendering" : "Render Machine"
        case .online: return state.rendering.isEmpty ? "Ready to Render" : "Rendering"
        case .connecting: return "Connecting…"
        case .offline: return "Offline"
        case .notConfigured: return "Not Set Up"
        }
    }
    private var title: String {
        switch state.status {
        case .online(let host, _, _): return host
        case .connecting: return "Connecting to \(state.cfg.displayHost)"
        case .offline: return "Can't reach \(state.cfg.displayHost)"
        case .notConfigured: return "No render computers yet"
        }
    }
    private var detail: String {
        switch state.status {
        case .online where state.isRenderMachine:
            return "Other Macs with BlenderRender on this network send this Mac render jobs.\n" + state.sharing.connectedText
        case .online: return "Each job renders on the computers you switch on for it."
        case .connecting: return "Checking your render computers."
        case .offline(let why): return why + "\n\nAre they on, awake and logged in?"
        case .notConfigured: return "Add one in Settings: Add PC… lists the computers with BlenderRender on this network."
        }
    }
}

// MARK: - Queue

struct JobList: View {
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var logJob: PCJob?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !state.waitingToStart.isEmpty {
                    group("Waiting to Start", uploads: [], jobs: state.waitingToStart, numbered: false) {
                        if state.waitingToStart.count > 1 {
                            Button { state.startAll() } label: { Label("Start All", systemImage: "play.fill") }
                                .controlSize(.small)
                                .help("Start all \(state.waitingToStart.count) waiting jobs, each on the PCs ticked for it")
                        }
                    }
                }
                if !state.uploads.isEmpty || !state.rendering.isEmpty {
                    group("Now Rendering", uploads: state.uploads, jobs: state.rendering, numbered: false)
                }
                if !state.upNext.isEmpty {
                    group("Up Next", uploads: [], jobs: state.upNext, numbered: true)
                }
                if !state.finished.isEmpty {
                    group("Finished", uploads: [], jobs: state.finished, numbered: false)
                }
            }
            .padding(20)
        }
        .animation(uiAnimation(reduceMotion), value: state.layoutKey)
    }

    /// Inset grouped container (as in System Settings): a section label over one rounded surface,
    /// rows separated by hairlines that start at the text, not the glyph.
    private func group(_ title: String, uploads: [Upload], jobs: [PCJob], numbered: Bool) -> some View {
        group(title, uploads: uploads, jobs: jobs, numbered: numbered) { EmptyView() }
    }

    /// `accessory`: a button at the right of the section label (Start All).
    private func group<Accessory: View>(_ title: String, uploads: [Upload], jobs: [PCJob], numbered: Bool,
                                        @ViewBuilder accessory: () -> Accessory) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                Spacer()
                accessory()
            }
            VStack(spacing: 0) {
                ForEach(Array(uploads.enumerated()), id: \.element.id) { i, up in
                    if i > 0 { Divider().padding(.leading, 50) }
                    UploadRow(upload: up)
                }
                ForEach(Array(jobs.enumerated()), id: \.element.id) { i, job in
                    if i > 0 || !uploads.isEmpty { Divider().padding(.leading, 50) }
                    // Numbered in its own PC's line: jobs on different PCs render at the same time.
                    JobRow(job: job, position: numbered ? jobs[...i].filter { $0.pc == job.pc && $0.split == job.split }.count : nil,
                           logJob: $logJob)
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
    }
}

/// Leading status glyph shared by uploads and jobs; same size everywhere so rows align.
struct StatusGlyph: View {
    enum Kind { case progress(Double), busy, queued(Int), held, done, failed, cancelled }
    let kind: Kind

    var body: some View {
        ZStack {
            switch kind {
            case .progress(let p):
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: max(0.02, p))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.ui, value: p)
            case .busy:
                ProgressView().controlSize(.small)
            case .queued(let n):
                Image(systemName: n <= 50 ? "\(n).circle" : "clock").font(.system(size: 20)).foregroundStyle(.secondary)
            case .held:
                Image(systemName: "pause.circle").font(.system(size: 20)).foregroundStyle(Color.accentColor)
            case .done:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(.orange)
            case .cancelled:
                Image(systemName: "minus.circle").font(.system(size: 20)).foregroundStyle(.tertiary)
            }
        }
        .frame(width: 24, height: 24)
    }
}

struct UploadRow: View {
    @EnvironmentObject var state: AppState
    let upload: Upload

    var body: some View {
        HStack(spacing: 12) {
            StatusGlyph(kind: glyph)
            VStack(alignment: .leading, spacing: 3) {
                Text(upload.file.deletingPathExtension().lastPathComponent).font(.body.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(isFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(3).textSelection(.enabled).monospacedDigit()
            }
            Spacer(minLength: 12)
            if isFailed { Button("Dismiss") { state.dismissUpload(upload.id) }.controlSize(.small) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var isFailed: Bool { if case .failed = upload.phase { return true } else { return false } }
    private var glyph: StatusGlyph.Kind {
        switch upload.phase {
        case .uploading: return .progress(upload.transfer.fraction ?? 0)
        case .failed: return .failed
        default: return .busy
        }
    }
    private var detail: String {
        switch upload.phase {
        case .packing: return "Packing textures on this Mac…"
        case .waitingForSetup: return "Choose render options…"
        case .uploading:
            let t = upload.transfer
            return "Sending to the render PC · " + (t.fraction.map { "\(Int($0 * 100))% · " } ?? "") + t.text
        case .failed(let msg): return msg
        }
    }
}

/// Bar and "Downloading · 42% · 45 MB of 120 MB · 12 MB/s · 8 s left" under a job being downloaded.
struct DownloadProgress: View {
    let transfer: Transfer

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let f = transfer.fraction {
                ProgressView(value: f).progressViewStyle(.linear).tint(.accentColor).animation(.ui, value: f)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(text).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }

    private var text: String {
        if transfer.total == nil && transfer.done == 0 { return "Starting download…" }
        if let f = transfer.fraction, f >= 1 { return "Unpacking…" }
        return "Downloading · " + (transfer.fraction.map { "\(Int($0 * 100))% · " } ?? "") + transfer.text
    }
}

struct JobRow: View {
    @EnvironmentObject var state: AppState
    let job: PCJob
    let position: Int?
    @Binding var logJob: PCJob?
    @StateObject private var confirmRemove = Box(false)
    @StateObject private var hovering = Box(false)

    var body: some View {
        HStack(spacing: 12) {
            StatusGlyph(kind: glyph)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(job.displayName).font(.body.weight(.semibold)).lineLimit(1)
                    Text(kind).font(.caption).foregroundStyle(.secondary)
                }
                if job.state == "rendering" {
                    ProgressView(value: job.progress ?? 0)
                        .progressViewStyle(.linear).tint(.accentColor)
                        .animation(.ui, value: job.progress ?? 0)
                    // Time left leads (it's what you want to know); ticks every second between PC updates.
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("\(Int(((job.progress ?? 0) * 100).rounded(.down)))% · "
                             + (job.paused == true ? "Paused" : job.timeLeftText(at: ctx.date) ?? (job.mode == "animation" && (job.frame ?? 0) <= (job.start ?? 1)
                                                                   ? "Estimating time left after the first frame…"
                                                                   : "Estimating time left…")))
                            .font(.callout.weight(.medium)).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                Text(detail).font(.callout).monospacedDigit()
                    .foregroundStyle(job.state == "failed" || state.isStuck(job) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
                if let t = state.downloads[job.id] { DownloadProgress(transfer: t) }
                if choosesPCs { pcSwitches.padding(.top, 4) }
            }
            Spacer(minLength: 12)
            secondaryActions.opacity(hovering.value ? 1 : 0)
            primaryAction
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering.value = h } }
        .contextMenu {
            if job.state == "held" { Button("Start") { state.start(job) } }
            if job.isActive {
                Button(job.paused == true ? "Resume" : "Pause") { state.setPaused(job, job.paused != true) }
                Button("Cancel Render") { state.cancel(job) }
            }
            if (job.files ?? 0) > 0 { Button("Download") { state.download(job) } }
            if state.downloaded[job.id] != nil { Button("Show in Finder") { state.reveal(job) } }
            if state.canRenderAgain(job) { Button("Render Again") { state.renderAgain(job) } }
            Button("Show Blender Log") { logJob = job }
            Divider()
            Button(onThisMac ? "Remove…" : "Remove from Render PC…", role: .destructive) { confirmRemove.value = true }
        }
        .confirmationDialog(onThisMac ? "Remove “\(job.displayName)”?" : "Remove “\(job.displayName)” from the render PC?",
                            isPresented: $confirmRemove.value) {
            Button("Remove", role: .destructive) { state.remove(job) }
        } message: {
            Text(job.held == true ? "It hasn't started, so nothing is lost but the copy waiting here."
                 : job.split == true ? (job.isActive ? "The render stops on every PC and its frames are deleted." : "Downloads on this Mac are kept.")
                 : job.isActive ? "The render stops and its files on the PC are deleted."
                              : "Its files on the PC are deleted. Downloads on this Mac are kept.")
        }
    }

    /// While it waits for Start, or a split job until its first batch.
    private var choosesPCs: Bool { job.held == true || (job.split == true && state.canChangePCs(job)) }

    /// A switch for each PC that could render the job.
    private var pcSwitches: some View {
        let isHeld = job.held == true
        let ids = isHeld ? state.heldPCIDs(job) : state.splitPCIDs(job)
        let blender = isHeld ? state.heldBlender(job) : state.splitBlender(job)
        let offered = isHeld ? state.singlePCs() + state.cfg.allPCs.filter { ids.contains($0.id) && !state.singlePCs().contains($0) }
                             : state.cfg.allPCs.filter { ids.contains($0.id) || state.canShare($0, blender: blender) }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(offered) { pc in
                HStack(spacing: 6) {
                    Toggle(state.pcName(pc), isOn: Binding(get: { ids.contains(pc.id) },
                                                           set: { isHeld ? state.setHeldPC(job, pc, on: $0) : state.setSplitPC(job, pc, on: $0) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        .disabled(ids == [pc.id])  // at least one
                    Text(state.pcName(pc)) + Text(pcNote(pc, blender: blender, isHeld: isHeld)).foregroundColor(.secondary)
                }
                .help(ids == [pc.id] ? "A job needs at least one PC." : "Render this job on \(state.pcName(pc)).")
            }
        }
        .font(.callout)
    }

    private func pcNote(_ pc: PCEntry, blender: String, isHeld: Bool) -> String {
        if state.isOff(pc.id) { return " (switched off, waits)" }
        if isHeld && job.mode == "animation" && state.pcVersions[pc.id] != nil && !state.canShare(pc, blender: blender) {
            return " (different Blender, can't share)"
        }
        return ""
    }

    /// Held or split jobs live in this app, not on one PC.
    private var onThisMac: Bool { job.split == true || job.held == true }

    @ViewBuilder private var primaryAction: some View {
        if job.state == "held" {
            Button { state.start(job) } label: { Label("Start", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(job.held == true && state.heldPCIDs(job).isEmpty)
        } else if job.isActive {
            HStack(spacing: 6) {
                Button { state.setPaused(job, job.paused != true) } label: {
                    Label(job.paused == true ? "Resume" : "Pause", systemImage: job.paused == true ? "play.fill" : "pause.fill")
                }
                .help(job.paused == true ? "Carry on from where it stopped" : "Freeze it where it is; Resume carries on from the same spot")
                Button("Cancel") { state.cancel(job) }
            }
            .controlSize(.small)
        } else if state.canRenderAgain(job) && (job.files ?? 0) == 0 {
            Button { state.renderAgain(job) } label: { Label("Render Again", systemImage: "arrow.clockwise") }
                .controlSize(.small)
        } else if (job.files ?? 0) > 0 {
            if state.downloads[job.id] != nil {
                EmptyView()
            } else if state.downloaded[job.id] != nil {
                Button { state.reveal(job) } label: { Label("Show in Finder", systemImage: "folder") }
                    .controlSize(.small)
            } else {
                Button { state.download(job) } label: { Label("Download", systemImage: "arrow.down.circle.fill") }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
    }

    // Secondary actions stay out of the way until the pointer is on the row; all are also in the context menu.
    private var secondaryActions: some View {
        HStack(spacing: 2) {
            if state.downloaded[job.id] != nil {
                iconButton("arrow.down.circle", "Download again") { state.download(job) }
            }
            if state.canRenderAgain(job) && (job.files ?? 0) > 0 {
                iconButton("arrow.clockwise", "Render again: back to Waiting to Start") { state.renderAgain(job) }
            }
            iconButton("doc.text.magnifyingglass", "Show Blender log") { logJob = job }
            iconButton("trash", "Remove from render PC") { confirmRemove.value = true }
        }
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 22) }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help(help)
    }

    private var glyph: StatusGlyph.Kind {
        switch job.state {
        case "rendering": return .progress(job.progress ?? 0)
        case "queued": return .queued(position ?? 1)
        case "held": return .held
        case "done": return .done
        case "failed": return .failed
        default: return .cancelled
        }
    }

    private var kind: String {
        var parts = [job.mode == "animation" ? "Frames \(job.start ?? 0)–\(job.end ?? 0)" : "Still"]
        if job.split == true { parts.append("Split across PCs") } else if let pc = state.pcName(of: job) { parts.append("On \(pc)") }
        if let n = job.step, n > 1 { parts.append("Fast preview (every \(n)th)") }
        if let p = job.pct { parts.append("\(p)%") }
        return parts.joined(separator: " · ")
    }

    private var detail: String {
        switch job.state {
        case "rendering":
            if job.paused == true { return "Paused · " + (job.note ?? job.progressText) }
            return job.note ?? job.progressText
        case "queued":
            if job.paused == true { return "Paused · it starts when you resume it" }
            return state.waitNote(job)
        case "held":
            if job.held != true { return "Sent straight to \(state.pcName(of: job) ?? "the PC"); press Start to render it there" }
            let names = state.cfg.allPCs.filter { state.heldPCIDs(job).contains($0.id) }.map(state.pcName)
            if names.isEmpty { return "Switch on a PC, then press Start" }
            return (names.count > 1 && job.mode == "animation" ? "Split between \(names.count) PCs" : "Whole job on \(names[0])")
                + " · press Start when you're ready"
        case "done":
            let n = job.files ?? 0
            return job.outputSummary + " ready" + took + when("finished")
        case "failed":
            return (job.error ?? "Render failed – open the Blender log for details")
                + ((job.files ?? 0) > 0 ? " · partial results" : "") + when("stopped")
        case "cancelled":
            return "Cancelled" + ((job.files ?? 0) > 0 ? " · partial results" : "") + when("")
        default:
            return job.state ?? ""
        }
    }

    private var took: String {
        guard let s = job.started, let e = job.ended else { return "" }
        return " · rendered in " + Self.duration(Int(e - s))
    }

    /// " · finished today at 14:32", "… yesterday at 09:05", "… Mon 3 Nov at 22:10".
    private func when(_ verb: String) -> String {
        guard let e = job.ended else { return "" }
        return " · " + (verb.isEmpty ? "" : verb + " ") + Self.stamp(Date(timeIntervalSince1970: e))
    }

    static func stamp(_ d: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "today at " + time }
        if cal.isDateInYesterday(d) { return "yesterday at " + time }
        let sameYear = cal.isDate(d, equalTo: Date(), toGranularity: .year)
        let day = d.formatted(sameYear ? .dateTime.weekday(.abbreviated).day().month(.abbreviated)
                                       : .dateTime.day().month(.abbreviated).year())
        return day + " at " + time
    }

    static func duration(_ secs: Int) -> String {
        secs >= 3600 ? "\(secs / 3600) h \(secs % 3600 / 60) min" : secs >= 60 ? "\(secs / 60) min \(secs % 60) s" : "\(secs) s"
    }

    /// Cycles' "01:23.45" / "1:02:03.40" → "1 min 23 s"; nil when empty.
    static func short(_ cycles: String) -> String? {
        let parts = cycles.split(separator: ":").map { Double($0) ?? 0 }
        guard !parts.isEmpty, !cycles.isEmpty else { return nil }
        let secs = parts.reversed().enumerated().reduce(0.0) { $0 + $1.element * pow(60, Double($1.offset)) }
        return duration(Int(secs.rounded()))
    }
}

// MARK: - Add sheet

struct SetupSheet: View {
    @EnvironmentObject var state: AppState
    @StateObject private var form: Box<JobSetup>
    init(setup: JobSetup) { _form = StateObject(wrappedValue: Box(setup)) }
    private var setup: JobSetup { form.value }
    private var choices: [PCEntry] { state.singlePCs() }
    private var showTarget: Bool { choices.count > 1 }
    private var chosen: [PCEntry] { choices.filter { setup.pcs.contains($0.id) } }
    /// The ticked PCs that can actually share the frames.
    private var sharing: [PCEntry] { chosen.filter { state.canShare($0, blender: setup.info.blender) } }
    private var splitting: Bool { setup.isAnimation && sharing.count >= 2 }

    private func ticked(_ pc: PCEntry) -> Binding<Bool> {
        Binding(get: { setup.pcs.contains(pc.id) },
                set: { on in
                    form.value.pcs.removeAll { $0 == pc.id }
                    if on { form.value.pcs.append(pc.id) }
                })
    }

    /// A still renders on one PC.
    private var onePC: Binding<String> {
        Binding(get: { chosen.first?.id ?? "main" }, set: { form.value.pcs = [$0] })
    }

    private func label(_ pc: PCEntry) -> String {
        var text = state.pcName(pc)
        if state.isOff(pc.id) { text += " (switched off, waits)" }
        else if setup.isAnimation && !state.canShare(pc, blender: setup.info.blender) && state.pcVersions[pc.id] != nil {
            text += " (different Blender, can't share)"
        }
        return text
    }

    private var targetNote: String {
        if chosen.isEmpty { return "Tick at least one PC." }
        if splitting {
            return "Split between \(sharing.count) PCs. This Mac hands out the frames and joins them, so keep it on until the job is done."
        }
        let name = state.pcName(sharing.first ?? chosen[0])
        return "Renders start to finish on \(name), so you can shut this Mac down and download it when you're back."
    }

    var body: some View {
        let i = setup.info
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: 30)).foregroundStyle(Color.accentColor)
                    .frame(width: 52, height: 52)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Name", text: $form.value.name)
                        .textFieldStyle(.plain).font(.title2.weight(.semibold))
                    Text("\(i.engine.capitalized) · \(i.res_x)×\(i.res_y) · \(i.samples) samples · \(i.camera ?? "no camera") · Blender \(i.blender)")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(20)

            if i.camera == nil || !i.missing.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if i.camera == nil {
                        Label("The scene has no active camera, so there's nothing to render.", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                    if !i.missing.isEmpty {
                        Label("Missing on this Mac, so not packed: \(i.missing.joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.callout).padding(.horizontal, 20)
            }

            Form {
                Section {
                    Picker("Render", selection: $form.value.isAnimation) {
                        Text("Still Image").tag(false)
                        Text("Animation").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if setup.isAnimation {
                        Stepper(value: $form.value.start, in: -100000...setup.end) {
                            LabeledContent("First frame", value: "\(setup.start)")
                        }
                        Stepper(value: $form.value.end, in: setup.start...100000) {
                            LabeledContent("Last frame", value: "\(setup.end)")
                        }
                    Toggle("Fast preview", isOn: Binding(get: { setup.fast }, set: { on in
                            form.value.fast = on
                            if on {  // preview size and samples; still adjustable below
                                form.value.pct = min(form.value.pct, JobSetup.fastPct)
                                if i.engine == "CYCLES" { form.value.samples = min(form.value.samples, JobSetup.fastSamples) }
                            }
                        }))
                    } else {
                        Stepper(value: $form.value.frame, in: -100000...100000) {
                            LabeledContent("Frame", value: "\(setup.frame)")
                        }
                    }
                    if showTarget && !setup.isAnimation {
                        Picker("Render on", selection: onePC) {
                            ForEach(choices) { pc in Text(label(pc)).tag(pc.id) }
                        }
                    }
                } footer: {
                    if setup.isAnimation && setup.fast {
                        Text("Every \(JobSetup.fastStep)th frame: \((setup.end - setup.start) / JobSetup.fastStep + 1) of \(setup.end - setup.start + 1) frames, about \(JobSetup.fastStep)× faster. Same look as the final render; the video keeps its length but plays at a lower frame rate.")
                    } else if setup.isAnimation {
                        Text("\(setup.end - setup.start + 1) frames, saved as " + (i.video ? "a video in the file's output format." : "numbered PNG files."))
                    }
                    if showTarget && !setup.isAnimation { Text(targetNote) }
                }
                if showTarget && setup.isAnimation {
                    Section {
                        ForEach(choices) { pc in Toggle(label(pc), isOn: ticked(pc)) }
                    } header: {
                        Text("Render on")
                    } footer: {
                        Text(targetNote)
                    }
                }
                Section {
                    Stepper(value: $form.value.pct, in: 10...400, step: 10) {
                        LabeledContent("Resolution", value: "\(setup.pct)%  ·  \(i.res_x * setup.pct / 100)×\(i.res_y * setup.pct / 100)")
                    }
                    if i.engine == "CYCLES" {
                        Stepper(value: $form.value.samples, in: 1...65536, step: setup.samples >= 512 ? 128 : 16) {
                            LabeledContent("Samples", value: "\(setup.samples)")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: (setup.isAnimation ? 300 : 190)
                   + (!showTarget ? 0 : setup.isAnimation ? 96 + 30 * CGFloat(choices.count) : 70))
            .monospacedDigit()

            HStack {
                Button("Cancel", role: .cancel) { state.discard(setup) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add to Queue") { state.hold(setup) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(setup.name.trimmingCharacters(in: .whitespaces).isEmpty || i.camera == nil || (showTarget && chosen.isEmpty))
            }
            .padding(20)
        }
        .frame(width: 520)
        .animation(.ui, value: setup.isAnimation)
    }
}

// MARK: - Settings window (⌘,)

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var form = Box(Config())
    @StateObject private var loaded = Box(false)
    @StateObject private var addingPC = Box(false)

    var body: some View {
        Form {
            Section {
                ShareToggle(isOn: Binding(get: { form.value.shareThisMac },
                                          set: { form.value.shareThisMac = $0; state.setShareThisMac($0) }))
            }
            Section {
                ForEach(form.value.allPCs) { pc in
                    HStack(spacing: 10) {
                        Circle().fill(state.pcVersions[pc.id] == nil ? Color.red : state.isOff(pc.id) ? .orange : .green)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.pcName(pc))
                            Text(pc.id == "mac" ? "Renders with this Mac's own Blender" : !pc.testDir.isEmpty ? "Test folder"
                                 : pc.isNetwork ? "\(pc.host) · found on the network" : pc.host)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if pc.id != "mac" {
                            Button { form.value.extraPCs.removeAll { $0.id == pc.id } } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Remove this PC")
                        }
                    }
                }
                Button("Add PC…") { addingPC.value = true }
            } header: {
                Text("Render PCs")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Each job waits in the queue until you switch on its PCs and press Start: one PC renders the whole job, two or more split an animation. A split needs this Mac on until it's done; a job on one PC doesn't.")
                    Button("Setting up a new PC? Open the Setup Guide") { state.showGuide = true }.buttonStyle(.link)
                }
            }
            Section("Downloads") {
                LabeledContent("Save renders to") {
                    HStack {
                        Text(form.value.downloadDir).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button("Choose…") { chooseFolder() }
                    }
                }
                Toggle("Download renders automatically when they finish", isOn: $form.value.autoDownload)
            }
            Section {
                Toggle("Keep all computers awake while rendering", isOn: $form.value.keepAwake)
            } header: {
                Text("Power")
            } footer: {
                Text("Stops this Mac and the render PCs sleeping on their own during a render. Screens can still turn off. Shutting a computer down or putting it to sleep by hand still stops it, and a PC that's already asleep can't be reached.")
            }
            Section {
                TextField("Blender on this Mac", text: $form.value.macBlender)
            } header: {
                Text("Advanced")
            } footer: {
                Text("Blender on this Mac packs each file's textures before upload, joins split videos, and renders when This Mac is switched on for a job.")
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $addingPC.value) {
            AddPCView { pc in
                form.value.extraPCs.append(pc)
                state.saveConfig(form.value)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Revert") { form.value = state.cfg }.disabled(form.value == state.cfg)
                Button("Save & Connect") { state.saveConfig(form.value) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(form.value == state.cfg)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
        .frame(width: 520, height: 640)
        .onAppear { if !loaded.value { form.value = state.cfg; loaded.value = true } }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: form.value.downloadDir)
        if panel.runModal() == .OK, let url = panel.url { form.value.downloadDir = url.path }
    }
}

// MARK: - Log

struct LogView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let job: PCJob
    @StateObject private var text = Box("Loading…")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Blender Log").font(.headline)
                Text(job.displayName).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                Text(text.value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(width: 720, height: 480)
        .task { text.value = await state.log(job) }
    }
}

/// Plain observable value holder; stands in for @State, whose macro needs the full Xcode toolchain.
final class Box<T>: ObservableObject {
    @Published var value: T
    init(_ value: T) { self.value = value }
}
