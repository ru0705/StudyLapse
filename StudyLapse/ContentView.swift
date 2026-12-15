//
//  ContentView.swift
//  StudyLapse
//
//  Created by クボタ on 2026/06/08.
//

import SwiftUI
import Combine
import SwiftData
import AVFoundation
import AVKit
import UIKit
import Photos
import AuthenticationServices
import WebRTC
import Charts

struct ContentView: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var isShowingStartSheet = false
    @AppStorage("didCompleteStudyLapseOnboarding") private var didCompleteOnboarding = false
    @AppStorage("didOfferStudyLapseLogin") private var didOfferLogin = false
    @AppStorage("didAcknowledgePrivacyNotice") private var didAcknowledgePrivacyNotice = false
    @State private var isShowingOnboarding = false
    @State private var isShowingLoginPrompt = false
    @State private var isShowingPrivacyNotice = false
    @State private var hasCompletedLaunchAnimation = false
    @StateObject private var cameraRecorder = CameraRecorder()

    var body: some View {
        Group {
            if store.isRestoringCloudSession || !hasCompletedLaunchAnimation {
                LaunchLoadingScreen {
                    guard !hasCompletedLaunchAnimation else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        hasCompletedLaunchAnimation = true
                    }
                }
            } else {
                ZStack(alignment: .bottom) {
                    AppBackground()
                        .ignoresSafeArea()

                    NavigationStack {
                        HomeScreen(
                            startStudy: {
                                // A call owns its own capture screen. Never reuse the solo
                                // recording flow while a friend-study session is active.
                                guard store.activeSession?.mode != .withFriends else { return }
                                isShowingStartSheet = true
                            },
                            activeStudyAction: {
                                guard store.activeSession?.mode == .solo else { return }
                                isShowingStartSheet = true
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Keep presentation state independent from the persisted active
                        // session. A derived binding could evaluate false during restoration
                        // on device, leaving the study-start button without a destination.
                        .fullScreenCover(isPresented: $isShowingStartSheet) {
                            StudyFlowSheet(cameraRecorder: cameraRecorder)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .ignoresSafeArea()
                        }
                    }
                }
            }
        }
        .task {
            await store.restoreCloudSession()
            if store.activeSession?.mode == .solo {
                isShowingStartSheet = true
            }
            if !didCompleteOnboarding {
                isShowingOnboarding = true
            } else if !didOfferLogin && !store.hasAuthenticatedCloudSession {
                isShowingLoginPrompt = true
            } else if !didAcknowledgePrivacyNotice {
                isShowingPrivacyNotice = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            Task {
                await store.updateAppPresence(isForeground: phase == .active)
            }
            guard phase == .background,
                  let activeSession = store.activeSession,
                  activeSession.mode == .solo,
                  activeSession.pausedAt == nil else {
                return
            }
            store.pauseActiveSession()
            cameraRecorder.pauseRecordingForBackground()
        }
        .sheet(item: Binding(
            get: { store.incomingCall },
            set: { _ in }
        )) { invite in
            IncomingStudyCallSheet(invite: invite)
                .presentationDetents([.medium])
        }
        .fullScreenCover(item: Binding(
            get: { store.activeCall },
            set: { _ in }
        )) { invite in
            StudyCallScreen(invite: invite)
        }
        .fullScreenCover(isPresented: $isShowingOnboarding) {
            OnboardingTutorialScreen {
                didCompleteOnboarding = true
                isShowingOnboarding = false
                if !didOfferLogin && !store.hasAuthenticatedCloudSession {
                    isShowingLoginPrompt = true
                } else if !didAcknowledgePrivacyNotice {
                    isShowingPrivacyNotice = true
                }
            }
        }
        .sheet(isPresented: $isShowingLoginPrompt) {
            OnboardingLoginPrompt {
                didOfferLogin = true
                isShowingLoginPrompt = false
                if !didAcknowledgePrivacyNotice {
                    isShowingPrivacyNotice = true
                }
            }
            .presentationDetents([.medium])
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $isShowingPrivacyNotice) {
            InitialPrivacyNoticeSheet {
                didAcknowledgePrivacyNotice = true
                isShowingPrivacyNotice = false
            }
            .interactiveDismissDisabled()
        }
    }
}

private struct LaunchLoadingScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let finished: () -> Void

    var body: some View {
        ZStack {
            StudyTheme.pageBackground.ignoresSafeArea()

            if reduceMotion {
                Text("StudyLapse")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .onAppear {
                        Task { @MainActor in finished() }
                    }
            } else {
                StudyLapseCoreAnimationLogo(
                    speed: 1.15,
                    scale: 0.9,
                    color: .label,
                    onWordmarkReady: finished
                )
                .frame(width: 310, height: 110)
            }
        }
        .accessibilityLabel("StudyLapse を読み込み中")
    }
}

private struct OnboardingTutorialScreen: View {
    private struct Page: Identifiable {
        let id: Int
        let symbol: String
        let title: String
        let message: String
        let videoStart: Double
        let videoEnd: Double
    }

    private let pages = [
        Page(id: 0, symbol: "sparkles", title: "StudyLapseへようこそ", message: "家での勉強を記録して、毎日の頑張りを残そう。", videoStart: 0, videoEnd: 13.5),
        Page(id: 1, symbol: "video.fill", title: "まずは勉強を始める", message: "カメラで勉強の様子をタイムラプスとして記録できます。", videoStart: 13.5, videoEnd: 27),
        Page(id: 2, symbol: "person.2.fill", title: "友達と一緒に集中", message: "フレンドとの勉強通話で、同じ自習室にいる感覚を作ります。", videoStart: 27, videoEnd: 40.5),
        Page(id: 3, symbol: "calendar", title: "努力を振り返る", message: "カレンダーとログで勉強時間や動画をいつでも見返せます。", videoStart: 40.5, videoEnd: 54)
    ]

    @State private var currentPage = 0
    let complete: () -> Void

    var body: some View {
        ZStack {
            StudyTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("スキップ", action: complete)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(18)
                }

                TabView(selection: $currentPage) {
                    ForEach(pages) { page in
                        VStack(spacing: 24) {
                            OnboardingVideoView(start: page.videoStart, end: page.videoEnd)
                                .frame(maxWidth: 250)
                                .aspectRatio(9.0 / 19.5, contentMode: .fit)
                                .accessibilityLabel("\(page.title)の紹介動画")

                            VStack(spacing: 12) {
                                Text(page.title)
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                Text(page.message)
                                    .font(.system(size: 16, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .lineSpacing(4)
                            }
                            .padding(.horizontal, 34)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(page.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button {
                    if currentPage == pages.count - 1 {
                        complete()
                    } else {
                        withAnimation { currentPage += 1 }
                    }
                } label: {
                    Text(currentPage == pages.count - 1 ? "はじめる" : "次へ")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 17)
                        .background(StudyTheme.accent, in: Capsule())
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 34)
            }
        }
        .interactiveDismissDisabled()
    }
}

private struct OnboardingVideoView: View {
    let start: Double
    let end: Double
    @State private var player = AVPlayer(url: Bundle.main.url(forResource: "OnboardingSource", withExtension: "mp4")!)
    @State private var timeObserver: Any?

    var body: some View {
        VideoPlayer(player: player)
            .disabled(true)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(Color.black.opacity(0.82), lineWidth: 8)
            }
            .overlay(alignment: .top) {
                Capsule()
                    .fill(Color.black.opacity(0.9))
                    .frame(width: 74, height: 18)
                    .padding(.top, 9)
            }
            .shadow(color: .black.opacity(0.2), radius: 18, y: 9)
            .onAppear {
                player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
                player.play()
                timeObserver = player.addPeriodicTimeObserver(
                    forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                    queue: .main
                ) { time in
                    guard time.seconds >= end else { return }
                    player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
                    player.play()
                }
            }
            .onDisappear {
                player.pause()
                if let timeObserver {
                    player.removeTimeObserver(timeObserver)
                }
                timeObserver = nil
            }
    }
}

private struct OnboardingLoginPrompt: View {
    @Environment(StudyStore.self) private var store
    let finish: () -> Void
    @State private var isSigningIn = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 58, weight: .medium))
                .foregroundStyle(StudyTheme.accent)
                .frame(width: 112, height: 112)
                .background(StudyTheme.accent.opacity(0.12), in: Circle())

            VStack(spacing: 10) {
                Text("フレンド機能をはじめよう")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                Text("Appleでサインインすると、勉強記録を同期したり、友達と一緒に勉強できます。ログインはあとからでもできます。")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            .padding(.horizontal, 24)

            SignInWithAppleButton(.signIn) { request in
                isSigningIn = true
                request.requestedScopes = [.fullName, .email]
            } onCompletion: { result in
                guard case let .success(authorization) = result,
                      let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                      let tokenData = credential.identityToken,
                      let token = String(data: tokenData, encoding: .utf8) else {
                    isSigningIn = false
                    return
                }
                Task {
                    await store.authenticateCloudAccount(idToken: token)
                    isSigningIn = false
                    finish()
                }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 50)
            .padding(.horizontal, 28)
            .disabled(isSigningIn)

            Button("あとで") {
                finish()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(.top, 12)
        .padding(.bottom, 20)
    }
}

private enum HomeDestination: Hashable {
    case calendar
    case notifications
    case profile
}

private struct InitialPrivacyNoticeSheet: View {
    let acknowledge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(StudyTheme.accent)

            Text("撮影とプライバシーについて")
                .font(.system(size: 25, weight: .bold, design: .rounded))

            Text("StudyLapseは13歳以上を対象に、勉強中の映像を記録します。動画の初期公開範囲は「自分のみ」です。")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                PrivacyNoticeRow(
                    symbol: "camera.viewfinder",
                    text: "本人以外の顔や個人情報、学校名が映らない場所で撮影してください。"
                )
                PrivacyNoticeRow(
                    symbol: "lock.fill",
                    text: "投稿時に「自分のみ」または「フレンド」を選べます。一般公開はありません。"
                )
                PrivacyNoticeRow(
                    symbol: "person.badge.minus",
                    text: "フレンド解除や記録削除をすると、相手のログからすぐに見えなくなります。"
                )
            }

            Spacer()

            Button("確認しました", action: acknowledge)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(StudyTheme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(24)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

private struct PrivacyNoticeRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 20)
                .padding(.top, 2)
            Text(text)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.primary)
    }
}

private struct HomeScreen: View {
    @Environment(StudyStore.self) private var store
    let startStudy: () -> Void
    var activeStudyAction: (() -> Void)? = nil
    @Namespace private var zoomNamespace
    var callService: StudyCallService? = nil
    var callPeerName = "フレンド"
    var resumeCall: (() -> Void)? = nil
    @State private var selectedFriend: FriendProfile?
    @State private var isConfirmingSoloStart = false
    @AppStorage("didSeeStudyStartHint") private var didSeeStudyStartHint = false
    @State private var isShowingStudyStartHint = false
    @State private var isRefreshing = false

