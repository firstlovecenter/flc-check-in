import Foundation

public struct AttendanceExportRow: Sendable, Equatable {
    public let memberName: String
    public let role: String
    public let unit: String
    public let status: String
    public let method: String
    public let checkedInAt: String
    public let manualReason: String
    public let absenceNote: String
    public let riskyDevice: String

    public init(
        memberName: String,
        role: String,
        unit: String,
        status: String,
        method: String,
        checkedInAt: String,
        manualReason: String,
        absenceNote: String,
        riskyDevice: String
    ) {
        self.memberName = memberName
        self.role = role
        self.unit = unit
        self.status = status
        self.method = method
        self.checkedInAt = checkedInAt
        self.manualReason = manualReason
        self.absenceNote = absenceNote
        self.riskyDevice = riskyDevice
    }
}

public enum CSVExporter {
    public static func buildEventCSV(
        records: [CheckinRecordRow],
        scopeProfiles: [MemberProfileRow],
        absenceNotes: [String: String],
        riskyMemberIds: Set<String>
    ) -> String {
        var rows: [AttendanceExportRow] = []
        var seen = Set<String>()

        for rec in records {
            seen.insert(rec.member_id)
            rows.append(AttendanceExportRow(
                memberName: rec.member_name ?? rec.member_id,
                role: rec.member_role ?? "",
                unit: rec.member_unit_name ?? "",
                status: "Present",
                method: rec.method.rawValue,
                checkedInAt: rec.checked_in_at,
                manualReason: rec.manual_reason ?? "",
                absenceNote: "",
                riskyDevice: riskyMemberIds.contains(rec.member_id) ? "Yes" : "No"
            ))
        }

        for profile in scopeProfiles where !seen.contains(profile.id) {
            rows.append(AttendanceExportRow(
                memberName: profile.fullName,
                role: profile.roles?.first ?? "",
                unit: profile.primaryUnitName,
                status: "Absent",
                method: "",
                checkedInAt: "",
                manualReason: "",
                absenceNote: absenceNotes[profile.id] ?? "",
                riskyDevice: "No"
            ))
        }

        var lines: [String] = [
            ["Name", "Role", "Unit", "Status", "Method", "Checked In At", "Manual Reason", "Absence Note", "Risky Device"]
                .map(escapeField)
                .joined(separator: ",")
        ]

        for r in rows {
            lines.append([
                r.memberName,
                r.role,
                r.unit,
                r.status,
                r.method,
                r.checkedInAt,
                r.manualReason,
                r.absenceNote,
                r.riskyDevice,
            ].map(escapeField).joined(separator: ","))
        }

        return lines.joined(separator: "\r\n")
    }

    public static func escapeField(_ value: String) -> String {
        let needsQuotes = value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r")
        guard needsQuotes else { return value }
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
