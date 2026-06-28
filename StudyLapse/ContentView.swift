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

struct ContentView: View {
    @EnvironmentObject private var store: StudyStore
    @State private var selectedTab: AppTab = .home
    @State private var isShowingStartSheet = false
    @State private var calendarReselectCount = 0
    @StateObject private var cameraRecorder = CameraRecorder()

    var body: some View {
        ZStack(alignment: .bottom) {
            AppBackground()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Group {
                    switch selectedTab {
                    case .home:
                        HomeScreen()
                    case .calendar:
                        CalendarScreen(scrollToInitialPositionTrigger: calendarReselectCount)
                    case .focus:
                        FocusSessionScreen(
                            cameraRecorder: cameraRecorder,
                            openStartSheet: {
                                guard !store.hasActiveSession else { return }
                                isShowingStartSheet = true
                            }
                        )
                    case .friends:
                        FriendsScreen()
                    case .profile:
                        ProfileScreen()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            FloatingTabBar(
                selectedTab: $selectedTab,
                calendarRetapped: {
                    calendarReselectCount += 1
                },
                startTapped: {
                    selectedTab = .focus
                    guard !store.hasActiveSession else { return }
                    isShowingStartSheet = true
                }
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .sheet(isPresented: $isShowingStartSheet) {
            StartStudySheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}

private enum AppTab: String, CaseIterable {
    case home = "ホーム"
    case calendar = "カレンダー"
    case focus = "勉強"
    case friends = "フレンド"
    case profile = "マイページ"

    var icon: String {
        switch self {
        case .home: return "house"
        case .calendar: return "calendar"
        case .focus: return "plus"
        case .friends: return "person.2"
        case .profile: return "person"
        }
    }
}

private struct HomeScreen: View {
    @EnvironmentObject private var store: StudyStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(title: "StudyLapse", trailingSystemImage: "bell")

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("みんなのLog")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                        Spacer()
                        Text("\(store.sessions.count)件")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    if store.sessions.isEmpty {
                        EmptyCard(
                            title: "まだ勉強記録がありません",
                            message: "下の + ボタンから最初の勉強を始めると、ここにログが並びます。"
                        )
                    } else {
                        ForEach(store.sessions.prefix(6)) { session in
                            LogRow(session: session)
                        }
                    }
                }
                .padding(20)
                .cardStyle()
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
    }
}

private struct CalendarScreen: View {
    let scrollToInitialPositionTrigger: Int
    @State private var selectedDate = Date()
    @State private var presentedDate: Date?
    @State private var hasScrolledToInitialMonth = false
    private let weekLabels = ["日", "月", "火", "水", "木", "金", "土"]
    private let baseMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()

    private var scrollMonths: [Date] {
        CalendarMonthBuilder.months(around: baseMonth, pastCount: 120, futureCount: 120)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        Text(baseMonth.yearTitle)
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.9), in: Capsule())

                        Spacer()
                    }
                    .padding(.top, 4)

                    HStack(spacing: 0) {
                        ForEach(Array(weekLabels.enumerated()), id: \.offset) { index, label in
                            Text(label)
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(index == 0 || index == 6 ? Color.black.opacity(0.42) : Color.black.opacity(0.82))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.bottom, 6)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.black.opacity(0.08))
                            .frame(height: 1)
                    }

                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(scrollMonths, id: \.self) { month in
                            CalendarMonthSection(
                                month: month,
                                selectedDate: $selectedDate,
                                presentedDate: $presentedDate
                            )
                            .id(month)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
            .task {
                guard !hasScrolledToInitialMonth else { return }
                hasScrolledToInitialMonth = true
                proxy.scrollTo(baseMonth, anchor: .top)
            }
            .onChange(of: scrollToInitialPositionTrigger) { _, _ in
                proxy.scrollTo(baseMonth, anchor: .top)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { presentedDate != nil },
                set: { isPresented in
                    if !isPresented {
                        presentedDate = nil
                    }
                }
            )
        ) {
            if let presentedDate {
                CalendarDayDetailSheet(date: presentedDate)
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

private struct FocusSessionScreen: View {
    @EnvironmentObject private var store: StudyStore
    @ObservedObject var cameraRecorder: CameraRecorder
    let openStartSheet: () -> Void
    @State private var finalMemo = ""
    @State private var pendingEndAfterRecording = false
    @State private var isShowingFinishSheet = false

    var body: some View {
        Group {
            if let activeSession = store.activeSession, activeSession.mode == .solo {
                SoloFocusCaptureScreen(
                    activeSession: activeSession,
                    recorder: cameraRecorder,
                    finishTapped: {
                        isShowingFinishSheet = true
                    }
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
                                    gradient: [Color(red: 0.58, green: 0.43, blue: 0.24), Color(red: 0.94, green: 0.75, blue: 0.48)]
                                )

                                SessionStatusCard(
                                    title: "今日のメモ",
                                    subtitle: activeSession.memo.isEmpty ? "メモはまだありません" : activeSession.memo,
                                    gradient: [Color(red: 0.43, green: 0.31, blue: 0.2), Color(red: 0.87, green: 0.66, blue: 0.45)]
                                )
                            }
                            .padding(.horizontal, 22)

                            VStack(spacing: 12) {
                                TextField("終わる前にメモを追記", text: $finalMemo, axis: .vertical)
                                    .font(.system(size: 16, weight: .medium, design: .rounded))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 16)
                                    .background(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .fill(Color.white.opacity(0.9))
                                    )

                                Button {
                                    finishCurrentSession()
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
                saveAction: {
                    isShowingFinishSheet = false
                    finishCurrentSession()
                },
                cancelAction: {
                    isShowingFinishSheet = false
                }
            )
            .presentationDetents([.fraction(0.34)])
            .presentationDragIndicator(.visible)
        }
        .task(id: store.activeSession?.id) {
            guard let activeSession = store.activeSession else {
                cameraRecorder.stopSession()
                return
            }

            if activeSession.mode == .solo {
                cameraRecorder.prepare(shouldAutoStartRecording: true)
            } else {
                cameraRecorder.stopSession()
            }
        }
    }

    private func finishCurrentSession() {
        if cameraRecorder.isRecording {
            pendingEndAfterRecording = true
            stopRecordingAndStore()
        } else {
            finishSession()
        }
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
                pendingEndAfterRecording = false
            }
        }
    }

    private func finishSession() {
        let memo = finalMemo.trimmingCharacters(in: .whitespacesAndNewlines)
        store.endActiveSession(updatedMemo: memo.isEmpty ? nil : memo)
        finalMemo = ""
        pendingEndAfterRecording = false
    }

}

private struct FriendsScreen: View {
    @EnvironmentObject private var store: StudyStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                Text("フレンド")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .padding(.top, 18)

                HStack(spacing: 40) {
                    VStack(spacing: 8) {
                        Text("フレンド")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                        Capsule()
                            .fill(Color(red: 0.97, green: 0.47, blue: 0.62))
                            .frame(width: 92, height: 3)
                    }
                    Text("グループ")
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                FriendsNowStudyingCard()

                VStack(spacing: 0) {
                    ForEach(store.friends) { friend in
                        FriendRow(friend: friend)
                        if friend.id != store.friends.last?.id {
                            Divider().padding(.leading, 76)
                        }
                    }
                }
                .cardStyle()

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 22)
        }
    }
}