    private var isShowingCallPictureInPicture: Bool {
        callService != nil && resumeCall != nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if !isShowingCallPictureInPicture,
                       let activeStudyAction,
                       store.activeSession != nil || store.activeCall?.status == "accepted" {
                        Button(action: activeStudyAction) {
                            Label(
                                store.activeCall?.status == "accepted" ? "通話に戻る" : "勉強に戻る",
                                systemImage: store.activeCall?.status == "accepted" ? "phone.fill" : "timer"
                            )
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(StudyTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    if store.isCloudSyncEnabled {
                        OnlineFriendsCarousel(
                            onSelect: { friend in selectedFriend = friend },
                            onStartSolo: { isConfirmingSoloStart = true },
                            isLoading: store.isLoadingFriends
                        )
                    }

                    if store.isCloudSyncEnabled {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("みんなのLog")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                Spacer()
                                if store.isLoadingFeed {
                                    ProgressView()
                                        .controlSize(.small)
                                        .accessibilityLabel("みんなのLogを読み込み中")
                                }
                            }

                            LogSectionFrame {
                            if store.isLoadingFeed {
                                ProgressView()
                                    .frame(maxWidth: .infinity, minHeight: 150)
                                    .accessibilityLabel("みんなのLogを読み込み中")
                            } else if store.feedSessions.isEmpty {
                                EmptyCard(
                                    title: "まだ勉強記録がありません",
                                    message: "下の + ボタンから最初の勉強を始めると、ここにログが残ります。"
                                )
                            } else {
                                let visibleSessions = Array(store.feedSessions.prefix(6))
                                LazyVGrid(
                                    columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2),
                                    spacing: 12
                                ) {
                                    ForEach(visibleSessions) { item in
                                        FeedLogRow(item: item)
                                    }
                                }
                            }
                            }
                        }
                    }
                    else if store.hasAuthenticatedCloudSession, let cloudError = store.cloudErrorMessage {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("みんなのLog")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                            LogSectionFrame {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("クラウド機能を一時停止中", systemImage: "exclamationmark.icloud")
                                        .font(.headline)
                                        .foregroundStyle(.orange)
                                    Text(cloudError)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Text("端末内の記録と勉強タイマーはそのまま利用できます。")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("みんなのLog")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                            LogSectionFrame {
                                EmptyCard(
                                    title: "まだ勉強記録がありません",
                                    message: "ログインすると、フレンドの記録をここで見られます。アカウントなしでも、あなたの記録と動画はこの端末に保存されます。",
                                    footer: "ログインするとフレンドと共有できます"
                                )
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 14) {

                        HStack {
                            Text("わたしのLog")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                            Spacer()
                            Text("\(store.sessions.count)件")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }

                        LogSectionFrame {
                            VStack(spacing: 12) {
                                if store.sessions.isEmpty {
                                    EmptyCard(
                                        title: "まだ記録がありません",
                                        message: "勉強を始めると、ログインしていなくてもここに記録が残ります。"
                                    )
                                } else {
                                    let ownSessions = Array(store.sessions
                                        .sorted { $0.startedAt > $1.startedAt }
                                        .prefix(6))
                                    LazyVGrid(
                                        columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2),
                                        spacing: 12
                                    ) {
                                        ForEach(ownSessions) { session in
                                            LogRow(session: session, layout: .grid)
                                        }
                                    }

                                    NavigationLink {
                                        AllMyLogsScreen()
                                    } label: {
                                        Text("すべて表示")
                                            .font(.system(size: 15, weight: .bold, design: .rounded))
                                            .foregroundStyle(.secondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 88)
                .padding(.bottom, 112)
            }
            .refreshable {
                await refreshHome()
            }

            HomeHeader(
                zoomNamespace: zoomNamespace
            )

            if !isShowingCallPictureInPicture {
                Button { isConfirmingSoloStart = true } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                        .background(StudyTheme.accent, in: Circle())
                        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("勉強を始める")
                .padding(.trailing, 22)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }

            if let callService, let resumeCall {
                InAppCallPictureInPicture(
                    callService: callService,
                    peerName: callPeerName,
                    resumeCall: resumeCall
                )
                .padding(.trailing, 20)
                .padding(.bottom, 96)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if isShowingStudyStartHint {
                Button {
                    didSeeStudyStartHint = true
                    withAnimation { isShowingStudyStartHint = false }
                } label: {
                    Text("ここから一人で勉強を始められます")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("勉強開始の案内を閉じる")
                .padding(.trailing, 22)
                .padding(.bottom, 94)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .background(StudyTheme.backgroundColor.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if !didSeeStudyStartHint {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                withAnimation { isShowingStudyStartHint = true }
            }
        }
        .confirmationDialog("勉強を開始しますか？", isPresented: $isConfirmingSoloStart, titleVisibility: .visible) {
            Button("撮影を開始") {
                startSoloStudy()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("開始するとタイムラプス撮影と勉強時間の記録が始まります。")
        }
        .confirmationDialog(
            selectedFriend.map { "\($0.name)さんに通話しますか？" } ?? "通話しますか？",
            isPresented: Binding(
                get: { selectedFriend != nil },
                set: { if !$0 { selectedFriend = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("勉強通話を開始") {
                guard let selectedFriend else { return }
                Task { await store.startCall(with: selectedFriend) }
                self.selectedFriend = nil
            }
            Button("キャンセル", role: .cancel) { selectedFriend = nil }
        } message: {
            Text("音声とカメラを使って、一緒に勉強できます。")
        }
    }

    @MainActor
    private func refreshHome() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await store.refreshHomeData()
    }

    private func startSoloStudy() {
        guard store.startSession(
            subject: "",
            memo: "",
            mode: .solo,
            friendName: "",
            focusAnalysisEnabled: false
        ) else { return }
        startStudy()
    }
}

private struct AllMyLogsScreen: View {
    @Environment(StudyStore.self) private var store

    private var sessions: [StudySession] {
        store.sessions.sorted { $0.startedAt > $1.startedAt }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2),
                spacing: 12
            ) {
                ForEach(sessions) { session in
                    LogRow(session: session, layout: .grid)
                }
            }
            .padding(22)
        }
        .navigationTitle("わたしのLog")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LogSectionFrame<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.gray.opacity(0.38), lineWidth: 0.5)
            }
    }
}
private struct OnlineFriendsCarousel: View {
    @Environment(StudyStore.self) private var store
    let onSelect: (FriendProfile) -> Void
    let onStartSolo: () -> Void
    let isLoading: Bool

    private var friends: [FriendProfile] {
        store.friends
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("フレンド")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
            }

            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 82)
                        .accessibilityLabel("フレンドを読み込み中")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                    if let profile = store.cloudProfile {
                        Button(action: onStartSolo) {
                            VStack(spacing: 7) {
                                ZStack(alignment: .bottomTrailing) {
                                    ProfileAvatar(emoji: profile.avatarEmoji, color: profile.avatarColor)
                                        .frame(width: 58, height: 58)
                                    Circle()
                                        .fill(store.studyStatus.badgeColor.opacity(store.studyStatus == .offline ? 0.55 : 1))
                                        .frame(width: 15, height: 15)
                                        .overlay(Circle().stroke(.white, lineWidth: 3))
                                }
                                Text(profile.displayName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(store.todayStudyHoursText)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 76)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("一人で勉強を始める")
                    }

                    ForEach(friends) { friend in
                        Button { onSelect(friend) } label: {
                            VStack(spacing: 7) {
                                ZStack(alignment: .bottomTrailing) {
                                    ProfileAvatar(emoji: friend.avatarEmoji, color: friend.avatarColor)
                                        .frame(width: 58, height: 58)
                                    Circle()
                                        .fill(friend.studyStatus.badgeColor.opacity(friend.studyStatus == .offline ? 0.55 : 1))
                                        .frame(width: 15, height: 15)
                                        .overlay(Circle().stroke(.white, lineWidth: 3))
                                }
                                Text(friend.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(friend.todayStudyTimeText)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 76)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(friend.name)さん、\(friend.studyStatus.title)")
                    }
                        }
                        .padding(.horizontal, 2)
                    }
                }
            }
        }
        .padding(16)
        .cardStyle()
    }
}

private struct IncomingStudyCallSheet: View {
    @Environment(StudyStore.self) private var store
    let invite: CloudCallInvite

    private var caller: FriendProfile? {
        store.friends.first { $0.id == invite.callerUserId }
    }

    var body: some View {
        VStack(spacing: 22) {
            ProfileAvatar(emoji: caller?.avatarEmoji ?? ProfileAvatarEmoji.defaultValue)
                .frame(width: 92, height: 92)
            VStack(spacing: 6) {
                Text("\(caller?.name ?? "フレンド")さんから勉強通話")
                    .font(.title3.weight(.bold))
                Text("カメラとマイクを使って一緒に勉強します")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 18) {
                Button(role: .destructive) {
                    Task { await store.declineIncomingCall() }
                } label: {
                    Label("拒否", systemImage: "phone.down.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await store.answerIncomingCall() }
                } label: {
                    Label("応答", systemImage: "phone.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(StudyTheme.defaultAccent)
            }
        }
        .padding(26)
    }
}

private struct StudyCallScreen: View {
    @Environment(StudyStore.self) private var store
    let invite: CloudCallInvite
    @StateObject private var callService = StudyCallService()
    @State private var stableInvite: CloudCallInvite
    @State private var hasStartedConnection = false
    @State private var didStartCallSession = false
    @State private var isSavingCallRecording = false
    @State private var isShowingFinishSheet = false
    @State private var finalMemo = ""
    @State private var finalSubject = ""
    @State private var finalVisibility: StudyLogVisibility = .privateOnly
    @State private var callCompletionMessage: String?
    @State private var isShowingHome = false

    init(invite: CloudCallInvite) {
        self.invite = invite
        _stableInvite = State(initialValue: invite)
    }

    private var peer: FriendProfile? {
        let peerID = currentInvite.callerUserId == store.cloudProfile?.id ? currentInvite.calleeUserId : currentInvite.callerUserId
        return store.friends.first { $0.id == peerID }
    }

    private var currentInvite: CloudCallInvite { stableInvite }

    var body: some View {
        Group {
            if isShowingHome {
                NavigationStack {
                    HomeScreen(
                        startStudy: { isShowingHome = false },
                        activeStudyAction: { isShowingHome = false },
                        callService: callService,
                        callPeerName: peer?.name ?? "フレンド",
                        resumeCall: { isShowingHome = false }
                    )
                }
            } else {
                ZStack {
            Color(red: 0.08, green: 0.08, blue: 0.09)
            .ignoresSafeArea()

            VStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    WebRTCVideoView(track: callService.remoteVideoTrack)
                        .background(Color.black.opacity(0.35))
                        .overlay {
                            if isConnecting {
                                ProgressView()
                                    .tint(.white)
                            }
                        }

                    WebRTCVideoView(track: callService.localVideoTrack, mirrored: true)
                        .frame(width: 118, height: 164)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.7), lineWidth: 1))
                        .padding(20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    Button { isShowingHome = true } label: {
                        Image(systemName: "house.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.35), in: Circle())
                    }
                    .accessibilityLabel("ホーム")
                    .padding(16)
                }

                VStack(spacing: 8) {
                    Text(peer?.name ?? "フレンド")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(callStatusText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))

                    if case .failed = callService.state {
                        HStack(spacing: 12) {
                            Button {
                                retryCall()
                            } label: {
                                Label("再試行", systemImage: "arrow.clockwise")
                                    .frame(minWidth: 120)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudyTheme.defaultAccent)

                            Button(role: .destructive) {
                                endCall()
                            } label: {
                                Label("終了", systemImage: "xmark")
                                    .frame(minWidth: 100)
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                    }

                    HStack(spacing: 16) {
                        HStack(spacing: 0) {
                            Button { callService.toggleMute() } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: callService.isMuted ? "mic.slash.fill" : "mic.fill")
                                        .frame(width: 48, height: 48)
                                        .background(callService.isMuted ? StudyTheme.accent.opacity(0.8) : .white.opacity(0.18), in: Circle())
                                    Text(callService.isMuted ? "ミュート中" : "ミュート")
                                        .font(.caption2.weight(.bold))
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(callService.isMuted ? "マイクをオン" : "マイクをミュート")

                            Button { callService.switchCamera() } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                                        .frame(width: 48, height: 48)
                                        .background(.white.opacity(0.18), in: Circle())
                                    Text("反転")
                                        .font(.caption2.weight(.bold))
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .disabled(callService.isSwitchingCamera)
                            .opacity(callService.isSwitchingCamera ? 0.45 : 1)
                            .accessibilityLabel("内側と外側のカメラを切り替える")

                            Button { callService.toggleCameraSending() } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: callService.isCameraSending ? "video.fill" : "video.slash.fill")
                                        .frame(width: 48, height: 48)
                                        .background(callService.isCameraSending ? .white.opacity(0.18) : StudyTheme.accent.opacity(0.8), in: Circle())
                                    Text(callService.isCameraSending ? "カメラを止める" : "カメラを付ける")
                                        .font(.caption2.weight(.bold))
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(callService.isCameraSending ? "カメラを止める" : "カメラを付ける")
                        }
                        .frame(maxWidth: .infinity)

                        Button(role: .destructive) {
                            endCall()
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .frame(width: 56, height: 56)
                                .background(.red, in: Circle())
                        }
                        .accessibilityLabel("通話を終了")
                    }
                    .foregroundStyle(.white)
                }
                .padding(.vertical, 20)
            }
        }
            }
        }
        .interactiveDismissDisabled()
        .task(id: store.activeCall?.status) {
            let activeInvite = store.activeCall ?? stableInvite
            guard activeInvite.status == "accepted", !hasStartedConnection else { return }
            guard let userID = store.cloudProfile?.id else { return }
            stableInvite = activeInvite
            hasStartedConnection = true
            await callService.connect(invite: activeInvite, localUserID: userID)
            if callService.state == .connected {
                startCallSessionAndRecording()
            }
        }
        .onChange(of: callService.state) { _, state in
            switch state {
            case .connected:
                startCallSessionAndRecording()
            case .failed(let message):
                Task { await store.markActiveCallFailed(reason: message) }
            default:
                break
            }
        }
        .onChange(of: store.activeCall?.status) { _, status in
            guard ["ended", "failed"].contains(status), didStartCallSession else { return }
            if let completedInvite = store.activeCall {
                callCompletionMessage = store.callCompletionMessage(for: completedInvite)
            }
            endCall()
        }
        .sheet(isPresented: $isShowingFinishSheet) {
            FinishStudySheet(
                memo: $finalMemo,
                subject: $finalSubject,
                visibility: $finalVisibility,
                isSaving: $isSavingCallRecording,
                completionMessage: callCompletionMessage,
                saveAction: saveCallSession,
                cancelAction: { isShowingFinishSheet = false }
            )
            .presentationDetents([.fraction(0.72)])
            .presentationDragIndicator(.visible)
        }
        .onDisappear {
            Task { await callService.end() }
        }
    }

    private var callStatusText: String {
        switch callService.state {
        case .idle: return "通話を準備中"
        case .subscribing: return "安全な通話チャンネルに接続しています"
        case .waitingForPeer: return "相手の接続を待っています"
        case .negotiating: return "通話の接続情報を交換しています"
        case .connectingMedia: return "映像と音声を接続しています"
        case .connected: return "接続中"
        case .failed(let message): return message
        }
    }

    private var isConnecting: Bool {
        switch callService.state {
        case .subscribing, .waitingForPeer, .negotiating, .connectingMedia:
            true
        default:
            false
        }
    }

    private func retryCall() {
        guard case .failed = callService.state else { return }
        Task {
            guard let userID = store.cloudProfile?.id else { return }
            await callService.reconnect(invite: stableInvite, localUserID: userID)
        }
    }

    private func endCall() {
        guard didStartCallSession else {
            Task {
                await callService.end()
                await store.endCall()
            }
            return
        }

        guard !isSavingCallRecording else { return }
        isSavingCallRecording = true
        callService.stopTimelapseRecording { result in
            Task {
                // Stop signaling before the invite changes to ended, otherwise the
                // private Realtime channel correctly rejects post-call messages.
                await callService.end()
                if case .success(let url) = result {
                    store.attachRecordingToActiveSession(fileName: url.lastPathComponent)
                }
                finalSubject = store.activeSession?.subject ?? ""
                finalMemo = StudyMemoInputRule.restricted(store.activeSession?.memo ?? "")
                isSavingCallRecording = false
                isShowingFinishSheet = true
            }
        }
    }

    private func startCallSessionAndRecording() {
        guard !didStartCallSession else { return }
        guard store.startSession(
            subject: "未分類",
            memo: "",
            mode: .withFriends,
            friendName: peer?.name ?? "フレンド"
        ) else {
            return
        }
        didStartCallSession = true
        Task { await store.beginCallStudyStatus() }
        callService.startTimelapseRecording()
    }

    private func saveCallSession() {
        guard !isSavingCallRecording else { return }
        isSavingCallRecording = true
        let memo = StudyMemoInputRule.restricted(finalMemo).trimmingCharacters(in: .whitespacesAndNewlines)
        store.endActiveSession(
            updatedMemo: memo.isEmpty ? nil : memo,
            updatedSubject: finalSubject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未分類" : finalSubject,
            visibility: finalVisibility
        )
        Task {
            await callService.end()
            await store.endCall()
        }
    }
}

private struct WebRTCVideoView: UIViewRepresentable {
    let track: RTCVideoTrack
    var mirrored = false

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView()
        view.videoContentMode = .scaleAspectFill
        track.add(view)
        context.coordinator.track = track
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        if context.coordinator.track !== track {
            context.coordinator.track?.remove(view)
            track.add(view)
            context.coordinator.track = track
        }
        view.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.track?.remove(view)
    }

    final class Coordinator {
        var track: RTCVideoTrack?
    }
}

private struct HomeHeader: View {
    let zoomNamespace: Namespace.ID

