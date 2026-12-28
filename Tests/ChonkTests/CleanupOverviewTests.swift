import Testing
import Foundation
@testable import ChonkCore

@Suite("Overview totals and cleanup requests")
struct CleanupOverviewTests {
    private func cache(_ path: String, _ bytes: UInt64, _ category: CleanCategoryKind = .userEssentials, selected: Bool = true) -> CleanupCandidate {
        CleanupCandidate(
            category: category, title: path, subtitle: "", path: path, sizeBytes: bytes, itemCount: 1,
            lastModified: nil, riskTier: .safeRegenerable, isSelected: selected
        )
    }

    private func ai(_ path: String, _ bytes: UInt64, sessions: [AISession] = [], selected: Bool = true) -> AICareItem {
        AICareItem(
            toolName: "Tool", group: sessions.isEmpty ? .cachesAndVersions : .expiredSessions, title: path, path: path,
            sizeBytes: bytes, lastModified: nil, riskTier: .safeRegenerable, restoreNote: "", sessions: sessions,
            isSelected: selected
        )
    }

    private func project(_ path: String, _ bytes: UInt64, selected: Bool = true) -> PurgeArtifactCandidate {
        PurgeArtifactCandidate(
            projectName: "p", projectRootPath: "/w", artifactName: "a", artifactPath: path, ecosystem: "Node",
            sizeBytes: bytes, lastActivityDate: nil, recentlyActiveUnder7Days: false, isSelected: selected
        )
    }

    private func installer(_ path: String, _ bytes: UInt64, selected: Bool = true) -> InstallerArtifactItem {
        InstallerArtifactItem(
            fileName: "i.dmg", path: path, sourceGroup: "Downloads", kindLabel: "DMG", sizeBytes: bytes,
            lastModified: nil, isCurrentlyMounted: false, isSelected: selected
        )
    }

    @Test("Counts each path once, including nested paths and paths shared by two groups")
    func countsPathsOnce() {
        let overview = CleanupOverview(
            clean: [
                cache("/c/Yarn", 100), cache("/c/Yarn", 100, .developerTools),
                cache("/c/Google/Chrome", 30), cache("/c/Google", 50),
                cache("/c/Google-extra", 7), cache("/c/off", 1000, selected: false)
            ],
            ai: [ai("/c/Yarn/", 100), ai("/ai/cache", 5)],
            projects: [project("/w/app/dist", 20)],
            installers: []
        )
        #expect(overview[.caches].bytes == 157)
        #expect(overview[.aiTools].bytes == 5)
        #expect(overview.totalBytes == 182)
        #expect(Set(overview.entries.map(\.path)) == ["/c/Yarn", "/c/Google", "/c/Google-extra", "/ai/cache", "/w/app/dist"])
        #expect(overview.entries.count == 5)
        #expect(overview[.caches].foundCount == 6)
        #expect(overview.entries.totalBytes == overview.totalBytes)
        #expect([cache("/a", 3), cache("/a", 3), cache("/a/b", 1)].map(\.deletionEntry).withoutOverlaps().totalBytes == 3)
    }