private struct ProfileScreen: View {
    @EnvironmentObject private var store: StudyStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                Text("マイページ")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .padding(.top, 18)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.86, green: 0.77, blue: 0.68), Color(red: 0.51, green: 0.41, blue: 0.34)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 104, height: 104)
                    .overlay(
                        Text("あい")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    )

                VStack(spacing: 4) {
                    Text("あい")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("高校3年生")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 14) {
                    ProfileStreakBadgeCard(snapshot: store.streakSnapshot)
                    StatCard(title: "総記録時間", value: store.totalStudyHoursText)
                }

                ProfileStreakSection(snapshot: store.streakSnapshot)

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
    }
}

private struct StartStudySheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: StudyStore

    @State private var subject = "数学"
    @State private var memo = ""
    @State private var mode: StudyMode = .solo
    @State private var friendName = ""

    private let subjects = ["数学", "英語", "国語", "化学", "物理", "日本史", "現代文"]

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
                            ForEach(subjects, id: \.self) { item in
                                Text(item).tag(item)
                            }
                        }
                        .pickerStyle(.wheel)
                        .frame(height: 120)
                        .clipped()
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("勉強スタイル")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Picker("勉強スタイル", selection: $mode) {
                            ForEach(StudyMode.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: mode == .solo ? "camera.fill" : "person.2.fill")
                            .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
                        Text(mode == .solo ? "一人勉強を選ぶと、開始と同時にタイムラプス撮影が始まって終了時にログ保存されます。" : "友達との共有や二人撮影は次のステップで実装します。今はログ記録のみです。")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if mode == .withFriends {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("誰と勉強する？")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                            TextField("例: あおい", text: $friendName)
                                .textInputAutocapitalization(.never)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("メモ")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        TextField("例: 長文2題と復習をやる", text: $memo, axis: .vertical)
                            .lineLimit(4, reservesSpace: true)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                        let didStart = store.startSession(
                            subject: subject,
                            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
                            mode: mode,
                            friendName: friendName.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        if didStart {
                            dismiss()
                        }
                    } label: {
                        Text(store.hasActiveSession ? "勉強中のセッションを終了してください" : "この内容で勉強を始める")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(canStart ? Color(red: 0.97, green: 0.47, blue: 0.62) : Color.gray.opacity(0.45))
                            )
                    }
                    .disabled(!canStart)
                }
                .padding(22)
            }
            .background(AppBackground().ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var canStart: Bool {
        guard !store.hasActiveSession else { return false }
        if mode == .withFriends {
            return !friendName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }
}

private struct SelectedDaySummary: View {
    @EnvironmentObject private var store: StudyStore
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
            .background(AppBackground().ignoresSafeArea())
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
    @EnvironmentObject private var store: StudyStore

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

private struct FloatingTabBar: View {
    @Binding var selectedTab: AppTab
    let calendarRetapped: () -> Void
    let startTapped: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button {
                    if tab == .focus {
                        startTapped()
                    } else if tab == .calendar && selectedTab == .calendar {
                        calendarRetapped()
                    } else {
                        selectedTab = tab
                    }
                } label: {
                    VStack {
                        if tab == .focus {
                            Circle()
                                .fill(Color(red: 0.97, green: 0.47, blue: 0.62))
                                .frame(width: 58, height: 58)
                                .overlay(
                                    Image(systemName: tab.icon)
                                        .font(.title2.weight(.bold))
                                        .foregroundStyle(.white)
                                )
                                .offset(y: -22)
                        } else {
                            Image(systemName: tab.icon)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(selectedTab == tab ? Color(red: 0.97, green: 0.47, blue: 0.62) : .secondary)
                        }

                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(selectedTab == tab ? Color(red: 0.97, green: 0.47, blue: 0.62) : .secondary)
                            .offset(y: tab == .focus ? -18 : 0)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxHeight: 55) // 下の高さを変更できるよ
        .background {
            Rectangle()
                .fill(Color.white)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

private struct AppBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.99, green: 0.97, blue: 0.94),
                Color(red: 1.0, green: 0.99, blue: 0.98),
                Color(red: 0.98, green: 0.95, blue: 0.93)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(Color.white.opacity(0.45))
                .frame(width: 220, height: 220)
                .blur(radius: 8)
                .offset(x: 90, y: -50)
        }
        .overlay(alignment: .bottomLeading) {
            Circle()
                .fill(Color(red: 1.0, green: 0.84, blue: 0.78).opacity(0.22))
                .frame(width: 280, height: 280)
                .blur(radius: 10)
                .offset(x: -120, y: 120)
        }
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
                .foregroundStyle(.black.opacity(0.75))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct StreakCard: View {
    let snapshot: StreakSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("連続記録")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("\(snapshot.currentDays)")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
                        Text("日")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
                    }
                    Text(snapshot.statusMessage)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { index in
                            Image(systemName: "flame.fill")
                                .font(.title2)
                                .foregroundStyle(index < min(max(snapshot.currentDays, 1), 7) ? Color(red: 0.99, green: 0.48, blue: 0.57) : Color.gray.opacity(0.32))
                        }
                    }

                    Label("\(snapshot.availableTickets)枚", systemImage: "shield.fill")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(red: 1.0, green: 0.94, blue: 0.95), in: Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SmallStatPill(title: "最長", value: "\(snapshot.bestDays)日")
                    SmallStatPill(title: "今週", value: "\(snapshot.studyDaysThisWeek)/7日")
                    SmallStatPill(title: "チケット", value: "\(snapshot.availableTickets)枚")
                }

                ProgressView(value: snapshot.progressToNextMilestone)
                    .tint(Color(red: 0.97, green: 0.47, blue: 0.62))

                Text(snapshot.isAtRiskToday ? "今日はまだ記録がありません。日付が変わる前に1回やれば継続できます。" : snapshot.protectionMessage)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(snapshot.isAtRiskToday ? Color(red: 0.79, green: 0.34, blue: 0.38) : .secondary)
            }
        }
        .padding(20)
        .cardStyle()
    }
}