    var body: some View {
        HStack(spacing: 8) {
            Text("StudyLapse")
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)

            Spacer()

            NavigationLink {
                NotificationsDestinationScreen()
                    .navigationTransition(.zoom(sourceID: HomeDestination.notifications, in: zoomNamespace))
            } label: {
                HomeHeaderIcon(systemImage: "bell", accessibilityLabel: "通知")
                    .matchedTransitionSource(id: HomeDestination.notifications, in: zoomNamespace)
            }
            .buttonStyle(.plain)

            NavigationLink {
                CalendarDestinationScreen()
                    .navigationTransition(.zoom(sourceID: HomeDestination.calendar, in: zoomNamespace))
            } label: {
                HomeHeaderIcon(systemImage: "calendar", accessibilityLabel: "カレンダー")
                    .matchedTransitionSource(id: HomeDestination.calendar, in: zoomNamespace)
            }
            .buttonStyle(.plain)

            NavigationLink {
                ProfileDestinationScreen()
                    .navigationTransition(.zoom(sourceID: HomeDestination.profile, in: zoomNamespace))
            } label: {
                HomeHeaderIcon(systemImage: "person", accessibilityLabel: "マイページ")
                    .matchedTransitionSource(id: HomeDestination.profile, in: zoomNamespace)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 10)
        .background(.regularMaterial)
    }
}

private struct HomeHeaderIcon: View {
    let systemImage: String
    let accessibilityLabel: String

    var body: some View {
        Image(systemName: systemImage)
            .imageScale(.medium)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.75))
            .frame(width: 40, height: 40)
            .background(StudyTheme.controlBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel(accessibilityLabel)
    }
}

private struct DestinationCheckButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "checkmark")
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 52, height: 52)
                .background(StudyTheme.controlBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityLabel("閉じる")
    }
}

private struct DestinationHeader: View {
    let title: String
    var subtitle: String? = nil
    var helpAction: (() -> Void)? = nil

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)

                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if let helpAction {
                Button(action: helpAction) {
                    Image(systemName: "questionmark.circle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .background(StudyTheme.controlBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("カレンダーの使い方")
            }

            DestinationCheckButton()
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.regularMaterial)
    }
}

private struct CalendarDestinationScreen: View {
    @AppStorage("didSeeCalendarGuide") private var didSeeCalendarGuide = false
    @State private var isShowingCalendarGuide = false

    var body: some View {
        ZStack(alignment: .top) {
            CalendarScreen(scrollToInitialPositionTrigger: 0)
                .padding(.top, 94)

            DestinationHeader(
                title: "カレンダー",
                subtitle: Date.now.formatted(.dateTime.year().month()),
                helpAction: { isShowingCalendarGuide = true }
            )
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task {
            guard !didSeeCalendarGuide else { return }
            isShowingCalendarGuide = true
        }
        .sheet(isPresented: $isShowingCalendarGuide) {
            CalendarGuideSheet {
                didSeeCalendarGuide = true
                isShowingCalendarGuide = false
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct CalendarGuideSheet: View {
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(StudyTheme.accent, in: Circle())
                Text("カレンダーの使い方")
                    .font(.title2.weight(.bold))
            }

            CalendarGuideRow(
                systemImage: "hand.tap",
                title: "日付をタップ",
                message: "その日の勉強時間・科目・ログ一覧を確認できます。"
            )
            CalendarGuideRow(
                systemImage: "arrow.up.left.and.arrow.down.right",
                title: "二本指で拡大",
                message: "日付の中にあるタイムラプス動画を見つけやすくできます。"
            )
            CalendarGuideRow(
                systemImage: "play.rectangle.fill",
                title: "動画をタップ",
                message: "タイムラプスを再生できます。再生中は左右スワイプで他の記録も見られます。"
            )

            Button("わかった", action: close)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(StudyTheme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(24)
        .presentationBackground(StudyTheme.pageBackground)
    }
}

private struct CalendarGuideRow: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(StudyTheme.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline.weight(.bold))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ProfileDestinationScreen: View {
    var body: some View {
        ZStack(alignment: .top) {
            ProfileScreen()
                .padding(.top, 68)

            DestinationHeader(title: "マイページ")
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
    }
}

private struct NotificationsDestinationScreen: View {
    @Environment(StudyStore.self) private var store

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if store.inAppNotifications.isEmpty {
                    ContentUnavailableView(
                        "通知はありません",
                        systemImage: "bell",
                        description: Text("いいね、連続記録、通話の着信がここに表示されます。")
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(store.inAppNotifications) { notification in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(notification.body)
                                        .font(.system(size: 16, weight: .medium, design: .rounded))
                                        .foregroundStyle(.primary)
                                    Text(notification.createdAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 16)

                                Divider()
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 72)
                        .padding(.bottom, 28)
                    }
                }
            }
            .padding(.top, store.inAppNotifications.isEmpty ? 68 : 0)

            DestinationHeader(title: "通知")
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task { await store.refreshInAppNotifications() }
    }
}

private struct CalendarScreen: View {
    @Environment(StudyStore.self) private var store
    let scrollToInitialPositionTrigger: Int
    @State private var presentedDate: CalendarDateSelection?
    @State private var playbackPlaylist: VideoPlaybackPlaylist?
    @State private var memories: [ScrollCalendarMemory] = []

    private var memoryTaskID: String {
        store.sessions
            .map { "\($0.id.uuidString)-\($0.recordingFileName ?? "none")-\($0.remoteVideoPath ?? "none")" }
            .joined(separator: "|")
    }

    private var placeholderMemories: [ScrollCalendarMemory] {
        store.sessions.compactMap { session in
            guard let videoURL = store.recordingURL(for: session) else { return nil }
            return ScrollCalendarMemory(id: session.id, date: session.startedAt, image: nil, videoURL: videoURL)
        }
    }

    private var displayedMemories: [ScrollCalendarMemory] {
        memories.isEmpty ? placeholderMemories : memories
    }

    var body: some View {
        ScrollCalendarView(
            memories: displayedMemories,
            calendar: Calendar.studyCalendar,
            earliestDate: store.calendarStartDate,
            initialDate: Date(),
            initialMode: .calendar,
            videoPlaybackConfiguration: .init(
                maxSimultaneousMemoryVideos: 4,
                maxSimultaneousCalendarVideos: 2
            ),
            onSelectMemory: { memory in
                let dayItems = displayedMemories
                    .compactMap { item -> VideoPlaybackItem? in
                        guard let session = store.sessions.first(where: { $0.id == item.id }), let videoURL = item.videoURL else { return nil }
                        return VideoPlaybackItem(session: session, videoURL: videoURL)
                    }
                guard !dayItems.isEmpty else { return }
                playbackPlaylist = VideoPlaybackPlaylist(items: dayItems, initialItemID: memory.id)
            },
            onSelectDate: { date in
                guard playbackPlaylist == nil else { return }
                presentedDate = CalendarDateSelection(date: date)
            }
        )
        .id(scrollToInitialPositionTrigger)
        .background(StudyTheme.pageBackground)
        .ignoresSafeArea(edges: .bottom)
        .task(id: memoryTaskID) {
            await loadCalendarMemories()
        }
        .sheet(item: $presentedDate) { selection in
            CalendarDayDetailSheet(date: selection.date)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $playbackPlaylist) { playlist in
            VideoPlaybackGallery(items: playlist.items, initialItemID: playlist.initialItemID)
        }
    }

    @MainActor
    private func loadCalendarMemories() async {
        let sourceSessions = store.sessions
            .filter { store.recordingURL(for: $0) != nil }
            .sorted { $0.startedAt < $1.startedAt }

        let thumbnailResults = await withTaskGroup(of: (Int, UUID, Date, URL, UIImage?).self,
                                                   returning: [(Int, UUID, Date, URL, UIImage?)].self) { group in
            for (index, session) in sourceSessions.enumerated() {
                guard let videoURL = store.recordingURL(for: session) else { continue }
                let sessionID = session.id
                let sessionDate = session.startedAt
                group.addTask {
                    let image = await VideoThumbnailGenerator.generate(
                        url: videoURL,
                        cropAspectRatio: StudyMediaLayout.calendarCellThumbnailAspectRatio
                    )
                    return (index, sessionID, sessionDate, videoURL, image)
                }
            }

            var results: [(Int, UUID, Date, URL, UIImage?)] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled else { return }
        memories = thumbnailResults.map { _, id, date, videoURL, image in
            ScrollCalendarMemory(id: id, date: date, image: image, videoURL: videoURL)
        }
    }
}

private struct VideoPlaybackPlaylist: Identifiable {
    let items: [VideoPlaybackItem]
    let initialItemID: UUID

    var id: UUID { initialItemID }
}

private struct CalendarDateSelection: Identifiable {
    let id: Date
    let date: Date

    init(date: Date) {
        self.id = date
        self.date = date
    }
}

private struct FocusSessionScreen: View {
    @Environment(StudyStore.self) private var store
    @ObservedObject var cameraRecorder: CameraRecorder
    let openStartSheet: () -> Void
    let returnHome: () -> Void
    @State private var finalMemo = ""
    @State private var finalSubject = ""
    @State private var finalVisibility: StudyLogVisibility = .privateOnly
    @State private var pendingEndAfterRecording = false
    @State private var isShowingFinishSheet = false
    @State private var isFinishingSession = false
    @State private var isShowingResumePrompt = false

    var body: some View {
        Group {
            if let activeSession = store.activeSession, activeSession.mode == .solo {
                SoloFocusCaptureScreen(
                    activeSession: activeSession,
                    recorder: cameraRecorder,
                    finishTapped: {
                        openFinishSheet()
                    },
                    returnHomeTapped: returnHome
                )
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        if let activeSession = store.activeSession {
                            HStack {
                                Image(systemName: "timer")
                                Spacer()
                                LiveTimerText(startedAt: activeSession.startedAt)
                                Spacer()
                                Text(activeSession.mode.shortLabel)
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.82), in: Capsule())
                            }
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 22)

                            VStack(spacing: 10) {
                                GroupStudyCaptureCard(friendName: activeSession.friendName)

                                SessionStatusCard(
                                    title: activeSession.subject,
                                    subtitle: "\(activeSession.friendName) と勉強中",
                                    color: Color(red: 0.58, green: 0.43, blue: 0.24)
                                )

                                SessionStatusCard(
                                    title: "今日のメモ",
                                    subtitle: activeSession.memo.isEmpty ? "メモはまだありません" : activeSession.memo,
                                    color: Color(red: 0.43, green: 0.31, blue: 0.2)
                                )
                            }
                            .padding(.horizontal, 22)

                            VStack(spacing: 12) {
                                StudyMemoTextField(
                                    placeholder: "終わる前にメモを追記（1行10文字まで）",
                                    text: $finalMemo,
                                    horizontalPadding: 18,
                                    verticalPadding: 16,
                                    backgroundColor: Color.white.opacity(0.9)
                                )

                                Button {
                                    openFinishSheet()
                                } label: {
                                    Text("勉強を終了して保存")
                                        .font(.system(size: 18, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 18)
                                        .background(
                                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                                .fill(Color(red: 0.97, green: 0.47, blue: 0.62))
                                        )
                                }
                            }
                            .padding(.horizontal, 22)

                        } else {
                            Spacer(minLength: 40)

                            VStack(spacing: 18) {
                                Image(systemName: "book.closed.circle.fill")
                                    .font(.system(size: 62))
                                    .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))

                                Text("まだ勉強は始まっていません")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))

                                Text("下の + ボタンか、この画面のボタンから科目とメモを入れて勉強を開始できます。")
                                    .font(.system(size: 16, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)

                                Button {
                                    openStartSheet()
                                } label: {
                                    Label("勉強を始める", systemImage: "plus")
                                        .font(.system(size: 18, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 24)
                                        .padding(.vertical, 16)
                                        .background(
                                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                                .fill(Color(red: 0.97, green: 0.47, blue: 0.62))
                                        )
                                }
                            }
                            .padding(28)
                            .cardStyle()
                            .padding(.horizontal, 22)

                            Spacer(minLength: 40)
                        }
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 36)
                }
            }
        }
        .sheet(isPresented: $isShowingFinishSheet) {
            FinishStudySheet(
                memo: $finalMemo,
                subject: $finalSubject,
                visibility: $finalVisibility,
                isSaving: $isFinishingSession,
                saveAction: {
                    finishCurrentSession()
                },
                cancelAction: {
                    isShowingFinishSheet = false
                }
            )
            .presentationDetents([.fraction(0.72)])
            .presentationDragIndicator(.visible)
        }
        .task(id: store.activeSession?.id) {
            guard let activeSession = store.activeSession else {
                cameraRecorder.stopSession()
                return
            }

            if activeSession.mode == .solo {
                if activeSession.pausedAt == nil {
                    cameraRecorder.prepare(shouldAutoStartRecording: true)
                } else {
                    cameraRecorder.stopSession()
                }
            } else {
                cameraRecorder.stopSession()
            }
        }
        .task(id: store.activeSession?.pausedAt) {
            isShowingResumePrompt = store.activeSession?.mode == .solo && store.activeSession?.pausedAt != nil
        }
        .alert("勉強を再開しますか？", isPresented: $isShowingResumePrompt) {
            Button("あとで", role: .cancel) {}
            Button("再開する") {
                store.resumeActiveSession()
                cameraRecorder.prepare(shouldAutoStartRecording: true)
            }
        } message: {
            Text("アプリを閉じている間は録画と勉強時間を一時停止しました。")
        }
    }

    private func finishCurrentSession() {
        guard !isFinishingSession else { return }
        isFinishingSession = true

        if store.activeSession?.mode == .solo {
            pendingEndAfterRecording = true
            stopRecordingAndStore()
        } else {
            finishSession()
        }
    }

    private func openFinishSheet() {
        finalSubject = store.activeSession?.subject ?? ""
        finalVisibility = .privateOnly
        isShowingFinishSheet = true
    }

    private func stopRecordingAndStore() {
        cameraRecorder.stopRecording { result in
            switch result {
            case .success(let url):
                store.attachRecordingToActiveSession(fileName: url.lastPathComponent)
                if pendingEndAfterRecording {
                    finishSession()
                }
            case .failure:
                // The camera can finish asynchronously before the UI receives its state update.
                // Do not leave the study flow stuck; the study log can still be saved without media.
                pendingEndAfterRecording = false
                finishSession()
            }
        }
    }

    private func finishSession() {
        let memo = StudyMemoInputRule.restricted(finalMemo).trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = finalSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        store.endActiveSession(
            updatedMemo: memo.isEmpty ? nil : memo,
            updatedSubject: subject.isEmpty ? "未分類" : subject,
            visibility: finalVisibility
        )
        finalMemo = ""
        finalSubject = ""
        finalVisibility = .privateOnly
        pendingEndAfterRecording = false
        isFinishingSession = false
        isShowingFinishSheet = false
    }

}

private struct FriendsScreen: View {
    @Environment(StudyStore.self) private var store
    @State private var friendCode = ""
    @State private var friendPendingRemoval: FriendProfile?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                Text("フレンド管理")
                    .font(.system(size: 28, weight: .bold, design: .rounded))

