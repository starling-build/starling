// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Where a site's pages come from, and where edits go. Two stores: the
// built site, fetched as files (a tab on GitHub Pages, or the native app
// pointed at a URL) — read-only; and the cloned repository on disk, which
// the native app edits, builds and publishes with git. The reader is the
// same over both; it shows Edit, New page and Publish only where the
// store can write.

import OfficeText
import Flutter
import Foundation

struct SiteError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) {
        #if os(Windows)
        // Every Sites action needs git; without it, say what to install.
        description = SiteGitTool.windowsGit() == nil ? s.trimmingWhitespace() + " " + SiteGitTool.missingOnWindows : s
        #else
        description = s
        #endif
    }
}

protocol SiteStore: AnyObject {
    /// Where the site is served, with a slash at both ends.
    var base: String { get }
    var canEdit: Bool { get }
    func manifest(_ done: @escaping (Result<SiteManifest, SiteError>) -> Void)
    func page(_ slug: String, _ done: @escaping (Result<SitePage, SiteError>) -> Void)
    func search(_ done: @escaping (Result<[SiteSearchEntry], SiteError>) -> Void)
    /// One further part of a page published in parts: its paragraphs.
    func chunk(_ file: String, _ done: @escaping (Result<[RichParagraph], SiteError>) -> Void)
    /// Store the page; answers with nil, or the message to show.
    func save(_ slug: String, _ page: SitePage, _ done: @escaping (String?) -> Void)
    /// A new page under `parent` (nil: top level); answers with its slug.
    func createPage(title: String, under parent: String?, _ done: @escaping (Result<String, SiteError>) -> Void)
    /// Build and upload, with progress and actionable recovery guidance.
    func publish(message: String, progress: @escaping (SitePublishStage) -> Void, control: SitePublishControl, _ done: @escaping (SitePublishIssue?) -> Void)
    /// A new page from a document (a .docx imported); answers with its slug.
    func importPage(title: String, page: SitePage, under parent: String?, _ done: @escaping (Result<String, SiteError>) -> Void)
    func previewUpdate(_ slug: String, page: SitePage, _ done: @escaping (Result<SiteRevision, SiteError>) -> Void)
    func applyUpdate(_ revision: SiteRevision, _ done: @escaping (String?) -> Void)
    func rename(_ slug: String, to title: String, _ done: @escaping (String?) -> Void)
    /// Remove a page; its children move up to its parent.
    func delete(_ slug: String, _ done: @escaping (String?) -> Void)
    /// Move a page one place among its siblings (`by` -1 up, +1 down).
    func move(_ slug: String, by: Int, _ done: @escaping (String?) -> Void)
    func setHome(_ slug: String, replacing expected: String, _ done: @escaping (String?) -> Void)
    /// The page's own abstract, cover picture (a file under pages/) and date
    /// for the blog front page. An empty value goes back to the automatic rule.
    func setPostOptions(_ slug: String, summary: String, cover: String, date: String, _ done: @escaping (String?) -> Void)
}