    @Test("Lists a cache once when it also has its own named row")
    func namedCacheReplacesFolderRow() {
        let rows = CleanScanner.withoutRepeats([
            cache("/c/org.swift.swiftpm", 9), cache("/c/org.swift.swiftpm", 9, .developerTools),
            cache("/c/yarn", 8), cache("/c/Yarn", 8, .developerTools),
            cache("/c/com.spotify.client", 7), cache("/c/com.spotify.client/Data", 6, .communicationAndDesign),
            cache("/logs/DiagnosticReports", 5), cache("/logs/DiagnosticReports", 5, .systemData),
            cache("/c/Yarn-extra", 4), cache("/c/other", 3)
        ])
        #expect(rows.map(\.path) == [
            "/c/org.swift.swiftpm", "/c/Yarn", "/c/com.spotify.client/Data", "/logs/DiagnosticReports",
            "/c/Yarn-extra", "/c/other"
        ])
        #expect(rows.prefix(4).allSatisfy { $0.category != .userEssentials })
    }

    @Test("Leaving a group out keeps its selection and hands shared paths to the groups that stay")
    func excludedGroupKeepsSelection() {
        let clean = [cache("/c/one", 10), cache("/c/two", 20, selected: false), cache("/shared", 4)]
        let agents = [ai("/shared/inside", 3)]
        func overview(_ excluded: Set<CleanupGroup>) -> CleanupOverview {
            CleanupOverview(clean: clean, ai: agents, projects: [], installers: [installer("/i.dmg", 2)], excluded: excluded)
        }
        #expect(overview([]).totalBytes == 16)
        let without = overview([.caches])
        #expect(without.totalBytes == 5)
        #expect(!without[.caches].isIncluded && without[.caches].hasSelection)
        #expect(Set(without.entries.map(\.path)) == ["/shared/inside", "/i.dmg"])
        #expect(without[.caches].bytes == 14)
        #expect(overview(Set(CleanupGroup.allCases)).entries.isEmpty)
        #expect(!overview(Set(CleanupGroup.allCases)).hasSelection)
    }

    @Test("Trash never takes part, even when it is selected on the Caches screen")
    func trashIsLeftOut() {
        let trash = cache("/u/.Trash", 900, .trash)
        let overview = CleanupOverview(clean: [trash, cache("/c/one", 10)], ai: [], projects: [], installers: [])
        #expect(overview.totalBytes == 10 && overview[.caches].foundCount == 1)
        #expect(overview.entries.map(\.path) == ["/c/one"])
        #expect(trash.deletionEntry.request().modeOverride == .permanent)
    }

    @Test("Requests keep the mode override and the activity guard of every item")
    func requestsKeepGuards() throws {
        let sessions = [AISession(files: [AISessionFile(path: "/s/a.jsonl", sizeBytes: 1), AISessionFile(path: "/s/a", sizeBytes: 2)])]
        let overview = CleanupOverview(clean: [], ai: [ai("/s", 3, sessions: sessions)], projects: [], installers: [])
        let requests = overview.entries.map { $0.request() }
        #expect(requests.count == 2 && overview.totalBytes == 3)
        for request in requests {
            let guarded = try #require(request.activityGuard)
            #expect(Set(guarded.paths) == ["/s/a.jsonl", "/s/a"] && guarded.minimumIdle == AICareItem.activeSessionWindow)
        }
        let permanent = DeletionEntry(path: "/x", sizeBytes: 1, modeOverride: .permanent).request()
        #expect(permanent.modeOverride == .permanent && permanent.activityGuard == nil)

        let plain = DeletionEntry(path: "/s/a", sizeBytes: 2)
        let kept = [plain, try #require(ai("/s", 3, sessions: sessions).deletionEntries.last)].withoutOverlaps()
        #expect(kept.count == 1 && kept.first?.activityGuard != nil)
    }

    @Test("A partly finished cleanup only clears the groups with nothing selected left")
    func partialCleanup() {
        let clean = [cache("/c/one", 10), cache("/c/kept", 5, selected: false)]
        let agents = [ai("/ai/a", 1), ai("/ai/b", 1)]
        let projects = [project("/c/one/build", 3)]
        let before = CleanupOverview(clean: clean, ai: agents, projects: projects, installers: [installer("/i.dmg", 2)], excluded: [.installers])

        let gone = PathCoverage(["/c/one", "/ai/a"])
        let after = CleanupOverview(
            clean: clean.filter { !gone.covers($0.path) },
            ai: agents.compactMap { $0.removing(gone) },
            projects: projects.filter { !gone.covers($0.artifactPath) },
            installers: []
        )
        #expect(before.clearedGroups(now: after) == [.caches, .projects])
        #expect(before.clearedGroups(now: before).isEmpty)
        #expect(after[.caches].foundCount == 1 && after[.aiTools].bytes == 1 && after.totalBytes == 1)
        #expect(gone.covers("/c/one/build/x") && !gone.covers("/c/one-more") && !gone.covers("/c"))
        #expect(!PathCoverage().covers("/") && PathCoverage(["/"]).covers("/anything"))
    }

    @Test("Box scale stays between the floor and full size")
    func boxScale() {
        #expect(CleanupOverview.boxScale(bytes: 10, largest: 10) == 1)
        #expect(CleanupOverview.boxScale(bytes: 0, largest: 0) == CleanupOverview.minimumBoxScale)
        #expect(CleanupOverview.boxScale(bytes: 0, largest: 10) == CleanupOverview.minimumBoxScale)
        #expect(CleanupOverview.boxScale(bytes: 1, largest: .max) == CleanupOverview.minimumBoxScale)
        #expect(CleanupOverview.boxScale(bytes: 64, largest: 100) == 0.8)
        #expect(CleanupOverview.boxScale(bytes: 20, largest: 10) == 1)
    }

    @Test("Every screen appears once in the sidebar")
    func sidebarIsComplete() {
        let listed = AppSection.sidebarGroups.flatMap(\.sections)
        #expect(listed.count == AppSection.allCases.count && Set(listed) == Set(AppSection.allCases))
    }

    @Test("Command output larger than the pipe buffer is read in full")
    func largeCommandOutput() {
        let started = Date()
        let out = ShellRunner.run(
            executable: "/bin/sh",
            arguments: ["-c", "/usr/bin/yes 0123456789 | /usr/bin/head -c 1000000; /usr/bin/yes error | /usr/bin/head -c 200000 >&2; exit 3"],
            timeoutSeconds: 10
        )
        #expect(out.exitCode == 3)
        #expect(out.stdout.utf8.count == 1_000_000 && out.stderr.utf8.count == 200_000)
        #expect(Date().timeIntervalSince(started) < 5)

        let background = ShellRunner.run(executable: "/bin/sh", arguments: ["-c", "echo done; /bin/sleep 6 &"], timeoutSeconds: 10)
        #expect(background.exitCode == 0 && background.stdout == "done\n")
        #expect(ShellRunner.run(executable: "/bin/sleep", arguments: ["5"], timeoutSeconds: 0.2).exitCode == 124)
        #expect(!SystemStatusMonitor.sampleProcesses().top.isEmpty)
    }
}