                if let profile = store.cloudProfile {
                    MyFriendPresenceCard(profile: profile, status: store.studyStatus)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("招待コードで追加")
                        .font(.headline)
                    TextField("招待コード", text: $friendCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button("フレンド申請を送る") {
                        Task {
                            _ = await store.sendFriendRequest(friendCode: friendCode)
                            friendCode = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.97, green: 0.47, blue: 0.62))
                    .disabled(friendCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(16)
                .cardStyle()

                if !store.friendRequests.isEmpty {
                    Text("届いた申請")
                        .font(.headline)
                    ForEach(store.friendRequests) { request in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(request.sender?.displayName ?? "フレンド申請")
                                    .font(.headline)
                                if let bio = request.sender?.grade, !bio.isEmpty {
                                    Text(bio)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("拒否") { Task { await store.respondToFriendRequest(request, accept: false) } }
                                .buttonStyle(.bordered)
                            Button("承認") { Task { await store.respondToFriendRequest(request, accept: true) } }
                                .buttonStyle(.borderedProminent)
                                .tint(Color(red: 0.97, green: 0.47, blue: 0.62))
                        }
                        .padding(16)
                        .cardStyle()
                    }
                }

                Text("フレンド")
                    .font(.headline)
                if store.friends.isEmpty {
                    ContentUnavailableView("まだフレンドはいません", systemImage: "person.2", description: Text("招待コードを入力して申請を送りましょう。"))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.friends) { friend in
                            FriendRow(friend: friend) {
                                friendPendingRemoval = friend
                            }
                            if friend.id != store.friends.last?.id { Divider().padding(.leading, 76) }
                        }
                    }
                    .cardStyle()
                }

                if let message = store.friendOperationMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 22)
        }
        .task { await store.refreshFriendData() }
        .refreshable { await store.refreshFriendData() }
        .confirmationDialog(
            friendPendingRemoval.map { "\($0.name)さんとのフレンド関係を解除しますか？" } ?? "フレンドを解除しますか？",
            isPresented: Binding(
                get: { friendPendingRemoval != nil },
                set: { if !$0 { friendPendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("フレンドを解除", role: .destructive) {
                guard let friend = friendPendingRemoval else { return }
                Task { _ = await store.removeFriend(friend) }
                friendPendingRemoval = nil
            }
        } message: {
            Text("解除すると、お互いのフレンド公開ログはすぐに表示されなくなります。すでに端末へ保存した動画は消せません。")
        }
    }
}

private struct MyFriendPresenceCard: View {
    let profile: CloudProfile
    let status: FriendStudyStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("フレンドに見えるあなた")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                ProfileAvatar(emoji: profile.avatarEmoji, color: profile.avatarColor)
                    .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 5) {
                    Text(profile.displayName)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    if !profile.grade.isEmpty {
                        Text(profile.grade)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(status.badgeColor.opacity(status == .offline ? 0.55 : 1))
                            .frame(width: 9, height: 9)
                        Text(status.title)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(status.badgeColor)
                    }
                }

                Spacer()
            }
        }
        .padding(16)
        .cardStyle()
    }
}

private struct ProfileScreen: View {
    @Environment(StudyStore.self) private var store
    @State private var displayName = ""
    @State private var grade = ""
    @State private var isEditingProfile = false
    @State private var isEditingAvatar = false
    @State private var isCopied = false
    @State private var isManagingSubjects = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                if let profile = store.cloudProfile {
                    Button { isEditingAvatar = true } label: {
                        ProfileAvatar(emoji: profile.avatarEmoji, color: profile.avatarColor)
                            .frame(width: 104, height: 104)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("プロフィールアイコンを編集")
                    .accessibilityHint("タップして絵文字を変更")

                    VStack(spacing: 4) {
                        Text(profile.displayName)
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                        if !profile.grade.isEmpty {
                            Text(profile.grade)
                                .font(.system(size: 16, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button("プロフィールを編集") { isEditingProfile = true }
                        .buttonStyle(.bordered)
                } else {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 84))
                        .foregroundStyle(StudyTheme.defaultAccent)
                    VStack(spacing: 6) {
                        Text("プロフィールを設定しましょう")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("Appleでサインインすると、名前と一言プロフィールを設定できます。")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }

                HStack(spacing: 10) {
                    ProfileStreakBadgeCard(
                        snapshot: store.streakSnapshot,
                        accentColor: (ProfileThemeColor(rawValue: store.profileThemeColor) ?? .rose).accentColor
                    )
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        StatCard(title: "今日の勉強時間", value: store.todayStudyHoursText)
                    }
                    StatCard(title: "最長連続記録", value: "\(store.streakSnapshot.bestDays)日")
                }

                WeeklySubjectChart(slices: store.weeklySubjectSlices) {
                    isManagingSubjects = true
                }

                if store.cloudProfile != nil {
                    StudyStatusPicker(selectedStatus: store.studyStatus) { status in
                        Task { await store.setStudyStatus(status) }
                    }
                    .disabled(store.isCallStatusLocked)
                }

                if store.cloudProfile == nil {
                    CloudAccountSection(displayName: $displayName, grade: $grade)
                    NavigationLink {
                        PrivacyAndDataScreen()
                    } label: {
                        Label("プライバシーとデータ", systemImage: "hand.raised.fill")
                            .frame(maxWidth: .infinity)
                            .padding(16)
                    }
                    .buttonStyle(.bordered)
                }

                if let profile = store.cloudProfile {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("あなたの招待コード")
                                    .font(.headline)
                                Text(profile.friendCode)
                                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                            }
                            Spacer()
                            Button(isCopied ? "コピー済み" : "コピー") {
                                UIPasteboard.general.string = profile.friendCode
                                withAnimation(.easeOut(duration: 0.18)) { isCopied = true }
                                Task {
                                    try? await Task.sleep(for: .seconds(1.2))
                                    withAnimation(.easeIn(duration: 0.18)) { isCopied = false }
                                }
                            }
                                .buttonStyle(.bordered)
                                .opacity(isCopied ? 0.45 : 1)
                        }
                        Divider()
                        Label("クラウド同期中", systemImage: "checkmark.icloud.fill")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.18, green: 0.50, blue: 0.37))
                        Text("記録と動画はこのアカウントに同期されています。")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                        StudyReminderSettingsRow()
                        NavigationLink {
                            FriendsScreen()
                        } label: {
                            Label("フレンドを管理", systemImage: "person.2.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudyTheme.accent)

                        NavigationLink {
                            PrivacyAndDataScreen()
                        } label: {
                            Label("プライバシーとデータ", systemImage: "hand.raised.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                    }
                    .padding(16)
                    .cardStyle()
                }

                VStack(spacing: 0) {
                    ProfileRow(icon: "book.closed", title: "記録した科目", value: "\(Set(store.sessions.map(\.subject)).count)教科")
                    Divider().padding(.leading, 54)
                    ProfileRow(icon: "clock", title: "総セッション数", value: "\(store.sessions.count)回")
                    Divider().padding(.leading, 54)
                    ProfileRow(icon: "person.2", title: "フレンド", value: "\(store.friends.count)人")
                }
                .cardStyle()
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 36)
        }
        .task { await store.refreshFriendData() }
        .sheet(isPresented: $isEditingProfile) {
            ProfileEditorSheet(
                displayName: store.cloudProfile?.displayName ?? "",
                grade: store.cloudProfile?.grade ?? "",
                avatarEmoji: store.cloudProfile?.avatarEmoji ?? ProfileAvatarEmoji.defaultValue,
                avatarColor: store.cloudProfile?.avatarColor ?? ProfileAvatarColor.rose.rawValue,
                themeColor: store.profileThemeColor
            )
        }
        .sheet(isPresented: $isEditingAvatar) {
            if let profile = store.cloudProfile {
                AvatarEmojiEditorSheet(profile: profile)
            }
        }
        .sheet(isPresented: $isManagingSubjects) {
            SubjectManagementSheet()
        }
    }
}

private struct WeeklySubjectChart: View {
    @Environment(StudyStore.self) private var store
    let slices: [WeeklySubjectSlice]
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今週の科目別学習時間")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                Button(action: onEdit) {
                    Image(systemName: "ellipsis")
                        .font(.headline.weight(.bold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("科目を編集")
            }

            if slices.isEmpty {
                ContentUnavailableView("今週の記録はまだありません", systemImage: "chart.pie")
                    .frame(height: 170)
            } else {
                Chart(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    SectorMark(
                        angle: .value("学習時間", slice.totalTime),
                        innerRadius: .ratio(0.62),
                        angularInset: 2
                    )
                    .foregroundStyle(slice.subject == "その他" ? Color.gray : store.subjectColor(for: slice.subject))
                    .cornerRadius(4)
                }
                .chartLegend(.hidden)
                .frame(height: 180)
                .overlay {
                    VStack(spacing: 2) {
                        Text("今週")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(slices.reduce(0) { $0 + $1.totalTime }.durationText)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                        HStack(spacing: 8) {
                            Circle().fill(slice.subject == "その他" ? Color.gray : store.subjectColor(for: slice.subject)).frame(width: 8, height: 8)
                            Text(slice.subject)
                            Spacer()
                            Text(slice.totalTime.durationText)
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                    }
                }
            }
        }
        .padding(16)
        .cardStyle()
    }
}

private struct StudyReminderSettingsRow: View {
    @Environment(StudyStore.self) private var store
    @State private var message: String?
    @AppStorage("studyReminderEnabled") private var isEnabled = false

