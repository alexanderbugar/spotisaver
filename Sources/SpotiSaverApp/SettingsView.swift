import AppKit
import SpotiSaverCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var model: AppModel
    @Bindable var navigation: SettingsNavigation
    var previewController: FullScreenPreviewController

    @State private var iconAppearance = SystemIconAppearanceObserver()
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var activeHighlightItem: SettingItem?
    @State private var highlightClearTask: Task<Void, Never>?
    @State private var copiedRedirect = false
    @State private var confirmingClearCache = false
    @State private var isDropTargeted = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { navigation.page }, set: { entry in
                if let entry { navigation.selectSidebarPage(entry) }
            })) {
                sidebarGroup(SettingsPage.primaryGroup)
                sidebarGroup(SettingsPage.libraryGroup)
                sidebarGroup(SettingsPage.informationGroup)
            }
            .listStyle(.sidebar)
            .searchable(text: $navigation.query, placement: .sidebar, prompt: "Search Settings")
            .navigationSplitViewColumnWidth(min: 216, ideal: 222, max: 246)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        ControlGroup {
                            Button {
                                navigation.goBack()
                            } label: {
                                Label("Back", systemImage: "chevron.backward")
                            }
                            .disabled(!navigation.canGoBack)
                            .keyboardShortcut("[", modifiers: .command)
                            .accessibilityLabel("Back")
                            .help("Go back")

                            Button {
                                navigation.goForward()
                            } label: {
                                Label("Forward", systemImage: "chevron.forward")
                            }
                            .disabled(!navigation.canGoForward)
                            .keyboardShortcut("]", modifiers: .command)
                            .accessibilityLabel("Forward")
                            .help("Go forward")
                        }
                        .controlGroupStyle(.navigation)
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            previewController.present(config: model.config, manifest: model.manifest)
                        } label: {
                            Label("Preview", systemImage: "play.fill")
                        }
                        .help("Open full-screen preview (press Space to swap tiles, Esc to close)")
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshInstallState()
        }
        .confirmationDialog("Clear cached artwork?", isPresented: $confirmingClearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                model.clearArtworkCache()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Locally cached album covers will be removed. Your Spotify sign-in and imported history index won’t change.")
        }
    }

    private var page: SettingsPage { navigation.page ?? .overview }
    private var query: String { navigation.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var title: String { query.isEmpty ? page.rawValue : "Search Results" }

    private func sidebarGroup(_ entries: [SettingsPage]) -> some View {
        Section {
            ForEach(entries) { entry in
                Button {
                    navigation.selectSidebarPage(entry)
                } label: {
                    Label {
                        Text(entry.rawValue)
                    } icon: {
                        SettingsSidebarIcon(
                            page: entry,
                            selected: navigation.page == entry,
                            appearanceObserver: iconAppearance
                        )
                        .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tag(entry)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        let motionReduced = reduceMotion || MotionPreference.reduced
        let results = query.isEmpty ? [] : SettingsPage.search(query)

        if !query.isEmpty && results.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ScrollViewReader { scrollProxy in
                Form {
                    if !query.isEmpty {
                        searchResultsSections(results)
                    } else {
                        pageBody(for: page, reducedMotion: motionReduced)
                    }
                }
                .scrollPosition($scrollPosition)
                .onChange(of: navigation.page) { _, _ in
                    if navigation.highlightedItem == nil {
                        scrollPosition.scrollTo(edge: .top)
                    }
                }
                .formStyle(.grouped)
                .animation(motionReduced ? nil : .snappy(duration: 0.22, extraBounce: 0), value: model.config.tileStyle)
                .animation(motionReduced ? nil : .snappy(duration: 0.22, extraBounce: 0), value: model.config.sourceMode)
                .animation(motionReduced ? nil : .snappy(duration: 0.22, extraBounce: 0), value: model.isAuthenticated)
                .animation(motionReduced ? nil : .snappy(duration: 0.22, extraBounce: 0), value: model.errorMessage)
                .onAppear {
                    if navigation.highlightedItem != nil {
                        triggerHighlightScroll(with: scrollProxy, reducedMotion: motionReduced)
                    }
                }
                .onChange(of: navigation.highlightToken) { _, _ in
                    triggerHighlightScroll(with: scrollProxy, reducedMotion: motionReduced)
                }
            }
        }
    }

    private func triggerHighlightScroll(with scrollProxy: ScrollViewProxy, reducedMotion: Bool) {
        highlightClearTask?.cancel()
        guard let target = navigation.highlightedItem else {
            activeHighlightItem = nil
            return
        }
        activeHighlightItem = target
        highlightClearTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled else { return }
            if reducedMotion {
                scrollProxy.scrollTo(target, anchor: .center)
            } else {
                withAnimation(.easeInOut(duration: 0.24)) {
                    scrollProxy.scrollTo(target, anchor: .center)
                }
            }
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            activeHighlightItem = nil
        }
    }

    @ViewBuilder
    private func searchResultsSections(_ results: [SettingsSearchResult]) -> some View {
        let grouped = Dictionary(grouping: results, by: \.page)
        let orderedPages = SettingsPage.allCases.filter { grouped[$0] != nil }
        ForEach(orderedPages) { matchedPage in
            let entries = grouped[matchedPage] ?? []
            Section(matchedPage.rawValue) {
                ForEach(entries) { entry in
                    Button {
                        navigation.openSearchResult(entry)
                    } label: {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.item.title)
                                    .foregroundStyle(.primary)
                                if !entry.item.detail.isEmpty {
                                    Text(entry.item.detail)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func pageBody(for activePage: SettingsPage, reducedMotion: Bool) -> some View {
        if let error = model.errorMessage, !error.isEmpty {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Dismiss") {
                        model.errorMessage = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.callout)
                }
                .padding(.vertical, 2)
            }
        }

        switch activePage {
        case .overview:
            overviewPage
        case .appearance:
            appearancePage
        case .musicSource:
            musicSourcePage
        case .historyImport:
            historyImportPage
        case .spotify:
            spotifyPage
        case .about:
            aboutPage
        }
    }

    // MARK: - Live Preview Banner

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                MosaicPreviewView(
                    config: model.config,
                    manifest: model.manifest,
                    swapTrigger: model.previewSwapCounter
                )
                .frame(height: 224)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75)
                }

                HStack(spacing: 6) {
                    if model.manifest.items.isEmpty {
                        Text("Studio Preview · Connect Spotify to load your covers")
                    } else {
                        SpotifyGlyph(size: 13)
                        Text("\(model.manifest.items.count) covers · \(model.manifest.sourceDescription)")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.58), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
                }
                .padding(10)
            }

            HStack(spacing: 10) {
                Button("Swap Tile") {
                    model.triggerPreviewSwap()
                }
                Button("Full-Screen Preview") {
                    previewController.present(config: model.config, manifest: model.manifest)
                }
                Spacer()
                if !model.statusMessage.isEmpty {
                    Text(model.statusMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Overview Page

    @ViewBuilder
    private var overviewPage: some View {
        Section {
            livePreviewCard
        }

        Section("Screen Saver") {
            SettingsRow(title: SettingItem.installSaver.title, detail: installDetail) {
                HStack(spacing: 10) {
                    StatusBadge(tone: installTone, text: installStatusLabel)
                    Button(installButtonTitle) {
                        model.installScreenSaver()
                    }
                }
            }
            .id(SettingItem.installSaver)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .installSaver))

            SettingsRow(title: SettingItem.openSystemSettings.title, detail: "Select SpotiSaver under Wallpaper → Screen Saver → Other.") {
                Button("Open Wallpaper Settings…") {
                    ScreenSaverInstaller.openScreenSaverSettings()
                }
            }
            .id(SettingItem.openSystemSettings)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .openSystemSettings))
        }

        Section("Library & Connection") {
            SettingsRow(
                title: "Spotify connection",
                detail: model.isAuthenticated
                    ? "Signed in as \(model.profile?.displayName ?? model.profile?.id ?? "Spotify user")."
                    : "Sign in with your Spotify Personal app to sync album covers."
            ) {
                HStack(spacing: 10) {
                    StatusBadge(
                        tone: model.isAuthenticated ? .granted : .neutral,
                        text: model.isAuthenticated ? "Connected" : "Not connected"
                    )
                    if !model.isAuthenticated {
                        Button("Set Up Spotify…") {
                            navigation.selectSidebarPage(.spotify)
                        }
                    }
                }
            }

            SettingsRow(
                title: SettingItem.quickSync.title,
                detail: model.manifest.items.isEmpty
                    ? "Active source: \(model.config.sourceMode.title)."
                    : "Active source: \(model.config.sourceMode.title). Cached \(model.cacheFootprint)."
            ) {
                HStack(spacing: 8) {
                    if model.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                    Button("Sync Now") {
                        Task { await model.syncArtwork() }
                    }
                    .disabled(!model.isAuthenticated || model.isSyncing)
                }
            }
            .id(SettingItem.quickSync)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .quickSync))
        }
    }

    private var installTone: StatusTone {
        switch model.installState {
        case .installed: .granted
        case .updateAvailable: .warning
        case .notInstalled: .neutral
        }
    }

    private var installStatusLabel: String {
        switch model.installState {
        case .installed: "Installed"
        case .updateAvailable: "Update ready"
        case .notInstalled: "Not installed"
        }
    }

    private var installButtonTitle: String {
        switch model.installState {
        case .installed: "Reinstall"
        case .updateAvailable: "Update"
        case .notInstalled: "Install"
        }
    }

    private var installDetail: String {
        switch model.installState {
        case .installed: "Installed in ~/Library/Screen Savers/SpotiSaver.saver."
        case .updateAvailable: "A newer SpotiSaver.saver build is ready to install."
        case .notInstalled: "Install SpotiSaver.saver so it appears in macOS Screen Saver settings."
        }
    }

    // MARK: - Appearance Page

    @ViewBuilder
    private var appearancePage: some View {
        Section {
            livePreviewCard
        }

        Section("Tile Style") {
            OptionCardPicker(
                title: SettingItem.tileStyle.title,
                options: TileVisualStyle.allCases,
                selection: $model.config.tileStyle,
                label: \.title,
                symbol: \.symbol
            )
            .id(SettingItem.tileStyle)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .tileStyle))

            SettingsRow(title: SettingItem.rows.title, detail: SettingItem.rows.detail) {
                SettingsSlider(
                    title: SettingItem.rows.title,
                    value: Binding(
                        get: { Double(model.config.rows) },
                        set: { model.config.rows = Int($0.rounded()) }
                    ),
                    range: 2...8,
                    unit: "",
                    fractionDigits: 0,
                    step: 1,
                    defaultValue: 4,
                    leadingLabel: "Large",
                    trailingLabel: "Dense"
                )
            }
            .id(SettingItem.rows)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .rows))

            if model.config.tileStyle == .appleMusicSquircle {
                SettingsRow(title: SettingItem.tileGap.title, detail: SettingItem.tileGap.detail) {
                    SettingsSlider(
                        title: SettingItem.tileGap.title,
                        value: $model.config.tileGap,
                        range: 4...28,
                        unit: " pt",
                        fractionDigits: 0,
                        step: 1,
                        defaultValue: 14
                    )
                }
                .id(SettingItem.tileGap)
                .modifier(SearchHighlightModifier(active: activeHighlightItem == .tileGap))

                SettingsRow(title: SettingItem.cornerRadius.title, detail: SettingItem.cornerRadius.detail) {
                    SettingsSlider(
                        title: SettingItem.cornerRadius.title,
                        value: Binding(
                            get: { model.config.cornerRadiusRatio * 100 },
                            set: { model.config.cornerRadiusRatio = $0 / 100 }
                        ),
                        range: 6...28,
                        unit: "%",
                        fractionDigits: 0,
                        step: 1,
                        defaultValue: 16
                    )
                }
                .id(SettingItem.cornerRadius)
                .modifier(SearchHighlightModifier(active: activeHighlightItem == .cornerRadius))

                SettingsRow(title: SettingItem.subtleBorder.title, detail: SettingItem.subtleBorder.detail) {
                    Toggle(SettingItem.subtleBorder.title, isOn: $model.config.showSubtleBorder)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                .id(SettingItem.subtleBorder)
                .modifier(SearchHighlightModifier(active: activeHighlightItem == .subtleBorder))
            }
        }

        Section("Backdrop") {
            SettingsRow(title: SettingItem.backgroundStyle.title, detail: SettingItem.backgroundStyle.detail) {
                Picker(SettingItem.backgroundStyle.title, selection: $model.config.backgroundStyle) {
                    ForEach(MosaicBackgroundStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
            }
            .id(SettingItem.backgroundStyle)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .backgroundStyle))
        }

        Section("Motion") {
            OptionCardPicker(
                title: SettingItem.motionStyle.title,
                options: TileMotionStyle.allCases,
                selection: $model.config.motionStyle,
                label: \.title,
                symbol: \.symbol
            )
            .id(SettingItem.motionStyle)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .motionStyle))

            SettingsRow(title: SettingItem.swapInterval.title, detail: SettingItem.swapInterval.detail) {
                SettingsSlider(
                    title: SettingItem.swapInterval.title,
                    value: $model.config.swapInterval,
                    range: 1.5...12.0,
                    unit: " s",
                    fractionDigits: 1,
                    step: 0.5,
                    defaultValue: 4.2,
                    leadingLabel: "Lively",
                    trailingLabel: "Calm"
                )
            }
            .id(SettingItem.swapInterval)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .swapInterval))

            SettingsRow(title: SettingItem.springEnergy.title, detail: SettingItem.springEnergy.detail) {
                SettingsSlider(
                    title: SettingItem.springEnergy.title,
                    value: $model.config.springEnergy,
                    range: 0.6...1.5,
                    unit: "×",
                    fractionDigits: 2,
                    step: 0.05,
                    defaultValue: 1.0,
                    leadingLabel: "Floaty",
                    trailingLabel: "Snappy"
                )
            }
            .id(SettingItem.springEnergy)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .springEnergy))

            SettingsRow(title: "Reset appearance", detail: "Return tile shape, spacing, and motion to their defaults.") {
                Button("Reset Defaults") {
                    model.resetAppearanceDefaults()
                }
            }
        }
    }

    // MARK: - Music Source Page

    @ViewBuilder
    private var musicSourcePage: some View {
        Section {
            OptionCardPicker(
                title: SettingItem.sourceMode.title,
                options: MusicSourceMode.allCases,
                selection: $model.config.sourceMode,
                label: \.shortTitle,
                symbol: \.symbol
            )
            .id(SettingItem.sourceMode)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .sourceMode))

            Text(model.config.sourceMode.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        } header: {
            Text("Active Source")
        }

        if model.config.sourceMode == .topSongs || (model.config.sourceMode == .combined && model.config.includeTopSongsInMix) {
            Section("Top Songs") {
                SettingsRow(title: SettingItem.topSongsRange.title, detail: SettingItem.topSongsRange.detail) {
                    Picker(SettingItem.topSongsRange.title, selection: $model.config.topSongsTimeRange) {
                        ForEach(SpotifyTimeRange.allCases) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                }
                .id(SettingItem.topSongsRange)
                .modifier(SearchHighlightModifier(active: activeHighlightItem == .topSongsRange))
            }
        }

        if model.config.sourceMode == .combined {
            Section("Combined Mix Ingredients") {
                SettingsRow(title: "All-Time History", detail: model.historyIndex == nil ? "Import Spotify history JSON files to include." : "Include ranked albums from your imported history.") {
                    Toggle("All-Time History", isOn: $model.config.includeHistoryInMix)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                SettingsRow(title: "Top Songs", detail: "Include your recent Spotify Top Songs.") {
                    Toggle("Top Songs", isOn: $model.config.includeTopSongsInMix)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                SettingsRow(title: "Saved Albums", detail: "Include albums saved in your Spotify library.") {
                    Toggle("Saved Albums", isOn: $model.config.includeSavedAlbumsInMix)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                SettingsRow(title: "Liked Songs", detail: "Include unique album covers from your Liked Songs.") {
                    Toggle("Liked Songs", isOn: $model.config.includeLikedSongsInMix)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }

        Section {
            SettingsRow(title: SettingItem.maxAlbums.title, detail: "Keeps your cache lean and treats Spotify’s Personal tier quota gently.") {
                SettingsSlider(
                    title: SettingItem.maxAlbums.title,
                    value: Binding(
                        get: { Double(model.config.maxAlbums) },
                        set: { model.config.maxAlbums = Int($0.rounded()) }
                    ),
                    range: 24...240,
                    unit: "",
                    fractionDigits: 0,
                    step: 12,
                    defaultValue: 120
                )
            }
            .id(SettingItem.maxAlbums)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .maxAlbums))

            SettingsRow(title: SettingItem.backgroundRefresh.title, detail: SettingItem.backgroundRefresh.detail) {
                Picker(SettingItem.backgroundRefresh.title, selection: Binding(
                    get: { model.config.backgroundRefresh },
                    set: { model.setBackgroundRefresh($0) }
                )) {
                    ForEach(BackgroundRefreshSchedule.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
            }
            .id(SettingItem.backgroundRefresh)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .backgroundRefresh))

            SettingsRow(
                title: "Refresh mosaic",
                detail: model.manifest.items.isEmpty
                    ? "No covers cached yet."
                    : "Last synced \(model.manifest.updatedAt.formatted(date: .abbreviated, time: .shortened)) (\(model.manifest.items.count) covers)."
            ) {
                HStack(spacing: 8) {
                    if model.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                    Button("Sync Now") {
                        Task { await model.syncArtwork() }
                    }
                    .disabled(!model.isAuthenticated || model.isSyncing)
                }
            }
        } header: {
            Text("Sync & Quota")
        } footer: {
            HStack(spacing: 6) {
                SpotifyGlyph(size: 13)
                Text("Album artwork and metadata provided by Spotify.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - History Import Page

    @ViewBuilder
    private var historyImportPage: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "doc.badge.arrow.up")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
                Text("Drop Spotify Extended Streaming History JSON files or folder here")
                    .font(.headline)
                Text("Look for files named Streaming_History_Audio_*.json from your Spotify Privacy Settings export. Everything is parsed locally on your Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                HStack(spacing: 10) {
                    Button("Choose Files or Folder…") {
                        openHistoryFilePicker()
                    }
                    .disabled(model.isImporting)
                    if model.isImporting {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.025))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.primary.opacity(0.12),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDroppedProviders(providers)
                return true
            }
            .id(SettingItem.importJSON)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .importJSON))
        } header: {
            Text("Extended Streaming History")
        }

        if let index = model.historyIndex {
            Section("Imported Summary") {
                SettingsRow(title: "Streams analyzed", detail: "From \(index.fileCount) file\(index.fileCount == 1 ? "" : "s") imported \(index.importedAt.formatted(date: .abbreviated, time: .shortened)).") {
                    Text("\(index.qualifyingStreams.formatted()) listens")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                SettingsRow(title: "Ranked catalog", detail: "Stored locally to rank your lifetime top covers.") {
                    Text("\(index.topAlbums.count) albums · \(index.topTracks.count) songs")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let first = index.earliestTimestamp?.prefix(10), let last = index.latestTimestamp?.prefix(10) {
                    SettingsRow(title: "Date span", detail: "") {
                        Text("\(first) to \(last)")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }

        Section("Ranking Options") {
            SettingsRow(title: SettingItem.historyGrouping.title, detail: SettingItem.historyGrouping.detail) {
                Picker(SettingItem.historyGrouping.title, selection: $model.config.historyGrouping) {
                    ForEach(HistoryGrouping.allCases) { group in
                        Text(group.title).tag(group)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
            }
            .id(SettingItem.historyGrouping)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .historyGrouping))

            SettingsRow(title: SettingItem.historyRanking.title, detail: SettingItem.historyRanking.detail) {
                Picker(SettingItem.historyRanking.title, selection: $model.config.historyRanking) {
                    ForEach(HistoryRankingMetric.allCases) { metric in
                        Text(metric.title).tag(metric)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
            }
            .id(SettingItem.historyRanking)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .historyRanking))

            SettingsRow(title: SettingItem.minimumPlaySeconds.title, detail: SettingItem.minimumPlaySeconds.detail) {
                SettingsSlider(
                    title: SettingItem.minimumPlaySeconds.title,
                    value: Binding(
                        get: { Double(model.config.minimumPlaySeconds) },
                        set: { model.config.minimumPlaySeconds = Int($0.rounded()) }
                    ),
                    range: 0...90,
                    unit: " s",
                    fractionDigits: 0,
                    step: 5,
                    defaultValue: 30
                )
            }
            .id(SettingItem.minimumPlaySeconds)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .minimumPlaySeconds))
        }
    }

    // MARK: - Spotify Page

    @ViewBuilder
    private var spotifyPage: some View {
        Section {
            SettingsRow(
                title: SettingItem.spotifyClientID.title,
                detail: "Found in your app’s Settings at developer.spotify.com/dashboard. No Client Secret is needed because SpotiSaver uses PKCE."
            ) {
                TextField("Paste Client ID", text: $model.config.spotifyClientID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 260)
            }
            .id(SettingItem.spotifyClientID)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .spotifyClientID))

            SettingsRow(
                title: SettingItem.redirectURI.title,
                detail: "Add this exact URI under Redirect URIs in your Spotify Developer Dashboard app settings."
            ) {
                HStack(spacing: 8) {
                    Text(SpotiSaverConfig.defaultRedirectURI)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button(copiedRedirect ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SpotiSaverConfig.defaultRedirectURI, forType: .string)
                        copiedRedirect = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.6))
                            copiedRedirect = false
                        }
                    }
                }
            }
            .id(SettingItem.redirectURI)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .redirectURI))

            SettingsRow(
                title: SettingItem.spotifySignIn.title,
                detail: spotifyConnectionDetail
            ) {
                HStack(spacing: 10) {
                    StatusBadge(
                        tone: model.quotaExceeded ? .warning : (model.isAuthenticated ? .granted : .neutral),
                        text: model.quotaExceeded ? "Quota paused" : (model.isAuthenticated ? "Connected" : "Signed out")
                    )
                    if model.isSigningIn {
                        Button("Cancel") {
                            model.cancelSignIn()
                        }
                    } else if model.isAuthenticated {
                        Button("Sign Out", role: .destructive) {
                            model.signOutSpotify()
                        }
                    } else {
                        Button("Sign In with Spotify…") {
                            model.signInWithSpotify()
                        }
                        .disabled(model.config.spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .id(SettingItem.spotifySignIn)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .spotifySignIn))
        } header: {
            HStack(spacing: 6) {
                SpotifyGlyph(size: 14)
                Text("Personal App (PKCE)")
            }
        } footer: {
            Text("Personal tier apps require Spotify Premium on the app owner’s account and request only user-top-read and user-library-read scopes. Tokens are stored in your macOS Keychain.")
        }

        Section("Dashboard Setup") {
            SettingsRow(title: "Spotify Developer Dashboard", detail: "Open your dashboard to confirm your app’s Web API tier and add the Redirect URI above.") {
                Button("Open Dashboard…") {
                    if let url = URL(string: "https://developer.spotify.com/dashboard") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private var spotifyConnectionDetail: String {
        if model.isSigningIn {
            return "Finish authorizing in your browser."
        }
        if model.isAuthenticated {
            if let name = model.profile?.displayName ?? model.profile?.id {
                let tier = model.profile?.product.map { " (\($0.capitalized))" } ?? ""
                return "Signed in as \(name)\(tier)."
            }
            return "Signed in with macOS Keychain tokens."
        }
        return "Sign in using Authorization Code with PKCE."
    }

    // MARK: - About Page

    @ViewBuilder
    private var aboutPage: some View {
        Section {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(nsColor: NSColor(srgbRed: 0.14, green: 0.76, blue: 0.36, alpha: 1)),
                                     Color(nsColor: NSColor(srgbRed: 0.06, green: 0.44, blue: 0.24, alpha: 1))],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text("SpotiSaver")
                        .font(.title3.weight(.semibold))
                    Text("Native macOS album mosaic screen saver for Spotify and Extended Streaming History.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }

        Section("Storage") {
            SettingsRow(title: SettingItem.clearCache.title, detail: "Currently storing \(model.cacheFootprint) for offline screen saver playback.") {
                Button("Clear Cache…", role: .destructive) {
                    confirmingClearCache = true
                }
                .disabled(model.manifest.items.isEmpty)
            }
            .id(SettingItem.clearCache)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .clearCache))
        }

        Section("Privacy & Attribution") {
            SettingsRow(
                title: SettingItem.privacyNote.title,
                detail: "Your listening history JSONs are parsed entirely on your Mac. SpotiSaver caches only the album artwork strictly needed for the screen saver and talks directly to Spotify’s Web API."
            ) {
                HStack(spacing: 6) {
                    SpotifyGlyph(size: 16)
                    Text("Spotify")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .id(SettingItem.privacyNote)
            .modifier(SearchHighlightModifier(active: activeHighlightItem == .privacyNote))
        }
    }

    // MARK: - Helpers

    private func openHistoryFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "Select Spotify Extended Streaming History"
        panel.message = "Choose one or more Streaming_History_Audio_*.json files or the folder containing them."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.json]

        if panel.runModal() == .OK {
            model.importHistoryFiles(panel.urls)
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) {
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url: URL = await withCheckedContinuation({ continuation in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        continuation.resume(returning: url)
                    }
                }) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                await MainActor.run {
                    model.importHistoryFiles(urls)
                }
            }
        }
    }
}
