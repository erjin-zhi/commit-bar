import Foundation

public enum GitSource: String, Sendable, Codable, CaseIterable {
    case local, tracking
}

public struct Commit: Identifiable, Sendable, Equatable {
    public let id: String
    public let parents: [String]
    public let date: Date
    public let author: String
    public let email: String
    public let title: String

    public init(id: String, parents: [String], date: Date, author: String, email: String, title: String) {
        self.id = id
        self.parents = parents
        self.date = date
        self.author = author
        self.email = email
        self.title = title
    }
}

public struct Branch: Sendable, Equatable {
    public let name: String
    public let tip: String

    public init(name: String, tip: String) {
        self.name = name
        self.tip = tip
    }
}

public struct History: Sendable {
    public let commits: [Commit]
    public let branches: [Branch]
    public let email: String?
    public let shallow: Bool
    let currentBranch: String?

    public init(commits: [Commit], branches: [Branch], email: String?, shallow: Bool, currentBranch: String? = nil) {
        self.commits = commits
        self.branches = branches
        self.email = email
        self.shallow = shallow
        self.currentBranch = currentBranch
    }
}