    var body: some View {
        HStack {
            HStack {
                Label("帰宅後リマインドを設定", systemImage: "bell.badge")
                Spacer()
            }
            Toggle("帰宅後リマインド", isOn: Binding(
                get: { isEnabled },
                set: { requestedValue in
                    Task {
                        let enabled = await store.setDailyStudyReminder(enabled: requestedValue)
                        isEnabled = enabled ? requestedValue : false
                        message = enabled
                            ? (requestedValue ? "毎日18:00に通知します。" : "帰宅後リマインドをオフにしました。")
                            : "通知を許可すると、帰宅後リマインドを設定できます。"
                    }
                }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 3)
        if let message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SubjectEditTarget: Identifiable {
    let id: String
}

private struct SubjectManagementSheet: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSubject: SubjectEditTarget?
    @State private var isAddingSubject = false

    var body: some View {
        NavigationStack {
            List {
                Section("科目と色") {
                    ForEach(store.availableSubjects, id: \.self) { subject in
                        Button {
                            selectedSubject = SubjectEditTarget(id: subject)
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(store.subjectColor(for: subject))
                                    .frame(width: 12, height: 12)
                                Text(subject)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("科目を編集")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("追加", systemImage: "plus") {
                        isAddingSubject = true
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
            .sheet(item: $selectedSubject) { target in
                SubjectEditorSheet(subject: target.id)
            }
            .sheet(isPresented: $isAddingSubject) {
                AddSubjectSheet { name, color in
                    Task { await store.addCustomSubject(name, color: color) }
                }
            }
        }
    }
}

private struct SubjectEditorSheet: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subject: String
    @State private var name: String
    @State private var color: String
    @State private var didLoadColor = false

    init(subject: String) {
        self.subject = subject
        _name = State(initialValue: subject)
        _color = State(initialValue: SubjectColor.blue.rawValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("科目名") {
                    TextField("科目名", text: $name)
                }
                Section("色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
                        ForEach(SubjectColor.selectableCases, id: \.rawValue) { item in
                            Button { color = item.rawValue } label: {
                                Circle()
                                    .fill(item.color)
                                    .frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(color == item.rawValue ? Color.primary : .clear, lineWidth: 2.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle("科目を編集")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.updateSubject(subject, name: name, color: color)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            guard !didLoadColor else { return }
            color = storeColorName(for: subject)
            didLoadColor = true
        }
    }

    private func storeColorName(for subject: String) -> String {
        if let value = store.subjectColors[subject], SubjectColor(rawValue: value) != nil {
            return value
        }
        switch subject {
        case "国語": return SubjectColor.rose.rawValue
        case "数学": return SubjectColor.blue.rawValue
        case "英語": return SubjectColor.purple.rawValue
        default: return SubjectColor.blue.rawValue
        }
    }
}

private struct AvatarEmojiEditorSheet: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let profile: CloudProfile
    @State private var emoji: String
    @State private var avatarColor: String
    @FocusState private var isFocused: Bool

    init(profile: CloudProfile) {
        self.profile = profile
        _emoji = State(initialValue: ProfileAvatarEmoji.normalized(profile.avatarEmoji))
        _avatarColor = State(initialValue: ProfileAvatarColor.normalized(profile.avatarColor))
    }

    var body: some View {
        NavigationStack {
            Form {
                AvatarEditorFields(emoji: $emoji, avatarColor: $avatarColor, isFocused: $isFocused)
            }
            .navigationTitle("アイコンを変更")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            await store.updateCloudProfile(
                                displayName: profile.displayName,
                                grade: profile.grade,
                                avatarEmoji: emoji,
                                avatarColor: avatarColor,
                                themeColor: store.profileThemeColor
                            )
                            dismiss()
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ProfileAvatar: View {
    let emoji: String
    var color: String = ProfileAvatarColor.rose.rawValue

    var body: some View {
        GeometryReader { proxy in
            Circle()
                .fill(ProfileAvatarPalette.color(for: color))
                .overlay {
                    Text(ProfileAvatarEmoji.normalized(emoji))
                        .font(.system(size: max(18, proxy.size.width * 0.58)))
                }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

private enum ProfileAvatarPalette {
    static func color(for rawValue: String) -> Color {
        switch ProfileAvatarColor(rawValue: rawValue) ?? .rose {
        case .rose: return Color(red: 1.0, green: 0.74, blue: 0.79)
        case .peach: return Color(red: 1.0, green: 0.82, blue: 0.68)
        case .sun: return Color(red: 1.0, green: 0.91, blue: 0.62)
        case .mint: return Color(red: 0.68, green: 0.91, blue: 0.79)
        case .sky: return Color(red: 0.69, green: 0.88, blue: 1.0)
        case .lavender: return Color(red: 0.83, green: 0.77, blue: 1.0)
        }
    }
}

private enum ProfileThemePalette {
    static func color(for rawValue: String) -> Color {
        switch ProfileThemeColor(rawValue: rawValue) ?? .rose {
        case .rose: return Color(red: 1.0, green: 0.93, blue: 0.95)
        case .peach: return Color(red: 1.0, green: 0.94, blue: 0.88)
        case .sky: return Color(red: 0.89, green: 0.96, blue: 1.0)
        case .sun: return Color(red: 1.0, green: 0.97, blue: 0.83)
        case .mint: return Color(red: 0.88, green: 0.97, blue: 0.91)
        case .lavender: return Color(red: 0.93, green: 0.91, blue: 1.0)
        }
    }
}

private struct ThemeColorPicker: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 14) {
            ForEach(ProfileThemeColor.allCases, id: \.rawValue) { color in
                Button { selection = color.rawValue } label: {
                    Circle()
                        .fill(ProfileThemePalette.color(for: color.rawValue))
                        .frame(width: 38, height: 38)
                        .overlay(Circle().stroke(selection == color.rawValue ? Color.primary : Color.black.opacity(0.10), lineWidth: selection == color.rawValue ? 2.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(color.rawValue)の背景テーマ")
                .accessibilityAddTraits(selection == color.rawValue ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AvatarEditorFields: View {
    @Binding var emoji: String
    @Binding var avatarColor: String
    var isFocused: FocusState<Bool>.Binding? = nil

    var body: some View {
        VStack(spacing: 16) {
            ProfileAvatar(emoji: emoji, color: avatarColor)
                .frame(width: 82, height: 82)
                .frame(maxWidth: .infinity)

            if let isFocused {
                TextField("好きな絵文字を入力", text: $emoji)
                    .font(.system(size: 28))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.never)
                    .focused(isFocused)
            } else {
                TextField("好きな絵文字を入力", text: $emoji)
                    .font(.system(size: 28))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.never)
            }

            HStack(spacing: 12) {
                ForEach(ProfileAvatarColor.allCases, id: \.rawValue) { color in
                    Button { avatarColor = color.rawValue } label: {
                        Circle()
                            .fill(ProfileAvatarPalette.color(for: color.rawValue))
                            .frame(width: 34, height: 34)
                            .overlay(Circle().stroke(avatarColor == color.rawValue ? Color.primary : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("アイコンの色を変更")
                }
            }

            Text("入力欄をタップして、Apple標準キーボードから絵文字を1つ選べます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .onChange(of: emoji) { oldValue, newValue in
            guard newValue != oldValue else { return }
            guard let singleEmoji = ProfileAvatarEmoji.lastEmoji(in: newValue) else {
                emoji = oldValue
                return
            }
            if newValue != singleEmoji {
                emoji = singleEmoji
            }
        }
    }
}

private struct ProfileEditorSheet: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var grade: String
    @State private var avatarEmoji: String
    @State private var avatarColor: String
    @State private var themeColor: String

    init(displayName: String, grade: String, avatarEmoji: String, avatarColor: String, themeColor: String) {
        _displayName = State(initialValue: displayName)
        _grade = State(initialValue: grade)
        _avatarEmoji = State(initialValue: ProfileAvatarEmoji.normalized(avatarEmoji))
        _avatarColor = State(initialValue: ProfileAvatarColor.normalized(avatarColor))
        _themeColor = State(initialValue: ProfileThemeColor.normalized(themeColor))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("アイコン") {
                    AvatarEditorFields(emoji: $avatarEmoji, avatarColor: $avatarColor)
                }
                Section("背景テーマ") {
                    ThemeColorPicker(selection: $themeColor)
                }
                TextField("表示名（10文字まで）", text: $displayName)
                    .onChange(of: displayName) { _, newValue in
                        guard newValue.count > 10 else { return }
                        displayName = String(newValue.prefix(10))
                    }
                TextField("一言プロフィール（20文字まで）", text: $grade)
                    .onChange(of: grade) { _, newValue in
                        guard newValue.count > 20 else { return }
                        grade = String(newValue.prefix(20))
                    }
            }
            .navigationTitle("プロフィールを編集")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            await store.updateCloudProfile(displayName: displayName, grade: grade, avatarEmoji: avatarEmoji, avatarColor: avatarColor, themeColor: themeColor)
                            dismiss()
                        }
                    }
                }
            }
            .onChange(of: themeColor) { _, newValue in
                Task { await store.setProfileThemeColor(newValue) }
            }
        }
    }
}

private struct CloudAccountSection: View {
    @Environment(StudyStore.self) private var store
    @Binding var displayName: String
    @Binding var grade: String
    @State private var isShowingEmailAuthentication = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.requiresCloudProfileSetup {
                Text("フレンド機能のプロフィール")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                TextField("表示名（10文字まで）", text: $displayName)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: displayName) { _, newValue in
                        guard newValue.count > 10 else { return }
                        displayName = String(newValue.prefix(10))
                    }
                TextField("一言プロフィール（20文字まで）", text: $grade)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: grade) { _, newValue in
                        guard newValue.count > 20 else { return }
                        grade = String(newValue.prefix(20))
                    }
                Text("電話番号・SNS ID・学校名などの個人情報は書かないでください。フレンドにのみ表示されます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("プロフィールを作成") {
                    Task { await store.createCloudProfile(displayName: displayName, grade: grade) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.97, green: 0.47, blue: 0.62))
            } else {
                Text("フレンド機能を使う")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text("一人での勉強は端末内だけで記録できます。友達との共有を始めるときだけ、Apple ID で同期を有効にします。")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                SignInWithAppleButton(.signIn) { _ in
                } onCompletion: { result in
                    guard case let .success(authorization) = result,
                          let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                          let tokenData = credential.identityToken,
                          let token = String(data: tokenData, encoding: .utf8) else {
                        return
                    }
                    Task { await store.authenticateCloudAccount(idToken: token) }
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 48)

                Button {
                    isShowingEmailAuthentication = true
                } label: {
                    Label("審査用アカウントでログイン", systemImage: "checkmark.seal.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(StudyTheme.accent)

                Text("通常はApple Accountでログインしてください。メールログインは審査用に事前発行したアカウント専用です。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

            }

            if let error = store.cloudErrorMessage {
                Text(error)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .cardStyle()
        .sheet(isPresented: $isShowingEmailAuthentication) {
            EmailAuthenticationSheet()
        }
    }
}

private struct EmailAuthenticationSheet: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        TextField("メールアドレス", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button("@") {
                            email.append("@")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("アットマークを入力")

                        Button {
                            guard let pastedEmail = UIPasteboard.general.string else { return }
                            email = pastedEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("メールアドレスをペースト")
                    }
                    SecureField("パスワード（8文字以上）", text: $password)
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                }

                Section {
                    Button("ログイン") {
                        Task { await submit() }
                    }
                    .disabled(isSubmitting)

                }

                if let message {
                    Section {
                        Text(message)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section {
                    Text("この画面は審査用アカウント専用です。新規登録とパスワード再設定は受け付けていません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

            }
            .navigationTitle("審査用ログイン")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func submit() async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedEmail.contains("@"), password.count >= 8 else {
            message = "メールアドレスと8文字以上のパスワードを入力してください。"
            return
        }

        isSubmitting = true
        message = nil
        defer { isSubmitting = false }
        if await store.signInWithEmail(email: normalizedEmail, password: password) {
            dismiss()
        } else {
            message = store.cloudErrorMessage
        }
    }
}

private struct LegalDocumentsScreen: View {
    var body: some View {
        List {
            Section("利用規約") {
                Text("13歳以上の利用者を対象とする勉強記録アプリです。撮影時は、本人以外の顔や学校名などの個人情報が映り込まないよう確認してください。")
            }
            Section("プライバシーポリシー") {
                Text("プロフィール、学習記録、動画・サムネイル、フレンド関係を扱います。公開範囲は投稿ごとに「自分のみ」または「フレンド」を選べ、一般公開はありません。")
                Text("アカウントまたは記録を削除すると、対象データはアプリ上で直ちに利用できなくなります。バックアップからは最大30日で削除されます。")
                Link("公開版プライバシーポリシーを開く", destination: URL(string: "https://ru0705.github.io/StudyLapseSupport/")!)
            }
            Section("サポート") {
                Link("StudyLapse サポートページ", destination: URL(string: "https://ru0705.github.io/StudyLapseSupport/")!)
            }
        }
        .navigationTitle("利用規約・プライバシー")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrivacyAndDataScreen: View {
    @Environment(StudyStore.self) private var store

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                privacyCard(
                    title: "公開範囲",
                    symbol: "lock.fill",
                    message: "新しい記録の公開範囲は、保存時に「自分のみ」または「フレンド」を選べます。一般公開はありません。"
                )

                privacyCard(
                    title: "撮影時の注意",
                    symbol: "camera.viewfinder",
                    message: "13歳以上の利用者向けです。本人以外の顔、学校名、住所、連絡先などの個人情報が映らないよう確認してください。"
                )

                NavigationLink {
                    LogManagementScreen()
                } label: {
                    managementLinkLabel(
                        title: "わたしの記録を管理",
                        subtitle: "動画のみを削除すると、サムネイル・勉強時間・科目・メモは残ります。記録を削除すると、動画・サムネイル・学習記録も削除されます。",
                        symbol: "list.bullet.rectangle"
                    )
                }
                .buttonStyle(.plain)

                if store.hasAuthenticatedCloudSession {
                    NavigationLink {
                        FriendsScreen()
                    } label: {
                        managementLinkLabel(
                            title: "フレンドを管理",
                            subtitle: "解除後は、お互いのフレンド公開ログがすぐに表示されなくなります。相手がすでに端末へ保存した動画は削除できません。",
                            symbol: "person.2.fill"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        AccountDeletionScreen()
                    } label: {
                        managementLinkLabel(
                            title: "アカウントを削除",
                            subtitle: "プロフィール、動画、サムネイル、ログ、フレンド関係を削除します。削除後は元に戻せません。",
                            symbol: "person.crop.circle.badge.xmark"
                        )
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink {
                    LegalDocumentsScreen()
                } label: {
                    managementLinkLabel(
                        title: "利用規約・プライバシーポリシー",
                        subtitle: "データの取り扱いと利用時のルールを確認できます。",
                        symbol: "doc.text"
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(22)
        }
        .navigationTitle("プライバシーとデータ")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func privacyCard(title: String, symbol: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(.primary)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
    }

    private func managementLinkLabel(title: String, subtitle: String, symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(StudyTheme.accent)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StudyTheme.accent)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(StudyTheme.cardFallback)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(StudyTheme.cardStroke, lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHint("管理画面を開く")
    }
}

private struct AccountDeletionScreen: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDeletion = false
    @State private var isConfirmingDemoReset = false
    @State private var isDeleting = false
    @State private var isSigningOut = false
    @State private var deletionErrorMessage: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                if store.isDemoMode {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("デモデータをリセット", systemImage: "arrow.counterclockwise")
                            .font(.title3.weight(.bold))
                        Text("画面録画用のプロフィール、勉強ログ、フレンド、通知を初期状態に戻します。通常版のデータには影響しません。")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .cardStyle()

                    Button("デモデータをリセット", role: .destructive) {
                        isConfirmingDemoReset = true
                    }
                    .buttonStyle(.bordered)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Label("ログアウト", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.title3.weight(.bold))
                    Text("ログアウトしても、このiPhoneに保存されている勉強ログとタイムラプス動画は残ります。再び同じアカウントでログインすると、クラウドの記録やフレンド機能を利用できます。")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .cardStyle()

                Button(role: .destructive) {
                    Task {
                        isSigningOut = true
                        await store.signOutCloudAccount()
                        isSigningOut = false
                    }
                } label: {
                    Label(isSigningOut ? "ログアウト中" : "ログアウト", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isSigningOut)

                VStack(alignment: .leading, spacing: 12) {
                    Label("アカウントを削除", systemImage: "person.crop.circle.badge.xmark")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.red)
                    Text("削除すると、プロフィール、動画、サムネイル、勉強ログ、フレンド関係をすぐに利用できなくなります。バックアップからも最大30日で削除されます。")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .cardStyle()

                Text("この操作は取り消せません。削除するアカウントが正しいことを確認してから進んでください。")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(role: .destructive) {
                    isConfirmingDeletion = true
                } label: {
                    Label(isDeleting ? "アカウントを削除中" : "アカウントを削除", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(isDeleting)
            }
            .padding(22)
        }
        .navigationTitle("アカウント削除")
        .navigationBarTitleDisplayMode(.inline)
        .alert("アカウントを削除できませんでした", isPresented: Binding(
            get: { deletionErrorMessage != nil },
            set: { if !$0 { deletionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deletionErrorMessage ?? "")
        }
        .confirmationDialog("アカウントを削除しますか？", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("アカウントを削除", role: .destructive) {
                Task {
                    isDeleting = true
                    if await store.deleteCloudAccount() {
                        dismiss()
                    } else {
                        deletionErrorMessage = store.cloudErrorMessage ?? "アカウントを削除できませんでした。時間をおいてもう一度お試しください。"
                    }
                    isDeleting = false
                }
            }
        } message: {
            Text("この操作は取り消せません。削除後はログインやフレンド機能を利用できなくなります。")
        }
        .confirmationDialog("デモデータをリセットしますか？", isPresented: $isConfirmingDemoReset, titleVisibility: .visible) {
            Button("リセット", role: .destructive) {
                store.resetDemoData()
            }
        } message: {
            Text("デモ版の勉強ログと動画だけを初期状態に戻します。通常版のデータには影響しません。")
        }
    }
}

private struct LogDeletionRequest: Identifiable {
    enum Kind { case videoOnly, entireRecord }
    let session: StudySession
    let kind: Kind
    var id: UUID { session.id }
}

private struct LogManagementScreen: View {
    @Environment(StudyStore.self) private var store
    @State private var deletionRequest: LogDeletionRequest?

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 10) {
                ForEach(store.sessions.sorted { $0.startedAt > $1.startedAt }) { session in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.subject.isEmpty ? "未分類" : session.subject)
                                .font(.headline)
                            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(session.duration.durationText)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu {
                            if session.recordingFileName != nil || session.remoteVideoPath != nil {
                                Button("動画のみ削除", role: .destructive) {
                                    deletionRequest = .init(session: session, kind: .videoOnly)
                                }
                            }
                            Button("記録ごと削除", role: .destructive) {
                                deletionRequest = .init(session: session, kind: .entireRecord)
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                        }
                    }
                    .padding(16)
                    .cardStyle()
                }
            }
            .padding(22)
        }
        .navigationTitle("わたしの記録を管理")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            deletionRequest?.kind == .videoOnly ? "動画のみを削除しますか？" : "記録ごと削除しますか？",
            isPresented: Binding(get: { deletionRequest != nil }, set: { if !$0 { deletionRequest = nil } }),
            titleVisibility: .visible
        ) {
            Button(deletionRequest?.kind == .videoOnly ? "動画のみ削除" : "記録ごと削除", role: .destructive) {
                guard let deletionRequest else { return }
                Task {
                    if deletionRequest.kind == .videoOnly {
                        _ = await store.deleteRecording(from: deletionRequest.session)
                    } else {
                        _ = await store.deleteSession(deletionRequest.session)
                    }
                }
                self.deletionRequest = nil
            }
        } message: {
            Text(deletionRequest?.kind == .videoOnly ? "サムネイルと学習記録は残ります。" : "動画、サムネイル、学習時間、科目、メモを削除します。")
        }
    }
}

private struct StudyFlowSheet: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var cameraRecorder: CameraRecorder

    var body: some View {
        Group {
            if store.activeSession == nil {
                StartStudySheet()
            } else if store.activeSession?.mode == .withFriends {
                // This sheet is exclusively for solo capture. A friend call has its own UI.
                Color.clear
            } else {
                FocusSessionScreen(
                    cameraRecorder: cameraRecorder,
                    openStartSheet: {},
                    returnHome: { dismiss() }
                )
            }
        }
        .onChange(of: store.activeSession?.id) { oldValue, newValue in
            if oldValue != nil && newValue == nil {
                dismiss()
            }
        }
        .task(id: store.activeSession?.mode) {
            if store.activeSession?.mode == .withFriends {
                dismiss()
            }
        }
    }
}

private struct StartStudySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(StudyStore.self) private var store

    @State private var subject = ""
    @State private var memo = ""
    @State private var isAddingSubject = false
    @State private var newSubject = ""
    @State private var isFocusAnalysisEnabled = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("どの勉強を始めますか？")
                        .font(.system(size: 30, weight: .bold, design: .rounded))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("科目")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Picker("科目", selection: $subject) {
                            Text("選択しない").tag("")
                            ForEach(store.availableSubjects, id: \.self) { item in
                                SubjectPickerRow(subject: item, color: store.subjectColor(for: item)).tag(item)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 120)
                        .clipped()
                        .background(StudyTheme.cardFallback, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                        Button {
                            newSubject = ""
                            isAddingSubject = true
                        } label: {
                            Label("科目を追加", systemImage: "plus.circle")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "camera.fill")
                            .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
                        Text("開始と同時にタイムラプス撮影が始まり、終了時にログとして保存されます。友達との勉強通話はホームのオンラインフレンドから始められます。")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(StudyTheme.cardFallback, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Toggle(isOn: $isFocusAnalysisEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("AIで集中状態を確認する", systemImage: "brain.head.profile")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                            Text("約15秒ごとに端末内で状態を確認します。映像や判定結果は送信されません。")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(StudyTheme.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(StudyTheme.cardFallback, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 7) {
                        Label("撮影前の注意", systemImage: "hand.raised.fill")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(StudyTheme.accent)
                        Text("本人以外の顔、学校名、住所、プリントの個人情報などが映らないよう確認してください。動画の公開範囲は初期設定で「自分のみ」です。")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(StudyTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("メモ")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        TextField("例: 長文2題と復習をやる", text: $memo, axis: .vertical)
                            .lineLimit(4, reservesSpace: true)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(StudyTheme.cardFallback, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    if store.hasActiveSession {
                        Label("今の勉強を終了するまでは、新しい勉強を開始できません。", systemImage: "lock.fill")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.79, green: 0.34, blue: 0.38))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color(red: 1.0, green: 0.94, blue: 0.95))
                            )
                    }

                    Button {
                        guard store.startSession(
                            subject: subject,
                            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
                            mode: .solo,
                            friendName: "",
                            focusAnalysisEnabled: isFocusAnalysisEnabled
                        ) else { return }
                    } label: {
                        Text(store.hasActiveSession ? "勉強中のセッションを終了してください" : "この内容で勉強を始める")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(canStart ? StudyTheme.accent : Color.gray.opacity(0.45))
                            )
                    }
                    .disabled(!canStart)
                }
                .padding(22)
            }
            .background(StudyTheme.pageBackground.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isAddingSubject) {
                AddSubjectSheet { name, color in
                    Task {
                        await store.addCustomSubject(name, color: color)
                        subject = name
                    }
                }
            }
            .task {
                await store.refreshSubjects()
                if !store.availableSubjects.contains(subject), let first = store.availableSubjects.first {
                    subject = first
                }
            }
        }
    }

    private var canStart: Bool {
        !store.hasActiveSession
    }

}

private struct SubjectPickerRow: View {
    let subject: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(subject)
        }
    }
}

private struct AddSubjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selectedColor = SubjectColor.blue
    let save: (String, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("例: 生物基礎 / 青チャート", text: $name)
                Section("科目の色") {
                    HStack(spacing: 16) {
                        ForEach(SubjectColor.selectableCases, id: \.rawValue) { color in
                            Button { selectedColor = color } label: {
                                Circle()
                                    .fill(color.color)
                                    .frame(width: 36, height: 36)
                                    .overlay(Circle().stroke(selectedColor == color ? Color.primary : .clear, lineWidth: 2.5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("科目の色を選択")
                        }
                    }
                }
            }
            .navigationTitle("科目を追加")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        save(trimmed, selectedColor.rawValue)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.height(280)])
    }
}

private struct SelectedDaySummary: View {
    @Environment(StudyStore.self) private var store
    let date: Date

    var body: some View {
        let summary = store.dailySummary(on: date)

        VStack(alignment: .leading, spacing: 14) {
            Text(date.detailTitle)
                .font(.system(size: 24, weight: .bold, design: .rounded))

            if !summary.hasStudy {
                EmptyCard(
                    title: "この日はまだ記録がありません",
                    message: "勉強を始めると、その日の合計時間やメモがここに表示されます。"
                )
            } else {
                VStack(spacing: 14) {
                    DaySummaryCard(summary: summary)
                    SubjectBreakdownCard(summary: summary)
                    DailyLogCard(summary: summary)
                }
            }
        }
    }
}

private struct CalendarDayDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let date: Date

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    SelectedDaySummary(date: date)
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
            .background(StudyTheme.pageBackground.ignoresSafeArea())
            .navigationTitle("日別詳細")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct FriendsNowStudyingCard: View {
    @Environment(StudyStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今いっしょに頑張っている人")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                Text("\(store.studyingFriendCount)人が勉強中")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
            }

            ForEach(store.friends.filter(\.isStudying).prefix(2)) { friend in
                HStack(spacing: 12) {
                    Circle()
                        .fill(friend.accent)
                        .frame(width: 42, height: 42)
                        .overlay(
                            Text(String(friend.name.prefix(1)))
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(friend.name)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Text("\(friend.currentSubject ?? "勉強中") ・ \(friend.statusMessage)")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let startedAt = friend.studyStartedAt {
                        LiveTimerText(startedAt: startedAt, fontSize: 18)
                    }
                }
            }
        }
        .padding(18)
        .cardStyle()
    }
}

private struct AppBackground: View {
    var body: some View {
        StudyTheme.backgroundColor
    }
}

private struct ScreenHeader: View {
    let title: String
    let trailingSystemImage: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Spacer()
            Image(systemName: trailingSystemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.75))
                .frame(width: 44, height: 44)
                .background(StudyTheme.controlBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct FeedLogRow: View {
    let item: FeedStudySession

    var body: some View {
        LogRow(session: item.session, feedItem: item, layout: .grid)
    }
}

private enum LogRowLayout {
    case list
    case grid
}

private struct LogRow: View {
    @Environment(StudyStore.self) private var store
    let session: StudySession
    let feedItem: FeedStudySession?
    let layout: LogRowLayout
    @State private var isShowingPlayer = false

    init(
        session: StudySession,
        feedItem: FeedStudySession? = nil,
        layout: LogRowLayout = .list
    ) {
        self.session = session
        self.feedItem = feedItem
        self.layout = layout
    }

    private var recordingURL: URL? {
        store.recordingURL(for: session)
    }

    private var isOwnFeedLog: Bool {
        guard let profileID = store.cloudProfile?.id, let feedItem else { return false }
        return feedItem.authorID == profileID
    }

    var body: some View {
        Group {
            switch layout {
            case .list:
                listBody
            case .grid:
                gridBody
            }
        }
        .fullScreenCover(isPresented: $isShowingPlayer) {
            if let recordingURL {
                VideoPlaybackSheet(session: session, videoURL: recordingURL)
            }
        }
    }

    private var listBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            dateAndDuration

            HStack(alignment: .center, spacing: 14) {
                logDetails
                    .frame(maxWidth: .infinity, alignment: .leading)

                playbackButton {
                    SessionThumbnailCard(session: session, recordingURL: recordingURL)
                        .frame(width: 128, height: 96)
                        .offset(y: -24)
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: showPlayer)
    }

    private var gridBody: some View {
        ZStack {
            Button(action: showPlayer) {
                Color.clear
            }
            .buttonStyle(.plain)
            .disabled(recordingURL == nil)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                playbackButton {
                    SessionThumbnailCard(session: session, recordingURL: recordingURL)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(StudyMediaLayout.thumbnailAspectRatio, contentMode: .fit)
                }

                gridStudySummary

                if let feedItem {
                    feedAuthor(feedItem)
                }

                gridDateAndDuration

                if let feedItem {
                    feedLikeButton(feedItem)
                }
            }

            if let feedItem,
               store.isCloudSyncEnabled,
               !feedItem.session.syncState.isCloudSynced {
                feedSyncStatus(feedItem)
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .padding(10)
        .cardStyle()
    }

    private var dateAndDuration: some View {
        HStack(spacing: 10) {
            Text("\(session.startedAt.compactLogDateText)\(session.duration.durationText)")
                .font(.system(size: layout == .grid ? 13 : 16, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Spacer(minLength: 0)
        }
    }

    private var gridDateAndDuration: some View {
        Text("\(session.startedAt.compactLogDateText)\(session.duration.durationText)")
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
    }

    private var gridStudySummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                SubjectTagChip(subject: session.subject, color: store.subjectColor(for: session.subject))
                TagChip(
                    text: session.mode == .solo ? "# 一人で集中" : "・# \(session.friendName.isEmpty ? "友達と勉強" : session.friendName)",
                    color: Color(red: 0.96, green: 0.96, blue: 0.98),
                    textColor: .secondary
                )
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)

            Text(session.memo.isEmpty ? " " : session.memo)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
        }
    }

    private var logDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                SubjectTagChip(subject: session.subject, color: store.subjectColor(for: session.subject))
                TagChip(
                    text: session.mode == .solo ? "# 一人で集中" : "# \(session.friendName.isEmpty ? "友達と勉強" : session.friendName)",
                    color: Color(red: 1.0, green: 0.95, blue: 0.95),
                    textColor: Color(red: 0.72, green: 0.45, blue: 0.45)
                )
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)

            if !session.memo.isEmpty {
                Text(session.memo)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private func feedAuthor(_ item: FeedStudySession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if !item.authorEmoji.isEmpty {
                    Text(item.authorEmoji)
                }
                Text(item.authorName.isEmpty ? "プロフィール未設定" : item.authorName)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                Spacer(minLength: 2)
            }

        }
    }

    private func feedSyncStatus(_ item: FeedStudySession) -> some View {
        HStack(spacing: 6) {
            Label(
                item.session.syncState == .failed ? "投稿を待機中です" : "投稿中です",
                systemImage: item.session.syncState == .failed ? "icloud.and.arrow.up" : "arrow.up.circle.fill"
            )
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(item.session.syncState == .failed ? Color.orange : StudyTheme.accent)
            .lineLimit(1)

            if item.session.syncState == .failed {
                Button("再試行") {
                    Task { await store.retrySync(for: item.session) }
                }
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .buttonStyle(.plain)
                .foregroundStyle(StudyTheme.accent)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(StudyTheme.cardFallback, in: Capsule())
    }

    private func feedLikeButton(_ item: FeedStudySession) -> some View {
        Button {
            Task { await store.toggleLike(for: item) }
        } label: {
            Label("\(item.likeCount)", systemImage: item.isLikedByCurrentUser ? "heart.fill" : "heart")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(item.isLikedByCurrentUser ? StudyTheme.defaultAccent : Color.secondary)
        }
        .buttonStyle(.plain)
        .disabled(isOwnFeedLog)
        .accessibilityLabel(item.isLikedByCurrentUser ? "いいねを取り消す" : "いいね")
    }

    private func playbackButton<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Button(action: showPlayer, label: content)
            .buttonStyle(.plain)
            .disabled(recordingURL == nil)
    }

    private func showPlayer() {
        Task {
            guard await store.refreshPlayableURL(for: session) != nil else { return }
            isShowingPlayer = true
        }
    }
}

private struct SubjectTagChip: View {
    let subject: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(subject)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(color.opacity(0.12), in: Capsule())
    }
}

private struct SessionStatusCard: View {
    let title: String
    let subtitle: String
    let color: Color

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(color)

            VStack(alignment: .leading, spacing: 8) {
                Spacer()
                Text(title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(20)
        }
        .frame(height: 154)
    }
}

private struct SingleStudyCameraCard: View {
    @ObservedObject var recorder: CameraRecorder

    var body: some View {
        Group {
            switch recorder.accessState {
            case .granted:
                ZStack(alignment: .topTrailing) {
                    CameraPreviewView(session: recorder.session)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .stroke(Color.white.opacity(0.22), lineWidth: 1)
                        )

                    Label(recorder.isRecording ? "録画中" : "待機中", systemImage: recorder.isRecording ? "record.circle.fill" : "camera.fill")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(recorder.isRecording ? .red : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.45), in: Capsule())
                        .padding(14)
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(StudyMediaLayout.videoAspectRatio, contentMode: .fit)

            case .requesting, .idle:
                cameraPlaceholder(
                    title: "カメラを準備しています",
                    subtitle: "最初の1回だけ利用許可を確認します。"
                )

            case .denied:
                cameraPlaceholder(
                    title: "カメラの利用がオフです",
                    subtitle: "設定アプリでカメラ許可をオンにすると、一人用の勉強撮影を使えます。",
                    actionTitle: "設定を開く",
                    action: {
                        recorder.openAppSettings()
                    }
                )

            case .restricted, .unavailable:
                cameraPlaceholder(
                    title: "この端末ではカメラを使えません",
                    subtitle: recorder.errorMessage ?? "利用できるカメラが見つかりませんでした。",
                    actionTitle: recorder.accessState == .restricted ? nil : "もう一度確認",
                    action: recorder.accessState == .restricted ? nil : {
                        recorder.retryPermissionFlow()
                    }
                )
            }
        }
    }

    private func cameraPlaceholder(
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 42))
                .foregroundStyle(Color.white)
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
                .multilineTextAlignment(.center)

            if let actionTitle, let action {
                Button(actionTitle) {
                    action()
                }
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.82))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(StudyMediaLayout.videoAspectRatio, contentMode: .fit)
        .padding(.horizontal, 18)
        .background(
            Color(red: 0.20, green: 0.19, blue: 0.23),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }
}

private struct SoloFocusCaptureScreen: View {
    let activeSession: ActiveStudySession
    @ObservedObject var recorder: CameraRecorder
    let finishTapped: () -> Void
    let returnHomeTapped: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            AppBackground()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                SoloFocusCameraStage(
                    recorder: recorder,
                    isFocusAnalysisEnabled: activeSession.isFocusAnalysisEnabled
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 14)
            .safeAreaPadding(.top)
            .padding(.bottom, 90)

            HStack {
                Text(activeSession.subject)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)

                LiveTimerText(startedAt: activeSession.startedAt, fontSize: 20)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)

                Spacer(minLength: 0)

                Button { returnHomeTapped() } label: {
                    Text("ホーム")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.78))
                        .frame(width: 48, height: 48)
                        .background(StudyTheme.controlBackground, in: Circle())
                }

                if recorder.accessState == .granted {
                    Button {
                        recorder.switchCamera()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.78))
                            .frame(width: 48, height: 48)
                            .background(StudyTheme.controlBackground, in: Circle())
                    }
                    .disabled(recorder.isSwitchingCamera)
                    .opacity(recorder.isSwitchingCamera ? 0.35 : 1.0)
                    .accessibilityHint("録画を保ったまま内カメラと外カメラを切り替えます")

                    Button { recorder.toggleCameraCapture() } label: {
                        Text(recorder.isCameraCapturePaused ? "再開" : "停止")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.78))
                            .frame(width: 48, height: 48)
                            .background(StudyTheme.controlBackground, in: Circle())
                    }
                    .disabled(recorder.isCameraCaptureTransitioning)
                    .opacity(recorder.isCameraCaptureTransitioning ? 0.35 : 1)
                    .accessibilityLabel(recorder.isCameraCapturePaused ? "カメラを再開" : "カメラを停止")
                }

                Button {
                    finishTapped()
                } label: {
                    Text("終了")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(StudyTheme.accent, in: Circle())
                }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)
        }
        .onAppear {
            if activeSession.isFocusAnalysisEnabled {
                recorder.startFocusAnalysis()
            } else {
                recorder.stopFocusAnalysis()
            }
        }
        .onDisappear {
            recorder.stopFocusAnalysis()
        }
    }
}

private struct SoloFocusCameraStage: View {
    @ObservedObject var recorder: CameraRecorder
    let isFocusAnalysisEnabled: Bool