private struct LogRow: View {
    @EnvironmentObject private var store: StudyStore
    let session: StudySession
    @State private var isShowingPlayer = false

    private var recordingURL: URL? {
        store.recordingURL(for: session)
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(session.startedAt.logDateText)
                    .font(.system(size: 16, weight: .bold, design: .rounded))

                HStack(spacing: 10) {
                    Label(session.timeRangeText, systemImage: "clock")
                    Label(session.duration.durationText, systemImage: "hourglass")
                }
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TagChip(text: session.subject, color: Color(red: 0.89, green: 0.94, blue: 1.0), textColor: Color(red: 0.31, green: 0.45, blue: 0.7))
                    TagChip(
                        text: session.mode == .solo ? "# 一人で集中" : "# \(session.friendName.isEmpty ? "友達と勉強" : session.friendName)",
                        color: Color(red: 1.0, green: 0.95, blue: 0.95),
                        textColor: Color(red: 0.72, green: 0.45, blue: 0.45)
                    )
                }

                if !session.memo.isEmpty {
                    Text(session.memo)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.black.opacity(0.6))
                        .lineLimit(2)
                }

                if session.recordingFileName != nil {
                    HStack(spacing: 10) {
                        Label("動画あり", systemImage: "video.fill")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))

                        Button {
                            isShowingPlayer = true
                        } label: {
                            Label("再生", systemImage: "play.circle.fill")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.black.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()

            Button {
                if recordingURL != nil {
                    isShowingPlayer = true
                }
            } label: {
                SessionThumbnailCard(session: session, recordingURL: recordingURL)
                    .frame(width: 112, height: 84)
            }
            .buttonStyle(.plain)
            .disabled(recordingURL == nil)
        }
        .padding(.vertical, 8)
        .fullScreenCover(isPresented: $isShowingPlayer) {
            if let recordingURL {
                VideoPlaybackSheet(session: session, videoURL: recordingURL)
            }
        }
    }
}

