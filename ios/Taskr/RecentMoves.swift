import Foundation
import SwiftUI

struct RecentMove: Codable, Identifiable {
    let id: UUID
    let taskId: String
    let title: String
    let action: String
    /// Set when Put back should restore the previous place.
    let horizon: String?
    /// Set when Put back should reopen an archived or deleted task.
    let reopen: Bool
    let at: Date
}

enum RecentMoves {
    private static let key = "taskr.recent"

    static func all() -> [RecentMove] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let rows = try? JSONDecoder().decode([RecentMove].self, from: data) else { return [] }
        return rows
    }

    static func add(taskId: String, title: String, action: String, horizon: String?, reopen: Bool) {
        var rows = all()
        rows.insert(RecentMove(id: UUID(), taskId: taskId, title: title, action: action, horizon: horizon, reopen: reopen, at: Date()), at: 0)
        if rows.count > 20 { rows = Array(rows.prefix(20)) }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func remove(_ id: UUID) {
        let rows = all().filter { $0.id != id }
        guard let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

struct RecentMovesSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    var onChange: () async -> Void
    @State private var rows = RecentMoves.all()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if rows.isEmpty {
                    Text("Nothing yet. A swipe that moves, archives, or deletes a task shows up here.")
                        .foregroundStyle(palette.muted)
                }
                ForEach(rows) { row in
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).foregroundStyle(palette.ink)
                            Text("\(row.action) · \(DayStamp.formatTime(row.at, style: model.timeStyle))")
                                .font(.caption)
                                .foregroundStyle(palette.muted)
                        }
                        Spacer(minLength: 8)
                        Button("Put back") { Task { await undo(row) } }
                            .font(.caption.weight(.semibold))
                    }
                }
                if let error {
                    Text(error).font(.caption).foregroundStyle(palette.danger)
                }
            }
            .navigationTitle("Recent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func undo(_ row: RecentMove) async {
        struct Body: Encodable { let horizon: String; let tz: String }
        do {
            if row.reopen {
                try await model.api.postVoid("tasks/\(row.taskId)/reopen")
            } else if let horizon = row.horizon {
                try await model.api.postVoid("tasks/\(row.taskId)/horizon", body: Body(horizon: horizon, tz: TimeZone.current.identifier))
            }
            RecentMoves.remove(row.id)
            rows = RecentMoves.all()
            error = nil
            await onChange()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