    var body: some View {
        Group {
            switch recorder.accessState {
            case .granted:
                if recorder.isCameraCapturePaused {
                    soloPlaceholder(
                        title: "カメラを停止中",
                        subtitle: "勉強時間は続いています。この区間は保存動画に残りません。",
                        actionTitle: "カメラを再開",
                        action: { recorder.toggleCameraCapture() }
                    )
                } else {
                ZStack {
                    CameraPreviewView(session: recorder.session)

                    Color.white.opacity(0.12)

                    Color.black.opacity(0.06)

                    if isFocusAnalysisEnabled {
                        StudyFocusStatusBadge(analyzer: recorder.focusAnalyzer)
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

            case .requesting, .idle:
                soloPlaceholder(
                    title: "カメラを準備しています",
                    subtitle: "最初の1回だけ利用許可を確認します。"
                )

            case .denied:
                soloPlaceholder(
                    title: "カメラの利用がオフです",
                    subtitle: "設定アプリでカメラ許可をオンにすると、一人用の勉強撮影を使えます。",
                    actionTitle: "設定を開く",
                    action: {
                        recorder.openAppSettings()
                    }
                )

            case .restricted, .unavailable:
                soloPlaceholder(
                    title: "この端末ではカメラを使えません",
                    subtitle: recorder.errorMessage ?? "利用できるカメラが見つかりませんでした。",
                    actionTitle: recorder.accessState == .restricted ? nil : "もう一度確認",
                    action: recorder.accessState == .restricted ? nil : {
                        recorder.retryPermissionFlow()
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func soloPlaceholder(
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.86, green: 0.86, blue: 0.86))

            VStack(spacing: 16) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 44))
                    .foregroundStyle(.primary.opacity(0.8))

                Text(title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                if let actionTitle, let action {
                    Button(actionTitle) {
                        action()
                    }
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color(red: 0.97, green: 0.47, blue: 0.62), in: Capsule())
                }
            }
        }
    }
}

private struct FinishStudySheet: View {
    @Environment(StudyStore.self) private var store
    @Binding var memo: String
    @Binding var subject: String
    @Binding var visibility: StudyLogVisibility
    @Binding var isSaving: Bool
    @State private var isAddingSubject = false
    var completionMessage: String? = nil
    let saveAction: () -> Void
    let cancelAction: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
            Text("勉強を終了して保存")
                .font(.system(size: 24, weight: .bold, design: .rounded))

            if let completionMessage {
                Label(completionMessage, systemImage: "info.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("この記録の科目")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Picker(selection: $subject) {
                    Text("未分類").tag("")
                    ForEach(store.availableSubjects, id: \.self) { item in
                        Text(item).tag(item)
                    }
                } label: {
                    Label("科目を選択", systemImage: "chevron.up.chevron.down")
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { isAddingSubject = true } label: {
                    Label("科目を追加", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(StudyTheme.defaultAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                Text("ログの公開範囲")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Picker("ログの公開範囲", selection: $visibility) {
                    ForEach(StudyLogVisibility.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(StudyTheme.defaultAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            StudyMemoTextField(
                placeholder: "メモを追記（1行10文字まで）",
                text: $memo
            )

            HStack(spacing: 12) {
                Button("戻る") {
                    cancelAction()
                }
                .disabled(isSaving)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.72))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button {
                    saveAction()
                } label: {
                    if isSaving {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Text("保存して終了")
                    }
                }
                .disabled(isSaving)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color(red: 0.97, green: 0.47, blue: 0.62), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
        .presentationBackground(StudyTheme.pageBackground)
        .sheet(isPresented: $isAddingSubject) {
            AddSubjectSheet { name, color in

                Task {
                    await store.addCustomSubject(name, color: color)
                    subject = name
                }
            }
        }
    }

}

private struct InAppCallPictureInPicture: View {
    @ObservedObject var callService: StudyCallService
    let peerName: String
    let resumeCall: () -> Void
    @State private var settledOffset: CGSize = .zero
    @GestureState private var dragTranslation: CGSize = .zero

    var body: some View {
        Button(action: resumeCall) {
            ZStack(alignment: .bottomTrailing) {
                WebRTCVideoView(track: callService.remoteVideoTrack)
                    .background(Color.black)
                WebRTCVideoView(track: callService.localVideoTrack, mirrored: true)
                    .frame(width: 46, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(8)
            }
            .frame(width: 154, height: 208)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(.white.opacity(0.7), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: 15, y: 7)
        }
        .buttonStyle(.plain)
        .offset(
            x: settledOffset.width + dragTranslation.width,
            y: settledOffset.height + dragTranslation.height
        )
        .highPriorityGesture(
            DragGesture(minimumDistance: 6)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    settledOffset = CGSize(
                        width: min(max(settledOffset.width + value.translation.width, -190), 20),
                        height: min(max(settledOffset.height + value.translation.height, -520), 20)
                    )
                }
        )
        .accessibilityLabel("\(peerName)さんとの通話に戻る")
        .accessibilityHint("ドラッグして移動できます。タップすると通話画面を開きます")
    }
}
private struct GroupStudyCaptureCard: View {
    let friendName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 26))
                Spacer()
                Text("準備中")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.16), in: Capsule())
            }

            Spacer()

            Text("二人撮影はこれから")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text("\(friendName) との共有や二人撮影は次のステップで実装します。今は一人勉強モードでカメラ撮影できます。")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(StudyMediaLayout.videoAspectRatio, contentMode: .fit)
        .padding(20)
        .background(
            Color(red: 0.20, green: 0.19, blue: 0.24),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }
}

private struct CalendarMonthSection: View {
    let month: Date
    @Binding var selectedDate: Date
    @Binding var presentedDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(month.monthOnlyTitle)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(CalendarMonthBuilder.weeks(for: month).enumerated()), id: \.offset) { index, week in
                    CalendarWeekRow(
                        days: week,
                        month: month,
                        selectedDate: $selectedDate,
                        presentedDate: $presentedDate
                    )

                    if index < CalendarMonthBuilder.weeks(for: month).count - 1 {
                        Divider()
                            .overlay(Color.black.opacity(0.08))
                    }
                }
            }
            .background(StudyTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
    }
}

private struct CalendarCell: View {
    @Environment(StudyStore.self) private var store
    let date: Date
    let month: Date
    let isSelected: Bool
    let sessions: [StudySession]
    let openDetail: () -> Void