private struct SessionStatusCard: View {
    let title: String
    let subtitle: String
    let gradient: [Color]

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: gradient, startPoint: .topTrailing, endPoint: .bottomLeading))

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
                .foregroundStyle(Color.black.opacity(0.82))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(StudyMediaLayout.videoAspectRatio, contentMode: .fit)
        .padding(.horizontal, 18)
        .background(
            LinearGradient(
                colors: [Color(red: 0.28, green: 0.26, blue: 0.33), Color(red: 0.13, green: 0.12, blue: 0.17)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }
}

private struct SoloFocusCaptureScreen: View {
    let activeSession: ActiveStudySession
    @ObservedObject var recorder: CameraRecorder
    let finishTapped: () -> Void

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .topLeading) {
                SoloFocusCameraStage(recorder: recorder)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 22) {
                        Text(activeSession.subject)
                            .font(.system(size: 23, weight: .medium, design: .rounded))
                            .foregroundStyle(.black)
                            .lineLimit(2)

                        LiveTimerText(startedAt: activeSession.startedAt, fontSize: 23)
                            .foregroundStyle(.black)

                        Spacer(minLength: 0)

                        if recorder.accessState == .granted {
                            Button {
                                recorder.switchCamera()
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath.camera")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.black.opacity(0.78))
                                    .frame(width: 38, height: 38)
                                    .background(Color.white.opacity(0.78), in: Circle())
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(Color.white.opacity(0.42))

                    Spacer()
                }

                VStack {
                    Spacer()

                    HStack {
                        Button {
                            finishTapped()
                        } label: {
                            Text("終了する")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 16)
                                .background(Color(red: 0.97, green: 0.47, blue: 0.62), in: Capsule())
                        }

                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 86)
        }
    }
}

