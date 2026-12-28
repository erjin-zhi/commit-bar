import CommitCore
import Foundation

struct ProjectFilter: Hashable {
    enum Source: String, CaseIterable {
        case all = "全部", local = "本地", remote = "远程", github = "GitHub", gitlab = "GitLab", other = "其他"

        func includes(_ item: Project, accounts: [Account]) -> Bool {
            switch self {
            case .all: return true
            case .local: return !item.isRemote
            case .remote: return item.isRemote
            case .github, .gitlab, .other:
                return item.isRemote && self == Self.remoteSource(of: item, accounts: accounts)
            }
        }

        // For display only. Never associate a manual remote with an account for authentication.
        private static func remoteSource(of item: Project, accounts: [Account]) -> Source {
            if let id = item.accountID, let account = accounts.first(where: { $0.id == id }) {
                return account.server.forge == .github ? .github : .gitlab
            }

            var address = item.location
            // Convert Git's [user@]host:path syntax, including bracketed IPv6 hosts.
            if !address.contains("://"), let separator = address.lastIndex(of: ":") {
                let path = address[separator...].dropFirst().drop(while: { $0 == "/" })
                address = "ssh://\(address[..<separator])/\(path)"
            }
            guard let url = URLComponents(string: address), let host = url.host?.lowercased() else { return .other }
            switch host {
            case "github.com", "ssh.github.com": return .github
            case "gitlab.com", "altssh.gitlab.com": return .gitlab
            default: break
            }

            // Disconnecting leaves the account ID on imported projects. Only GitLab
            // accounts support custom hosts in the existing workspace format.
            if item.accountID != nil { return .gitlab }

            // A manually entered URL may refer to a known self-hosted instance.
            // Match the whole host and base path, never a substring of the address.
            for account in accounts where account.server.forge == .gitlab {
                let base = account.server.baseURL
                guard host == base.host?.lowercased(), url.path.hasPrefix(base.path + "/") else { continue }
                if url.scheme == "ssh" || (url.port ?? 443) == (base.port ?? 443) { return .gitlab }
            }
            return .other
        }
    }

    enum Order: String, CaseIterable {
        case oldest = "最早添加", newest = "最近添加", name = "项目名称", size = "缓存从大到小", pinned = "置顶优先"
    }

    var source: Source = .all
    var search = ""
    var order: Order = .oldest

    func items(in projects: [Project], accounts: [Account] = [], pinned: Set<UUID> = [],
               sizes: [UUID: Int64] = [:]) -> [Project] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = projects.filter {
            source.includes($0, accounts: accounts) &&
                (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) ||
                 $0.location.localizedCaseInsensitiveContains(query))
        }
        // Preferences.add appends new projects and keeps a reconnected project
        // in its original position. Stable sorts retain that order for ties.
        switch order {
        case .oldest: return matches
        case .newest: return matches.reversed()
        case .name: return matches.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return matches.sorted { (sizes[$0.id] ?? -1) > (sizes[$1.id] ?? -1) }
        case .pinned: return matches.sorted { pinned.contains($0.id) && !pinned.contains($1.id) }
        }
    }
}