    private var isInMonth: Bool {
        Calendar.current.isDate(date, equalTo: month, toGranularity: .month)
    }

    private var isToday: Bool {
        Calendar.current.isDateInToday(date)
    }

    private var latestRecordedSession: StudySession? {
        sessions.first { store.recordingURL(for: $0) != nil }
    }

    var body: some View {
        Button(action: openDetail) {
            VStack(alignment: .leading, spacing: 8) {
                Text(date.dayNumberText)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(dayNumberColor)
                    .padding(.horizontal, isSelected ? 8 : 0)
                    .padding(.vertical, isSelected ? 4 : 0)
                    .background(dayNumberBackground, in: Capsule())

                VStack(alignment: .leading, spacing: 6) {
                    if let latestRecordedSession,
                       let recordingURL = store.recordingURL(for: latestRecordedSession) {
                        CalendarRecordingPreview(url: recordingURL)
                    }

                    if !sessions.isEmpty {
                        Text("+\(sessions.count)件のログ")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.primary.opacity(0.45))
                    }

                    if sessions.isEmpty && isInMonth {
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .background(backgroundColor)
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color(red: 0.97, green: 0.47, blue: 0.62))
                        .frame(width: 3)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var backgroundColor: Color {
        if !isInMonth {
            return StudyTheme.surface.opacity(0.5)
        }
        if isSelected {
            return StudyTheme.accentSoft
        }
        return StudyTheme.surface
    }

    private var dayNumberColor: Color {
        if isSelected {
            return .white
        }
        if !isInMonth {
            return Color.primary.opacity(0.28)
        }
        return isToday ? Color.primary.opacity(0.82) : Color.primary.opacity(0.62)
    }

    private var dayNumberBackground: Color {
        isSelected
        ? Color(red: 0.97, green: 0.47, blue: 0.62)
        : .clear
    }
}

private struct CalendarWeekRow: View {
    @Environment(StudyStore.self) private var store
    let days: [Date]
    let month: Date
    @Binding var selectedDate: Date
    @Binding var presentedDate: Date?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(days, id: \.self) { day in
                CalendarCell(
                    date: day,
                    month: month,
                    isSelected: Calendar.current.isDate(day, inSameDayAs: selectedDate),
                    sessions: store.sessions(on: day),
                    openDetail: {
                        selectedDate = day
                        presentedDate = day
                    }
                )

                if day != days.last {
                    Divider()
                        .overlay(Color.black.opacity(0.05))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .top)
    }
}

private struct CalendarSessionChip: View {
    let session: StudySession

    var body: some View {
        HStack(spacing: 4) {
            if session.recordingFileName != nil {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 10, weight: .bold))
            }

            Text(session.subject)
                .lineLimit(1)

            Text(session.duration.calendarChipDurationText)
                .lineLimit(1)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(Color(red: 0.49, green: 0.28, blue: 0.28))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Capsule(style: .continuous)
                .fill(session.subjectCalendarChipColor)
        )
    }
}

private struct CalendarRecordingPreview: View {
    let url: URL

    var body: some View {
        RecordingThumbnailView(
            url: url,
            contentMode: .fill,
            cropAspectRatio: StudyMediaLayout.calendarCellThumbnailAspectRatio
        ) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.09))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .aspectRatio(StudyMediaLayout.calendarCellThumbnailAspectRatio, contentMode: .fit)
    }
}

private struct FriendRow: View {
    let friend: FriendProfile
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ProfileAvatar(emoji: friend.avatarEmoji, color: friend.avatarColor)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 6) {
                Text(friend.name)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        if !friend.grade.isEmpty {
                            Text(friend.grade)
                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }

                        Text(friend.todayStudyTimeText)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 6) {
                            Circle()
                                .fill(friend.studyStatus.badgeColor.opacity(friend.studyStatus == .offline ? 0.55 : 1))
                                .frame(width: 8, height: 8)
                            Text(friend.studyStatus.title)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(friend.studyStatus.badgeColor)
                            if friend.isStudying, let subject = friend.currentSubject {
                                Text(subject)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary.opacity(0.72))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                        }

                        if friend.isStudying, let startedAt = friend.studyStartedAt {
                            LiveTimerText(startedAt: startedAt, fontSize: 16)
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 8) {
                        Label("\(friend.streakDays)日連続", systemImage: "flame.fill")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)

                        Button("解除", role: .destructive, action: remove)
                            .font(.caption.weight(.bold))
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
    }
}

private struct StudyStatusPicker: View {
    let selectedStatus: FriendStudyStatus
    let select: (FriendStudyStatus) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("勉強ステータス")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            GeometryReader { proxy in
                let spacing: CGFloat = 8
                let diameter = (proxy.size.width - spacing * CGFloat(FriendStudyStatus.allCases.count - 1)) / CGFloat(FriendStudyStatus.allCases.count)

                HStack(spacing: spacing) {
                    ForEach(FriendStudyStatus.allCases) { status in
                        Button { select(status) } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(status.badgeColor.opacity(status == .offline ? 0.55 : 1))
                                    .frame(width: 20, height: 20)
                                Text(status.title)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .foregroundStyle(status == selectedStatus ? Color.primary : Color.secondary)
                            .frame(width: diameter, height: diameter)
                            .background(
                                status == selectedStatus ? status.badgeColor.opacity(0.16) : StudyTheme.surface,
                                in: Circle()
                            )
                            .overlay {
                                Circle()
                                    .stroke(StudyTheme.accent.opacity(status == selectedStatus ? 0.5 : 0.28), lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(status.title)：\(status.detail)")
                    }
                }
            }
            .frame(height: 76)
        }
        .padding(16)
        .cardStyle()
    }
}

private struct StatCard: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80)
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .cardStyle()
    }
}

private struct ProfileStreakBadgeCard: View {
    let snapshot: StreakSnapshot
    let accentColor: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 7) {
            Text("連続記録")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)

            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(accentColor)
                Text("\(snapshot.currentDays)日")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80)
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .cardStyle()
    }
}

private struct ProfileRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 22)
                .foregroundStyle(Color.primary.opacity(0.72))
            Text(title)
                .font(.system(size: 17, weight: .medium, design: .rounded))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
    }
}

private struct TagChip: View {
    let text: String
    let color: Color
    let textColor: Color

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(color, in: Capsule())
    }
}

private struct ThumbnailCard: View {
    let subject: String