private struct SoloFocusCameraStage: View {
    @ObservedObject var recorder: CameraRecorder

    var body: some View {
        Group {
            switch recorder.accessState {
            case .granted:
                ZStack {
                    CameraPreviewView(session: recorder.session)

                    Color.white.opacity(0.12)

                    LinearGradient(
                        colors: [Color.white.opacity(0.18), .clear, Color.black.opacity(0.16)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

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
                    .foregroundStyle(Color.black.opacity(0.8))

                Text(title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)

                Text(subtitle)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(.black.opacity(0.66))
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
    @Binding var memo: String
    let saveAction: () -> Void
    let cancelAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule()
                .fill(Color.black.opacity(0.08))
                .frame(width: 42, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)

            Text("勉強を終了して保存")
                .font(.system(size: 24, weight: .bold, design: .rounded))

            TextField("メモを追記", text: $memo, axis: .vertical)
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color(red: 0.98, green: 0.97, blue: 0.95), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            HStack(spacing: 12) {
                Button("戻る") {
                    cancelAction()
                }
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.black.opacity(0.72))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button("保存して終了") {
                    saveAction()
                }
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
        .presentationBackground(Color.white)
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
            LinearGradient(
                colors: [Color(red: 0.27, green: 0.24, blue: 0.34), Color(red: 0.16, green: 0.15, blue: 0.2)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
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
            .background(Color.white.opacity(0.92))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.black.opacity(0.05), lineWidth: 1)
            )
        }
    }
}

private struct CalendarCell: View {
    @EnvironmentObject private var store: StudyStore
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
        sessions.first { $0.recordingFileName != nil }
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
                            .foregroundStyle(Color.black.opacity(0.45))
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
            return Color.white.opacity(0.5)
        }
        if isSelected {
            return Color(red: 1.0, green: 0.96, blue: 0.97)
        }
        return Color.white.opacity(0.92)
    }

    private var dayNumberColor: Color {
        if isSelected {
            return .white
        }
        if !isInMonth {
            return Color.black.opacity(0.28)
        }
        return isToday ? Color.black.opacity(0.56) : Color.black.opacity(0.42)
    }

    private var dayNumberBackground: Color {
        isSelected
        ? Color(red: 0.97, green: 0.47, blue: 0.62)
        : .clear
    }
}

private struct CalendarWeekRow: View {
    @EnvironmentObject private var store: StudyStore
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
                .fill(
                    LinearGradient(
                        colors: [Color.black.opacity(0.14), Color.black.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .aspectRatio(StudyMediaLayout.calendarCellThumbnailAspectRatio, contentMode: .fit)
    }
}

private struct FriendRow: View {
    let friend: FriendProfile

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(friend.accent)
                .frame(width: 52, height: 52)
                .overlay(
                    Text(String(friend.name.prefix(1)))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                )

            VStack(alignment: .leading, spacing: 6) {
                Text(friend.name)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text("\(friend.grade) ・ \(friend.streakDays)日連続中！")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)

                if friend.isStudying {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                        Text("今勉強中")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.green.opacity(0.9))
                        if let subject = friend.currentSubject {
                            Text(subject)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.black.opacity(0.65))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.06), in: Capsule())
                        }
                    }
                } else {
                    Text(friend.statusMessage)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { index in
                        Image(systemName: "flame.fill")
                            .foregroundStyle(index < min(friend.streakDays, 5) ? Color(red: 0.99, green: 0.48, blue: 0.57) : Color.gray.opacity(0.32))
                    }
                }

                if friend.isStudying, let startedAt = friend.studyStartedAt {
                    LiveTimerText(startedAt: startedAt, fontSize: 16)
                } else {
                    Text("オフライン")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
    }
}

