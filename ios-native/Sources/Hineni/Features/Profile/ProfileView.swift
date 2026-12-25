#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

struct ProfileView: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @EnvironmentObject private var appState: AppState

    @State private var member: GraphMember?
    @State private var stats: AttendanceStats?
    @State private var attendedEvents: [CheckinEventRow] = []
    @State private var isLoadingStats = false

    private var user: AppUser? { appState.currentUser }

    private var hierarchyEntries: [(id: String, level: ScopeLevel, name: String, role: String)] {
        guard let member else { return [] }
        var out: [(id: String, level: ScopeLevel, name: String, role: String)] = []
        var seen = Set<String>()
        let pushAll: (ScopeLevel, [ChurchNodeRef], String) -> Void = { lvl, refs, role in
            for ref in refs {
                guard let name = ref.name, !name.isEmpty else { continue }
                let k = "\(lvl.rawValue):\(ref.id):\(role)"
                guard seen.insert(k).inserted else { continue }
                out.append((id: k, level: lvl, name: name, role: role))
            }
        }
        pushAll(.denomination, member.leadsDenomination, "Leader")
        pushAll(.denomination, member.isAdminForDenomination, "Admin")
        pushAll(.oversight, member.leadsOversight, "Leader")
        pushAll(.oversight, member.isAdminForOversight, "Admin")
        pushAll(.campus, member.leadsCampus, "Leader")
        pushAll(.campus, member.isAdminForCampus, "Admin")
        pushAll(.stream, member.leadsStream, "Leader")
        pushAll(.stream, member.isAdminForStream, "Admin")
        pushAll(.council, member.leadsCouncil, "Leader")
        pushAll(.council, member.isAdminForCouncil, "Admin")
        pushAll(.governorship, member.leadsGovernorship, "Leader")
        pushAll(.governorship, member.isAdminForGovernorship, "Admin")
        pushAll(.bacenta, member.leadsBacenta, "Leader")

        for assignment in member.specialistRoles ?? [] {
            guard !assignment.churchName.isEmpty else { continue }
            let k = "\(assignment.level.rawValue):\(assignment.churchId):\(assignment.roleCode)"
            guard seen.insert(k).inserted else { continue }
            out.append((id: k, level: assignment.level, name: assignment.churchName, role: assignment.displayRole))
        }

        if let b = member.bacenta, let bname = b.name, !bname.isEmpty {
            let k = "bacenta:\(b.id):Member"
            if seen.insert(k).inserted {
                out.append((id: k, level: .bacenta, name: bname, role: "Member"))
            }
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let user {
                    HineniCard(padding: 20) {
                        VStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .stroke(HineniTheme.brandPink.opacity(0.35), lineWidth: 2)
                                    .frame(width: 82, height: 82)
                                AvatarInitialsView(
                                    name: member?.displayName ?? user.fullName,
                                    imageURL: member?.pictureUrl ?? user.pictureUrl,
                                    size: 74
                                )
                            }

                            VStack(spacing: 4) {
                                Text(tr(member.map { [$0.titleName, $0.firstName, $0.middleName, $0.lastName].compactMap { $0 }.joined(separator: " ") } ?? user.fullName))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(HineniTheme.foreground)
                                    .multilineTextAlignment(.center)
                                if let email = member?.email ?? user.email {
                                    Text(tr(email))
                                        .font(.caption)
                                        .foregroundStyle(HineniTheme.mutedForeground)
                                }
                                if let unit = appState.activeHat?.displayName ?? user.unitName {
                                    StatusPill(text: unit, color: HineniTheme.brandPink)
                                        .padding(.top, 4)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    PoimenSectionCard(title: "Profile Setup", systemImage: "person.crop.circle.badge.checkmark", tone: HineniTheme.brandPink) {
                        VStack(spacing: 14) {
                            FaceSetupRow()
                            if AppState.hasOwnSettings { BiometricLoginRow() }
                        }
                        .padding(10)
                    }

                    PoimenSectionCard(title: "Attendance Summary", systemImage: "checkmark.seal.fill", tone: HineniTheme.present) {
                        SkeletonHandoff(isLoading: isLoadingStats) {
                            HStack(spacing: 12) {
                                SkeletonBlock(height: 62, cornerRadius: 12)
                                SkeletonBlock(height: 62, cornerRadius: 12)
                            }
                            .padding(8)
                        } content: {
                            if let stats {
                                VStack(spacing: 0) {
                                    HStack(spacing: 12) {
                                        statTile(label: "Present", value: "\(stats.presentCount)", color: HineniTheme.present)
                                        statTile(
                                            label: "Absent",
                                            value: "\(stats.absentCount)",
                                            color: stats.absentCount > 0 ? HineniTheme.absent : HineniTheme.foreground
                                        )
                                    }
                                    .padding(8)

                                    if let last = stats.lastCheckIn, !last.isEmpty {
                                        Divider().padding(.horizontal, 8)
                                        HStack {
                                            Text(tr("Last Check-In"))
                                                .font(.caption)
                                                .foregroundStyle(HineniTheme.mutedForeground)
                                            Spacer()
                                            Text(tr(HineniFormatting.formatShortTime(last)))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(HineniTheme.foreground)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                    }
                                }
                            } else {
                                Text(tr("No attendance records yet."))
                                    .font(.subheadline)
                                    .foregroundStyle(HineniTheme.mutedForeground)
                                    .padding(12)
                            }
                        }
                    }

                    if !hierarchyEntries.isEmpty || !appState.availableHats.isEmpty {
                        let entries = !hierarchyEntries.isEmpty
                            ? hierarchyEntries
                            : appState.availableHats.map { (id: $0.key, level: $0.level, name: $0.name, role: $0.source == .admin ? "Admin" : "Leader") }

                        PoimenSectionCard(title: "Church Roles & Hierarchies", systemImage: "building.columns.fill", tone: HineniTheme.accentChurches) {
                            TrailingCountPill(text: "\(entries.count)", color: HineniTheme.brandPink)
                        } content: {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { idx, item in
                                if idx > 0 { Divider().padding(.horizontal, 8) }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tr(item.level.displayName.uppercased()))
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(HineniTheme.mutedForeground)
                                        Text(tr(item.name))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(HineniTheme.foreground)
                                    }
                                    Spacer()
                                    StatusPill(
                                        text: item.role,
                                        color: item.role == "Leader" ? HineniTheme.brandPink : HineniTheme.color(for: item.level)
                                    )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                            }
                        }
                    }

                    if let member,
                       (member.phoneNumber != nil || member.whatsappNumber != nil || member.email != nil) {
                        PoimenSectionCard(title: "Contact", systemImage: "phone.fill", tone: HineniTheme.accentMembers) {
                            VStack(alignment: .leading, spacing: 8) {
                                if let phone = member.phoneNumber, !phone.isEmpty {
                                    contactRow("Phone", phone)
                                }
                                if let wa = member.whatsappNumber, !wa.isEmpty, wa != member.phoneNumber {
                                    contactRow("WhatsApp", wa)
                                }
                                if let email = member.email, !email.isEmpty {
                                    contactRow("Email", email)
                                }
                            }
                            .padding(10)
                        }
                    }

                    if !attendedEvents.isEmpty {
                        PoimenSectionCard(title: "Recent Attended Events", systemImage: "clock.arrow.circlepath", tone: HineniTheme.present) {
                            ForEach(Array(attendedEvents.prefix(8).enumerated()), id: \.element.id) { idx, evt in
                                if idx > 0 { Divider().padding(.horizontal, 8) }
                                NavigationLink {
                                    EventDashboardView(eventId: evt.id, initialEvent: evt)
                                } label: {
                                    PoimenActionRowLabel(
                                        title: evt.name,
                                        subtitle: HineniFormatting.formatTimeRange(startsAt: evt.starts_at, endsAt: evt.ends_at),
                                        systemImage: "checkmark.circle.fill",
                                        tone: HineniTheme.present
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if AppState.hasOwnSettings {
                    PoimenSectionCard(title: "Language", systemImage: "globe", tone: HineniTheme.mutedForeground) {
                        LanguagePicker().padding(10)
                    }

                    PoimenSectionCard(title: "Appearance & Account", systemImage: "moon.stars.fill", tone: HineniTheme.mutedForeground) {
                        VStack(spacing: 12) {
                            SquashToggle(
                                title: "Dark Mode",
                                subtitle: "Preference: \(appState.themePreference.label)",
                                isOn: Binding(
                                    get: {
                                        appState.themePreference == .dark ||
                                            (appState.themePreference == .system && systemColorScheme == .dark)
                                    },
                                    set: { isDark in
                                        appState.setTheme(isDark ? .dark : .light)
                                    }
                                )
                            )

                            TabPillGlide(
                                items: ThemePreference.allCases,
                                selection: Binding(
                                    get: { appState.themePreference },
                                    set: { appState.setTheme($0) }
                                )
                            ) { pref in
                                pref.label
                            }

                            HoldToConfirmButton(
                                title: "Hold to Sign Out",
                                holdingTitle: "Signing out…",
                                systemImage: "rectangle.portrait.and.arrow.right",
                                tint: HineniTheme.absent
                            ) {
                                appState.signOut()
                            }
                        }
                        .padding(10)
                    }
                    }
                }
            }
            .padding(16)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .navigationTitle(tr("Profile"))
        .refreshable {
            await loadProfileData()
        }
        .task {
            await loadProfileData()
        }
    }

    private func statTile(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr(label.uppercased()))
                .font(.caption2.weight(.bold))
                .foregroundStyle(HineniTheme.mutedForeground)
            Text(tr(value))
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(HineniTheme.secondarySurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func contactRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(tr(label))
                .font(.caption)
                .foregroundStyle(HineniTheme.mutedForeground)
            Spacer()
            Text(tr(value))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(HineniTheme.foreground)
        }
    }

    private func loadProfileData() async {
        guard let user else { return }
        isLoadingStats = true
        defer { isLoadingStats = false }
        let resolvedMember = try? await MemberDirectoryService.shared.resolveCurrentMember(user: user, forceRefresh: true)
        member = resolvedMember
        if let resolvedMember {
            appState.applyGraphMember(resolvedMember)
        }
        let memberId = resolvedMember?.id ?? user.graphMemberId ?? user.userId
        async let statsTask = SupabaseClient.shared.getAttendanceStats(graphMemberId: memberId)
        async let eventsTask = SupabaseClient.shared.listEventsAttendedByMember(memberId: memberId)
        stats = try? await statsTask
        attendedEvents = (try? await eventsTask) ?? []
    }
}
#endif