    var accent: Color {
        switch subject {
        case "数学":
            return Color(red: 0.84, green: 0.69, blue: 0.52)
        case "英語":
            return Color(red: 0.79, green: 0.55, blue: 0.42)
        case "化学":
            return Color(red: 0.62, green: 0.68, blue: 0.84)
        default:
            return Color(red: 0.68, green: 0.55, blue: 0.4)
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(accent)

            VStack {
                HStack {
                    Spacer()
                    Text(subject)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(8)
                }
                Spacer()
                HStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white.opacity(0.82))
                        .frame(width: 36, height: 6)
                    Spacer()
                }
                .padding(10)
            }
        }
    }
}

private struct SessionThumbnailCard: View {
    let session: StudySession
    let recordingURL: URL?

    var body: some View {
        ZStack {
            if let recordingURL {
                RecordingThumbnailView(
                    url: recordingURL,
                    contentMode: .fill,
                    cropAspectRatio: StudyMediaLayout.thumbnailAspectRatio
                ) {
                    ThumbnailCard(subject: session.subject)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.25), lineWidth: 1)
                )

            } else {
                ThumbnailCard(subject: session.subject)
            }
        }
    }
}

private struct RecordingThumbnailView<Placeholder: View>: View {
    let url: URL?
    let contentMode: ContentMode
    let cropAspectRatio: CGFloat?
    let placeholder: Placeholder
    @State private var thumbnail: UIImage?

    init(
        url: URL?,
        contentMode: ContentMode = .fill,
        cropAspectRatio: CGFloat? = nil,
        @ViewBuilder placeholder: () -> Placeholder
    ) {
        self.url = url
        self.contentMode = contentMode
        self.cropAspectRatio = cropAspectRatio
        self.placeholder = placeholder()
    }

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        .clipped()
        .task(id: url) {
            thumbnail = await VideoThumbnailGenerator.generate(url: url, cropAspectRatio: cropAspectRatio)
        }
    }
}

private struct VideoPlaybackSheet: View {
    let session: StudySession
    let videoURL: URL

    var body: some View {
        VideoPlaybackGallery(
            items: [VideoPlaybackItem(session: session, videoURL: videoURL)],
            initialItemID: session.id
        )
    }
}

private struct VideoPlaybackItem: Identifiable {
    let session: StudySession
    let videoURL: URL

    var id: UUID { session.id }
}

private struct VideoPlaybackGallery: View {
    @Environment(StudyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [VideoPlaybackItem]
    @State private var selectedItemID: UUID
    @State private var isConfirmingDeletion = false
    @State private var saveResult: PlaybackSaveResult?

    init(items: [VideoPlaybackItem], initialItemID: UUID) {
        self.items = items
        _selectedItemID = State(initialValue: initialItemID)
    }

    private var selectedItem: VideoPlaybackItem? {
        items.first { $0.id == selectedItemID }
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedItemID) {
                ForEach(items) { item in
                    VideoPlaybackPage(session: item.session, videoURL: item.videoURL)
                        .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .automatic : .never))
            .background(Color.black)
            .navigationTitle("タイムラプス")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let selectedItem {
                        Menu {
                            Button {
                                Task { await saveToPhotoLibrary(selectedItem.videoURL) }
                            } label: {
                                Label("写真に保存", systemImage: "square.and.arrow.down")
                            }

                            ShareLink(item: selectedItem.videoURL) {
                                Label("共有", systemImage: "square.and.arrow.up")
                            }

                            Button(role: .destructive) {
                                isConfirmingDeletion = true
                            } label: {
                                Label("動画を削除", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
            }
        }
        .confirmationDialog("動画を削除しますか？", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
            Button("動画を削除", role: .destructive) {
                guard let selectedItem else { return }
                Task {
                    if await store.deleteRecording(from: selectedItem.session) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("動画のみを削除します。勉強時間、科目、メモの記録は残ります。")
        }
        .alert(item: $saveResult) { result in
            Alert(
                title: Text(result.isSuccess ? "写真に保存しました" : "動画を保存できませんでした"),
                message: Text(result.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    private func saveToPhotoLibrary(_ videoURL: URL) async {
        let authorization = await photoAuthorizationStatus()
        guard authorization == .authorized || authorization == .limited else {
            saveResult = PlaybackSaveResult(isSuccess: false, message: "写真への追加を許可してください。")
            return
        }

        do {
            let localURL = try await localVideoURL(for: videoURL)
            try await addVideoToPhotoLibrary(localURL)
            saveResult = PlaybackSaveResult(isSuccess: true, message: "写真アプリでタイムラプスを確認できます。")
        } catch {
            saveResult = PlaybackSaveResult(isSuccess: false, message: error.localizedDescription)
        }
    }

    private func photoAuthorizationStatus() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func localVideoURL(for videoURL: URL) async throws -> URL {
        guard !videoURL.isFileURL else { return videoURL }
        let (downloadURL, _) = try await URLSession.shared.download(from: videoURL)
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("studylapse-\(UUID().uuidString)")
            .appendingPathExtension("mov")
        try FileManager.default.moveItem(at: downloadURL, to: destinationURL)
        return destinationURL
    }

    private func addVideoToPhotoLibrary(_ videoURL: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileWriteUnknown))
                }
            }
        }
    }
}

private struct VideoPlaybackPage: View {
    let session: StudySession
    let videoURL: URL
    @State private var player: AVPlayer
    @State private var shouldRotateLandscapeVideo = false

    init(session: StudySession, videoURL: URL) {
        self.session = session
        self.videoURL = videoURL
        _player = State(initialValue: AVPlayer(url: videoURL))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.ignoresSafeArea()

            GeometryReader { proxy in
                VideoPlayer(player: player)
                    .frame(
                        width: shouldRotateLandscapeVideo ? proxy.size.height : proxy.size.width,
                        height: shouldRotateLandscapeVideo ? proxy.size.width : proxy.size.height
                    )
                    .rotationEffect(.degrees(shouldRotateLandscapeVideo ? 90 : 0))
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(session.subject)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(session.startedAt.logDateText)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .onAppear { player.play() }
        .onDisappear { player.pause() }
        .task(id: videoURL) {
            let asset = AVURLAsset(url: videoURL)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let naturalSize = try? await track.load(.naturalSize),
                  let transform = try? await track.load(.preferredTransform) else { return }
            let orientedSize = CGRect(origin: .zero, size: naturalSize)
                .applying(transform)
                .standardized
                .size
            shouldRotateLandscapeVideo = orientedSize.width > orientedSize.height
        }
    }
}

private struct PlaybackSaveResult: Identifiable {
    let isSuccess: Bool
    let message: String

    var id: String { "\(isSuccess)-\(message)" }
}

private struct EmptyCard: View {
    let title: String
    let message: String
    var footer: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Text(message)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            if let footer {
                Label(footer, systemImage: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StudyTheme.accent)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(StudyTheme.controlBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct LiveTimerText: View {
    let startedAt: Date
    var fontSize: CGFloat = 36
    @State private var now = Date()

    var body: some View {
        Text(now.timeIntervalSince(startedAt).clockText)
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
            .monospacedDigit()
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { date in
                now = date
            }
    }
}

private struct DaySummaryCard: View {
    let summary: DailyStudySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("合計")
                .font(.system(size: 20, weight: .bold, design: .rounded))

            HStack(spacing: 12) {
                SmallStatPill(title: "勉強時間", value: summary.totalStudyTime.durationText)
                SmallStatPill(title: "セッション", value: "\(summary.sessionCount)回")
                SmallStatPill(title: "一人 / 友達", value: "\(summary.soloSessions) / \(summary.friendSessions)")
            }
        }
        .padding(20)
        .cardStyle()
    }
}

private struct SubjectBreakdownCard: View {
    let summary: DailyStudySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("科目別")
                .font(.system(size: 20, weight: .bold, design: .rounded))

            ForEach(summary.subjectBreakdowns) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(item.subject)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Spacer()
                        Text(item.totalTime.durationText)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(StudyTheme.accent)
                    }

                    ProgressView(value: summary.totalStudyTime == 0 ? 0 : item.totalTime / summary.totalStudyTime)
                        .tint(StudyTheme.accent)

                    Text("\(item.sessionCount)セッション")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .cardStyle()
    }
}

private struct DailyLogCard: View {
    let summary: DailyStudySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ログ一覧")
                .font(.system(size: 20, weight: .bold, design: .rounded))

            if !summary.notes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("メモ")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    ForEach(Array(summary.notes.enumerated()), id: \.offset) { _, note in
                        Text("・ \(note)")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(summary.sessions) { session in
                LogRow(session: session)
            }
        }
        .padding(20)
        .cardStyle()
    }
}

private enum VideoThumbnailGenerator {
    nonisolated static func generate(url: URL?, cropAspectRatio: CGFloat? = nil) async -> UIImage? {
        guard let url else { return nil }

        return await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let duration = try? await asset.load(.duration)
            let midpoint = max((duration.map { CMTimeGetSeconds($0) } ?? 0) / 2, 0.1)

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 900, height: 900)

            do {
                let (cgImage, _) = try await generator.image(
                    at: CMTime(seconds: midpoint, preferredTimescale: 600)
                )
                let image = UIImage(cgImage: cgImage)
                return cropAspectRatio.map { cropToAspectRatio(image: image, aspectRatio: $0) } ?? image
            } catch {
                return nil
            }
        }.value
    }

    nonisolated static func cropToAspectRatio(image: UIImage, aspectRatio: CGFloat) -> UIImage {
        guard let cgImage = image.cgImage else { return image }

        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let sourceAspectRatio = width / height

        let cropRect: CGRect
        if sourceAspectRatio > aspectRatio {
            let croppedWidth = height * aspectRatio
            cropRect = CGRect(x: (width - croppedWidth) / 2, y: 0, width: croppedWidth, height: height)
        } else {
            let croppedHeight = width / aspectRatio
            cropRect = CGRect(x: 0, y: (height - croppedHeight) / 2, width: width, height: croppedHeight)
        }

        guard let croppedCGImage = cgImage.cropping(to: cropRect.integral) else {
            return image
        }

        return UIImage(cgImage: croppedCGImage, scale: image.scale, orientation: image.imageOrientation)
    }
}

private struct SmallStatPill: View {
    let title: String
    let value: String
    var usesCardBackground = false

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 10)
        .background(
            usesCardBackground ? StudyTheme.cardFallback : StudyTheme.neutralSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(StudyTheme.accent.opacity(0.28), lineWidth: 1)
        }
    }
}

private enum CalendarMonthBuilder {
    static func months(around baseMonth: Date, pastCount: Int, futureCount: Int) -> [Date] {
        let calendar = Calendar.current
        return (-pastCount...futureCount).compactMap { offset in
            calendar.date(byAdding: .month, value: offset, to: baseMonth)
        }
    }

    static func days(for month: Date) -> [Date] {
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let firstWeek = calendar.dateInterval(of: .weekOfMonth, for: interval.start),
              let lastWeek = calendar.dateInterval(of: .weekOfMonth, for: interval.end.addingTimeInterval(-1)) else {
            return []
        }

        var days: [Date] = []
        var current = firstWeek.start
        while current < lastWeek.end {
            days.append(current)
            current = calendar.date(byAdding: .day, value: 1, to: current) ?? current
        }
        return days
    }

    static func weeks(for month: Date) -> [[Date]] {
        let days = days(for: month)
        return stride(from: 0, to: days.count, by: 7).map { start in
            Array(days[start ..< min(start + 7, days.count)])
        }
    }
}

private extension StudySession {
    var timeRangeText: String {
        "\(startedAt.timeText) - \(endedAt.timeText)"
    }

    var subjectCalendarChipColor: Color {
        switch subject {
        case "数学":
            return Color(red: 0.97, green: 0.89, blue: 0.89)
        case "英語":
            return Color(red: 0.97, green: 0.91, blue: 0.87)
        case "化学":
            return Color(red: 0.9, green: 0.93, blue: 0.98)
        case "国語":
            return Color(red: 0.95, green: 0.9, blue: 0.83)
        default:
            return Color(red: 0.95, green: 0.89, blue: 0.9)
        }
    }
}

private extension Date {
    var startOfMonth: Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: self)) ?? self
    }

    var timeText: String {
        DateFormatters.timeFormatter.string(from: self)
    }

    var logDateText: String {
        DateFormatters.logDateFormatter.string(from: self)
    }

    var compactLogDateText: String {
        DateFormatters.compactLogDateFormatter.string(from: self)
    }

    var monthTitle: String {
        DateFormatters.monthFormatter.string(from: self)
    }

    var yearTitle: String {
        DateFormatters.yearFormatter.string(from: self)
    }

    var monthOnlyTitle: String {
        DateFormatters.monthOnlyFormatter.string(from: self)
    }

    var detailTitle: String {
        DateFormatters.detailFormatter.string(from: self)
    }

    var dayNumberText: String {
        DateFormatters.dayFormatter.string(from: self)
    }
}

private extension TimeInterval {
    var durationText: String {
        let totalMinutes = max(Int(self) / 60, 0)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)分"
        }
        return "\(hours)時間\(minutes)分"
    }

    var clockText: String {
        let totalSeconds = max(Int(self), 0)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }

    var calendarChipDurationText: String {
        let totalMinutes = max(Int(self) / 60, 0)
        if totalMinutes >= 60 {
            let hours = totalMinutes / 60
            let minutes = totalMinutes % 60
            return minutes == 0 ? "\(hours)h" : "\(hours)h\(minutes)m"
        }
        return "\(max(totalMinutes, 1))m"
    }
}

private enum DateFormatters {
    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static let logDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M/d (E)"
        return formatter
    }()

    static let compactLogDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M/d（E）"
        return formatter
    }()

    static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年M月"
        return formatter
    }()

    static let yearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年"
        return formatter
    }()

    static let monthOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月"
        return formatter
    }()

    static let detailFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日 (E)"
        return formatter
    }()

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "d"
        return formatter
    }()
}

private extension View {
    func cardStyle() -> some View {
        modifier(TranslucentCardStyle())
    }
}

private struct TranslucentCardStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(StudyTheme.cardFallback)
                } else {
                    shape
                        .fill(StudyTheme.cardFallback)
                }
            }
            .overlay {
                shape.stroke(StudyTheme.cardStroke, lineWidth: 0.5)
            }
    }
}

struct ContentView_Previews: PreviewProvider {
    @MainActor
    static let previewStore: StudyStore = {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(
            for: StudySessionRecord.self,
            ActiveStudySessionRecord.self,
            configurations: configuration
        )
        return StudyStore(modelContext: container.mainContext, environment: .current)
    }()

    static var previews: some View {
        ContentView()
            .environment(previewStore)
    }
}