extension SiteStore {
    func chunk(_ file: String, _ done: @escaping (Result<[RichParagraph], SiteError>) -> Void) { done(.failure(SiteError("This site has no parts."))) }
    func previewUpdate(_ slug: String, page: SitePage, _ done: @escaping (Result<SiteRevision, SiteError>) -> Void) { done(.failure(SiteError("This site is read-only here."))) }
    func applyUpdate(_ revision: SiteRevision, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
    func save(_ slug: String, _ page: SitePage, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
    func createPage(title: String, under parent: String?, _ done: @escaping (Result<String, SiteError>) -> Void) { done(.failure(SiteError("This site is read-only here."))) }
    func publish(message: String, progress: @escaping (SitePublishStage) -> Void, control: SitePublishControl, _ done: @escaping (SitePublishIssue?) -> Void) { done(.setup("This site is read-only here.")) }
    func importPage(title: String, page: SitePage, under parent: String?, _ done: @escaping (Result<String, SiteError>) -> Void) { done(.failure(SiteError("This site is read-only here."))) }
    func rename(_ slug: String, to title: String, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
    func delete(_ slug: String, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
    func move(_ slug: String, by: Int, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
    func setHome(_ slug: String, replacing expected: String, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
    func setPostOptions(_ slug: String, summary: String, cover: String, date: String, _ done: @escaping (String?) -> Void) { done("This site is read-only here.") }
}

/// The built site, by URL: `base` + manifest.json, pages/<slug>.json,
/// search.json. In a tab the base is a path on the same origin; natively
/// it may be a whole URL.
final class StaticSiteStore: SiteStore {
    let base: String
    let canEdit = false
    private let transport: WikiTransport

    init(base: String) {
        self.base = base.hasSuffix("/") ? base : base + "/"
        #if os(WASI)
        transport = WebTransport()
        #else
        transport = NativeTransport()
        #endif
        // A picture of a built page is a file beside it (`dataFile`): fetched when the layout is about to draw it.
        let t = transport, b = self.base
        RichLayout.pictureFetcher = { file, done in
            t.request("GET", b + SiteFiles.pagesDir + "/" + file, body: nil, contentType: nil) { r in done(r.ok ? r.body : nil) }
        }
    }

    func chunk(_ file: String, _ done: @escaping (Result<[RichParagraph], SiteError>) -> Void) {
        fetch(SiteFiles.pagesDir + "/" + file) { r in
            switch r {
            case .failure(let e): done(.failure(e))
            case .success(let data):
                SiteTiming.mark("chunk-fetched \(file) \(data.count)")
                if let p = try? RichDocumentEnvelope.decodeParagraphs(data) { SiteTiming.mark("chunk-decoded \(file)"); done(.success(p)) }
                else { done(.failure(SiteError("A part of this page cannot be read."))) }
            }
        }
    }

    private func fetch(_ file: String, _ done: @escaping (Result<Data, SiteError>) -> Void) {
        transport.request("GET", base + file, body: nil, contentType: nil) { r in
            done(r.ok ? .success(r.body) : .failure(SiteError("\(file): HTTP \(r.status)")))
        }
    }

    func manifest(_ done: @escaping (Result<SiteManifest, SiteError>) -> Void) {
        fetch(SiteFiles.manifest) { r in
            done(r.flatMap { data in
                do { return .success(try JSONDecoder().decode(SiteManifest.self, from: data)) }
                catch { return .failure(SiteError("manifest.json: \(error)")) }
            })
        }
    }

    func page(_ slug: String, _ done: @escaping (Result<SitePage, SiteError>) -> Void) {
        fetch(SiteFiles.pagePath(slug)) { r in
            SiteTiming.mark("page-fetched")
            done(r.flatMap { data in
                SiteFiles.decodePage(data).map { .success($0) } ?? .failure(SiteError("This page's content cannot be read by this build."))
            })
        }
    }

    func search(_ done: @escaping (Result<[SiteSearchEntry], SiteError>) -> Void) {
        fetch(SiteFiles.search) { r in
            done(r.flatMap { data in
                do { return .success(try JSONDecoder().decode([SiteSearchEntry].self, from: data)) }
                catch { return .failure(SiteError("search.json: \(error)")) }
            })
        }
    }
}

#if !os(WASI)
/// The cloned repository: pages read and written as files, the manifest
/// made from site.json, search over the pages themselves, and Publish =
/// build into `docs/` (or `out`), commit, push.
final class LocalSiteStore: SiteStore {
    let repo: String
    /// Where the build goes, relative to the repo: what GitHub Pages serves.
    let out: String
    let webStage: String?
    let base = "/"
    let canEdit = true
    private var openedStorage: [String: String] = [:]

    init(repo: String, out: String = "docs", webStage: String? = nil) {
        self.repo = repo.hasSuffix("/") ? String(repo.dropLast()) : repo
        self.out = out
        self.webStage = webStage ?? SiteBuilder.defaultWebStage()
    }

    func manifest(_ done: @escaping (Result<SiteManifest, SiteError>) -> Void) {
        // Resolving local draft storage calls Git. Do not pump the Cocoa event
        // loop through Process.waitUntilExit while the initial widget mounts.
        let repo = repo
        let worker = Thread {
            let result: Result<SiteManifest, SiteError>
            do { result = .success(try SiteUnpublishedDrafts.authorManifest(repo: repo)) }
            catch { result = .failure(SiteError("\(error)")) }
            DispatchQueue.main.async { done(result) }
        }
        worker.name = "Starling author contents"
        worker.stackSize = 8 * 1024 * 1024
        worker.start()
    }

    func page(_ slug: String, _ done: @escaping (Result<SitePage, SiteError>) -> Void) {
        do {
            let snapshot = try SiteDrafts.workingSnapshot(repo: repo, slug: slug)
            openedStorage[slug] = snapshot.storageID
            let data = snapshot.data
            done(SiteFiles.decodePage(data).map { .success($0) } ?? .failure(SiteError("This page cannot be read by this build.")))
        } catch { done(.failure(SiteError("\(error)"))) }
    }

    func search(_ done: @escaping (Result<[SiteSearchEntry], SiteError>) -> Void) {
        do {
            let manifest = try SiteUnpublishedDrafts.authorManifest(repo: repo)
            let drafts = try SiteDrafts.loadAll(repo: repo)
            let unpublished = Dictionary(uniqueKeysWithValues: try SiteUnpublishedDrafts.loadAll(repo: repo).map { ($0.slug, $0) })
            var entries: [SiteSearchEntry] = []
            for (node, _) in manifest.flattened() {
                let data = unpublished[node.slug]?.working ?? drafts[node.slug]?.working ?? FileManager.default.contents(atPath: repo + "/" + SiteFiles.pagePath(node.slug)) ?? Data(SiteFiles.emptyBody.utf8)
                let text = SiteFiles.decodePage(data).map { SiteFiles.plainText($0.document) } ?? ""
                entries.append(SiteSearchEntry(slug: node.slug, title: node.title, text: text))
            }
            done(.success(entries))
        } catch { done(.failure(SiteError("\(error)"))) }
    }

    func save(_ slug: String, _ page: SitePage, _ done: @escaping (String?) -> Void) {
        do {
            try SiteDrafts.save(RichDocumentEnvelope.encode(page.document, pageSetup: page.pageSetup),
                                repo: repo, slug: slug, expectedStorageID: openedStorage[slug])
            done(nil)
        } catch { done("Could not save this page: \(error) Your edits are still open.") }
    }

    func createPage(title: String, under parent: String?, _ done: @escaping (Result<String, SiteError>) -> Void) {
        do { importPage(title: title, page: try Self.newPage(repo: repo), under: parent, done) }
        catch { done(.failure(SiteError("\(error)"))) }
    }

    /// What a new page starts as: the site's template when site.json
    /// names one, else a blank document in the Writer's default styles.
    static func newPage(repo: String) throws -> SitePage {
        if let template = try SiteTemplate.load(repo: repo) { return SiteTemplate.newPage(from: template) }
        var blank = RichDocument()
        blank.styles = OfficeStyles.sheet
        return SitePage(document: blank, pageSetup: nil)
    }

    /// Synchronous, for the command line too: the page's file written and
    /// its node placed under `parent` (else at the top level).
    static func addPage(repo: String, title: String, page: SitePage, under parent: String?) throws -> String {
        var config = try SiteBuilder.readConfig(repo)
        let taken = Set(try SiteUnpublishedDrafts.authorManifest(repo: repo).flattened().map(\.node.slug))
            .union(try SiteUnpublishedDrafts.loadAll(repo: repo).map(\.slug))
        var slug = SiteFiles.slug(for: title)
        var n = 2
        while taken.contains(slug) { slug = SiteFiles.slug(for: title) + "-\(n)"; n += 1 }
        let node = SiteNode(slug: slug, title: title)
        func insert(_ nodes: inout [SiteNode]) -> Bool {
            for i in nodes.indices {
                if nodes[i].slug == parent { nodes[i].children = (nodes[i].children ?? []) + [node]; return true }
                var kids = nodes[i].children ?? []
                if insert(&kids) { nodes[i].children = kids; return true }
            }
            return false
        }
        if parent == nil || !insert(&config.pages) { config.pages.append(node) }
        try FileManager.default.createDirectory(atPath: repo + "/" + SiteFiles.pagesDir, withIntermediateDirectories: true)
        try RichDocumentEnvelope.encode(page.document, pageSetup: page.pageSetup)
            .write(to: URL(fileURLWithPath: repo + "/" + SiteFiles.pagePath(slug)), options: .atomic)
        try SiteBuilder.writeConfig(config, to: repo)
        return slug
    }

    func importPage(title: String, page: SitePage, under parent: String?, _ done: @escaping (Result<String, SiteError>) -> Void) {
        do { done(.success(try SiteUnpublishedDrafts.create(repo: repo, title: title, page: page))) }
        catch { done(.failure(SiteError("\(error)"))) }
    }

    static func prepareUpdate(repo: String, slug: String, page: SitePage) throws -> SiteRevision {
        guard try SiteUnpublishedDrafts.authorManifest(repo: repo).node(slug) != nil,
              !slug.isEmpty, slug.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
            throw SiteError("No valid page \(slug).")
        }
        let snapshot = try SiteDrafts.workingSnapshot(repo: repo, slug: slug)
        let data = snapshot.data
        guard let original = SiteFiles.decodePage(data) else { throw SiteError("Cannot read the current page.") }
        var revision = SiteRevision(slug: slug, original: original, incoming: page, originalBytes: data)
        revision.storageID = snapshot.storageID
        return revision
    }

    static func applyUpdate(repo: String, revision: SiteRevision) throws {
        let current = try prepareUpdate(repo: repo, slug: revision.slug, page: revision.replacement)
        guard current.originalBytes == revision.originalBytes else {
            throw SiteError("This page changed since the preview. Open the revised file again to review the latest changes.")
        }
        try SiteDrafts.save(RichDocumentEnvelope.encode(revision.replacement.document, pageSetup: revision.replacement.pageSetup),
                            repo: repo, slug: revision.slug, expectedStorageID: revision.storageID)
    }

    func previewUpdate(_ slug: String, page: SitePage, _ done: @escaping (Result<SiteRevision, SiteError>) -> Void) {
        do { done(.success(try Self.prepareUpdate(repo: repo, slug: slug, page: page))) }
        catch { done(.failure(SiteError("\(error)"))) }
    }

    func applyUpdate(_ revision: SiteRevision, _ done: @escaping (String?) -> Void) {
        do { try Self.applyUpdate(repo: repo, revision: revision); done(nil) }
        catch { done("\(error)") }
    }

    func rename(_ slug: String, to title: String, _ done: @escaping (String?) -> Void) {
        do {
            if try SiteUnpublishedDrafts.load(repo: repo, slug: slug) != nil {
                try SiteUnpublishedDrafts.rename(repo: repo, slug: slug, title: title)
                done(nil); return
            }
            var config = try SiteBuilder.readConfig(repo)
            func visit(_ nodes: inout [SiteNode]) -> Bool {
                for i in nodes.indices {
                    if nodes[i].slug == slug { nodes[i].title = title; return true }
                    var kids = nodes[i].children ?? []
                    if visit(&kids) { nodes[i].children = kids; return true }
                }
                return false
            }
            guard visit(&config.pages) else { done("No page \(slug)."); return }
            try SiteBuilder.writeConfig(config, to: repo)
            done(nil)
        } catch { done("\(error)") }
    }

    func setPostOptions(_ slug: String, summary: String, cover: String, date: String, _ done: @escaping (String?) -> Void) {
        do {
            let day = date.trimmingWhitespace()
            if !day.isEmpty && SiteBlog.isoDay(day) == nil { done("The date must look like 2026-12-02."); return }
            let picture = cover.trimmingWhitespace()
            if !picture.isEmpty && (!picture.hasPrefix("pages/") || picture.containsSubstring("..")) {
                done("The cover must be a picture file inside the pages folder, for example pages/covers/post.jpg."); return
            }
            var config = try SiteBuilder.readConfig(repo)
            func visit(_ nodes: inout [SiteNode]) -> Bool {
                for i in nodes.indices {
                    if nodes[i].slug == slug {
                        let text = summary.trimmingWhitespace()
                        nodes[i].summary = text.isEmpty ? nil : text
                        nodes[i].cover = picture.isEmpty ? nil : picture
                        nodes[i].date = day.isEmpty ? nil : day
                        return true
                    }
                    var kids = nodes[i].children ?? []
                    if visit(&kids) { nodes[i].children = kids; return true }
                }
                return false
            }
            guard visit(&config.pages) else { done("No page \(slug)."); return }
            try SiteBuilder.writeConfig(config, to: repo)
            done(nil)
        } catch { done("\(error)") }
    }

    func move(_ slug: String, by: Int, _ done: @escaping (String?) -> Void) {
        do {
            let r = try Self.movePage(repo: repo, slug: slug, by: by)
            done(r ? nil : "\(slug) is already at that end.")
        } catch { done("\(error)") }
    }

    /// Synchronous, for the command line too. False when the page is at
    /// the end it would move past.
    static func movePage(repo: String, slug: String, by: Int) throws -> Bool {
        guard try SiteUnpublishedDrafts.load(repo: repo, slug: slug) == nil else {
            throw SiteError("Include this draft in publication review before placing it in the website navigation.")
        }
        var config = try SiteBuilder.readConfig(repo)
        var moved = false
        func visit(_ nodes: inout [SiteNode]) -> Bool {
            if let i = nodes.firstIndex(where: { $0.slug == slug }) {
                let j = i + by
                guard nodes.indices.contains(j) else { return true }
                nodes.swapAt(i, j)
                moved = true
                return true
            }
            for k in nodes.indices {
                var kids = nodes[k].children ?? []
                if visit(&kids) { nodes[k].children = kids; return true }
            }
            return false
        }
        guard visit(&config.pages) else { throw SiteError("No page \(slug).") }
        if moved { try SiteBuilder.writeConfig(config, to: repo) }
        return moved
    }

    func delete(_ slug: String, _ done: @escaping (String?) -> Void) {
        do {
            if try SiteUnpublishedDrafts.load(repo: repo, slug: slug) != nil {
                done("Use Set aside in publication review to keep this unpublished chapter for later. You can restore it there without publishing."); return
            }
            guard try SiteDrafts.load(repo: repo, slug: slug) == nil else {
                done("This page has a separate local draft. Include it in the saved publication before deleting the page."); return
            }
            var config = try SiteBuilder.readConfig(repo)
            guard SiteBuilder.manifest(from: config).flattened().count > 1 else { done("The only page stays."); return }
            guard config.resolvedHome != slug else { done("Choose another home page before deleting this one."); return }
            // The node goes; its children take its place, in order.
            func visit(_ nodes: inout [SiteNode]) -> Bool {
                for i in nodes.indices {
                    if nodes[i].slug == slug {
                        let kids = nodes[i].children ?? []
                        nodes.replaceSubrange(i ... i, with: kids)
                        return true
                    }
                    var kids = nodes[i].children ?? []
                    if visit(&kids) { nodes[i].children = kids.isEmpty ? nil : kids; return true }
                }
                return false
            }
            guard visit(&config.pages) else { done("No page \(slug)."); return }
            try SiteBuilder.writeConfig(config, to: repo)
            try? FileManager.default.removeItem(atPath: repo + "/" + SiteFiles.pagePath(slug))
            done(nil)
        } catch { done("\(error)") }
    }

    func setHome(_ slug: String, replacing expected: String, _ done: @escaping (String?) -> Void) {
        do { try Self.chooseHome(repo: repo, slug: slug, replacing: expected); done(nil) }
        catch { done("\(error)") }
    }

    static func chooseHome(repo: String, slug: String, replacing expected: String) throws {
        var config = try SiteBuilder.readConfig(repo)
        guard config.resolvedHome == expected else {
            throw SiteError("The home page changed outside this preview. Reopen the publication before choosing it again.")
        }
        guard SiteBuilder.manifest(from: config).node(slug) != nil else { throw SiteError("Choose a page in this publication.") }
        _ = try SiteBuilder.validatedSources(repo: repo, config: config, web: nil)
        config.home = slug
        try SiteBuilder.writeConfig(config, to: repo)
    }

    func publish(message: String, progress: @escaping (SitePublishStage) -> Void, control: SitePublishControl, _ done: @escaping (SitePublishIssue?) -> Void) {
        progress(.checking)
        let repo = self.repo, out = self.out, web = self.webStage
        let worker = Thread {
            let problems = SiteHosting.readiness(repo: repo, web: web)
            let result = problems.isEmpty ? Self.publishNow(repo: repo, out: out, web: web, message: message, control: control, progress: { stage in
                DispatchQueue.main.async { progress(stage) }
            }).issue : SitePublishIssue.setup(problems.joined(separator: " "))
            DispatchQueue.main.async { done(result) }
        }
        // Website generation includes Writer layout and Word/PDF exports.
        // Debug builds exceed the small default Dispatch worker stack.
        worker.name = "Publish documents"
        worker.stackSize = 8 * 1024 * 1024
        worker.start()
    }

    /// Build, commit only the publication paths (preserving unrelated staged
    /// work), and push. A push is not proof the host deployed the revision.
    static func publishNow(repo: String, out: String, web: String?, message: String, control: SitePublishControl = SitePublishControl(), progress: ((SitePublishStage) -> Void)? = nil) -> SitePublishResult {
        progress?(.checking)
        let text = message.trimmingWhitespace().isEmpty ? "Update site" : message
        do {
            let components = out.split(separator: "/", omittingEmptySubsequences: false)
            guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  components.first != "pages", components.first != ".git", components.first != "site.json" else {
                throw SiteError("Publish output must be a separate folder inside the site repository.")
            }
            let root = git(["rev-parse", "--show-toplevel"], in: repo)
            guard root.status == 0,
                  URL(fileURLWithPath: root.output.trimmingWhitespace()).resolvingSymlinksInPath().path
                    == URL(fileURLWithPath: repo).standardizedFileURL.resolvingSymlinksInPath().path else {
                throw SiteError("Open the root of the site's own Git repository before publishing.")
            }
            let repoURL = URL(fileURLWithPath: repo).standardizedFileURL.resolvingSymlinksInPath()
            guard repoURL.appendingPathComponent(out).resolvingSymlinksInPath().path.hasPrefix(repoURL.path + "/") else {
                throw SiteError("Publish output must stay inside the site repository.")
            }
            let problems = SiteHosting.gitProblems(repo: repo)
            guard problems.isEmpty else { return .init("", .setup(problems.joined(separator: " "))) }
            let reviewed: SiteReviewedPublication
            if let supplied = control.reviewedPublication { reviewed = supplied }
            else {
                // CLI publishing captures its inputs at invocation; native
                // publishing supplies the earlier author-reviewed snapshot.
                let context = SiteReviewedPublication.Context.load(repo: repo, out: out, web: web)
                reviewed = SiteReviewedPublication(input: try SitePublicationSnapshot.load(repo: repo, web: web), context: context)
            }
            try reviewed.validate(repo: repo, out: out, web: web)
            guard let destination = reviewed.context.destination, let branch = reviewed.context.branch,
                  let pushTarget = reviewed.context.target else {
                return .init("", .setup("Choose a publication destination and branch before continuing."))
            }
            let target = String(pushTarget.dropFirst("HEAD:".count))
            try SiteDrafts.validateUpload(repo: repo, out: out)
            progress?(.building)
            try reviewed.validate(repo: repo, out: out, web: web)
            let built = try SiteBuilder.build(repo: repo, out: repo + "/" + out, web: web, base: nil, snapshot: reviewed.input)
            let summary = "\(built.pages) pages built into \(out)/"
            let paths = [SiteFiles.config, SiteFiles.pagesDir, out]
            progress?(.saving)
            try reviewed.validate(repo: repo, out: out, web: web)
            let staged = git(["--literal-pathspecs", "add", "-A", "--"] + paths, in: repo)
            guard staged.status == 0 else { return .init(summary, .local("Could not save the publication files to history. Check that the folder is writable and finish any other Git operation before retrying.")) }
            let tree = git(["write-tree"], in: repo)
            guard tree.status == 0 else { throw SiteError("Could not capture the prepared publication. Finish other Git operations, then review again.") }
            let stagedTree = tree.output.trimmingWhitespace()
            try reviewed.input.validateTree(repo: repo, tree: stagedTree)
            let changes = git(["--literal-pathspecs", "diff", "--cached", "--quiet", "--"] + paths, in: repo)
            if changes.status == 1 {
                let committed = git(["--literal-pathspecs", "commit", "--only", "-m", text, "--"] + paths, in: repo)
                guard committed.status == 0 else { return .init(summary, .local("Could not create the publication history entry. Check the author settings and any Git commit hooks or signing requirements before retrying.")) }
            } else if changes.status != 0 {
                return .init(summary, .local("Could not inspect the saved changes. Review the publication repository in Git before retrying."))
            }
            let head = git(["rev-parse", "--verify", "HEAD"], in: repo)
            guard head.status == 0 else { return .init(summary, .local("Could not identify the saved publication revision.")) }
            let revision = head.output.trimmingWhitespace()
            try reviewed.validateCommit(repo: repo, revision: revision, stagedTree: stagedTree)
            try SiteDrafts.validateUpload(repo: repo, out: out)
            // Send a fixed revision so another local commit cannot cause
            // the receipt to describe a different upload.
            progress?(.uploading)
            try reviewed.validate(repo: repo, out: out, web: web, savedRevision: revision)
            let push = SiteGitUpload.push(repo: repo, revision: revision, target: target, destination: destination, control: control)
            if let reason = push.stopped {
                return .init(summary, reason == .cancelled ? .cancelled : .timedOut)
            }
            if push.status != 0 { return .init(summary, .upload(output: push.output)) }
            progress?(.recording)
            // A SHA source does not set tracking like --set-upstream HEAD.
            guard (try? SitePublicationState.destination(repo: repo)) == destination else {
                return .init(summary, .sent("The destination changed during publishing. Review Publishing settings; the local publication status is unknown."))
            }
            // An explicit destination prevents a changed origin from redirecting
            // this attempt. Record its tracking ref only while origin still matches.
            let remoteBranch = "origin/" + target.dropFirst("refs/heads/".count)
            let reference = git(["update-ref", "refs/remotes/" + remoteBranch, revision], in: repo)
            let tracking = reference.status == 0 ? git(["branch", "--set-upstream-to=" + remoteBranch, branch], in: repo) : reference
            do {
                try SitePublicationState.record(repo: repo, revision: revision, destination: destination, target: target, out: out)
            } catch {
                return .init(summary, .sent("The local publish record could not be saved. Check that the publication folder is writable; the local publication status is unknown."))
            }
            if tracking.status != 0 { return .init(summary, .sent("Git branch tracking could not be saved. Review Publishing settings before publishing again.")) }
            return .init("\(summary), pushed; deployment has not been verified")
        } catch let error as SiteReviewedPublication.Failure {
            return .init("", .review(error.description))
        } catch {
            return .init("", .local("\(error)"))
        }
    }

    /// Run git in the repo; its output, both streams, and its status.
    static func git(_ args: [String], in repo: String, environment: [String: String] = [:]) -> (status: Int32, output: String) {
        let p = Process()
        #if os(Windows)
        // Empty output: the caller's SiteError adds the install hint.
        guard let tool = SiteGitTool.windowsGit() else { return (127, "") }
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-C", repo] + args
        #else
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-C", repo] + args
        #endif
        if !environment.isEmpty {
            p.environment = ProcessInfo.processInfo.environment.merging(environment) { _, value in value }
            if environment["GIT_TERMINAL_PROMPT"] == "0" { p.standardInput = FileHandle.nullDevice }
        }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (127, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
#endif