private struct StatCard: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .cardStyle()
    }
}

private struct ProfileStreakBadgeCard: View {
    let snapshot: StreakSnapshot

    var body: some View {
        VStack(spacing: 12) {
            Text("連続記録")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)

            ZStack {
                Image(systemName: "flame.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 94, height: 94)
                    .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))

                Text("\(snapshot.currentDays)")
                    .font(.system(size: 30, weight: .medium, design: .rounded))
                    .foregroundStyle(.black)
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                    .offset(y: 10)
                    .frame(width: 54)
            }

            Text(snapshot.statusMessage)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .top)
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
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
                .foregroundStyle(Color.black.opacity(0.72))
            Text(title)
                .font(.system(size: 17, weight: .medium, design: .rounded))
            Spacer()
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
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
                .fill(
                    LinearGradient(
                        colors: [accent, accent.opacity(0.55), Color.white.opacity(0.35)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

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

                Circle()
                    .fill(Color.black.opacity(0.5))
                    .frame(width: 34, height: 34)
                    .overlay(
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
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
    @Environment(\.dismiss) private var dismiss
    let session: StudySession
    let videoURL: URL
    @State private var player: AVPlayer

    init(session: StudySession, videoURL: URL) {
        self.session = session
        self.videoURL = videoURL
        _player = State(initialValue: AVPlayer(url: videoURL))
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomLeading) {
                Color.black
                    .ignoresSafeArea()

                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)

                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.12), Color.black.opacity(0.8)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(maxWidth: .infinity, maxHeight: 240, alignment: .bottom)
                .allowsHitTesting(false)
                .frame(maxHeight: .infinity, alignment: .bottom)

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
            .navigationTitle("タイムラプス")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            player.play()
        }
        .onDisappear {
            player.pause()
        }
    }
}

private struct EmptyCard: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Text(message)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                            .foregroundStyle(Color(red: 0.97, green: 0.47, blue: 0.62))
                    }

                    ProgressView(value: summary.totalStudyTime == 0 ? 0 : item.totalTime / summary.totalStudyTime)
                        .tint(Color(red: 0.97, green: 0.47, blue: 0.62))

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
                let cgImage = try generator.copyCGImage(
                    at: CMTime(seconds: midpoint, preferredTimescale: 600),
                    actualTime: nil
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

private struct ProfileStreakSection: View {
    let snapshot: StreakSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ストリーク詳細")
                .font(.system(size: 22, weight: .bold, design: .rounded))

            HStack(spacing: 12) {
                SmallStatPill(title: "最長記録", value: "\(snapshot.bestDays)日")
                SmallStatPill(title: "今週", value: "\(snapshot.studyDaysThisWeek)/7日")
                SmallStatPill(title: "保護", value: "\(snapshot.availableTickets)枚")
            }

            ProgressView(value: snapshot.progressToNextMilestone)
                .tint(Color(red: 0.97, green: 0.47, blue: 0.62))

            Text(snapshot.statusMessage)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

            Text(snapshot.isAtRiskToday ? "今日はまだ勉強記録がありません。0:00までに1回記録すれば連続日数は続きます。" : snapshot.protectionMessage)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(snapshot.isAtRiskToday ? Color(red: 0.79, green: 0.34, blue: 0.38) : .secondary)
        }
        .padding(20)
        .cardStyle()
    }
}

private struct SmallStatPill: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 10)
        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.white.opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Color.black.opacity(0.05), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.06), radius: 16, y: 6)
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
        return StudyStore(modelContext: container.mainContext)
    }()

    static var previews: some View {
        ContentView()
            .environmentObject(previewStore)
    }
}
