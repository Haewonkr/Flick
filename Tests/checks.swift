import Foundation

@main
struct Checks {
    static func main() throws {
        let dir = URL(fileURLWithPath: "/tmp/flick-checks")
        var existing = Set<String>()
        let ex: (URL) -> Bool = { existing.contains($0.lastPathComponent) }
        func pick(_ name: String) -> String {
            uniqueDestination(directory: dir, filename: name, exists: ex).lastPathComponent
        }

        // 충돌 없음 → 그대로
        assert(pick("a.pdf") == "a.pdf")

        // 한 번 충돌 → (2), 두 번 → (3). 원본은 건드리지 않는다.
        existing.insert("a.pdf")
        assert(pick("a.pdf") == "a (2).pdf")
        existing.insert("a (2).pdf")
        assert(pick("a.pdf") == "a (3).pdf")

        // 확장자 없는 파일
        existing = ["README"]
        assert(pick("README") == "README (2)")

        // 이중 확장자는 마지막 것만 확장자로 본다 (알려진 동작)
        existing = ["archive.tar.gz"]
        assert(pick("archive.tar.gz") == "archive.tar (2).gz")

        // 팝업에서 바꾼 이름: 확장자 유지, / 는 못 쓰고, 비면 원래 이름
        assert(renamedFilename("a.pdf", stem: "보고서") == "보고서.pdf")
        assert(renamedFilename("archive.tar.gz", stem: " new ") == "new.gz")
        assert(renamedFilename("README", stem: "NOTES") == "NOTES")
        assert(renamedFilename("a.pdf", stem: "../x") == "..-x.pdf")
        for bad in ["", "  ", ".", ".."] { assert(renamedFilename("a.pdf", stem: bad) == "a.pdf", bad) }

        // 감시 폴더: Downloads 끄기, 꺼진 폴더 제외, ~ 확장, 겹치면 한 번만
        let home = NSHomeDirectory()
        let wf = [WatchFolder(path: "~/Desktop"), WatchFolder(path: "~/Documents", enabled: false),
                  WatchFolder(path: home + "/Desktop"), WatchFolder(path: "~/Downloads")]
        assert(activeWatchDirectories(downloads: true, folders: wf) == [home + "/Downloads", home + "/Desktop"])
        assert(activeWatchDirectories(downloads: false, folders: wf) == [home + "/Desktop", home + "/Downloads"])
        assert(activeWatchDirectories(downloads: false, folders: []).isEmpty)

        // 받는 중이거나 관심 없는 파일은 무시
        for name in ["x.crdownload", "x.download", "x.part", "x.PARTIAL", "x.tmp", ".DS_Store", ".hidden.pdf"] {
            assert(shouldIgnore(name), "무시했어야 함: \(name)")
        }
        for name in ["x.pdf", "x.zip", "no-extension", "정상 파일.png"] {
            assert(!shouldIgnore(name), "처리했어야 함: \(name)")
        }

        // 본 파일: 있는 동안은 다시 안 뜨고, 폴더를 떠나면 잊어서 같은 이름이 다시 뜬다
        var seen = Set<String>()
        func event(exists: Bool, removed: Bool = false, busy: Bool = false, paused: Bool = false) -> Bool {
            isNewFile("/w/a", exists: exists, removed: removed, busy: busy, paused: paused, seen: &seen)
        }
        assert(event(exists: true))
        assert(!event(exists: true) && !event(exists: true, removed: true))      // 덮어쓰기. 삭제와 묶여 와도 있으면 그대로
        assert(!event(exists: false) && seen.isEmpty && event(exists: true))     // 옮겨 나감(삭제 표시 없음) → 재수신
        assert(!event(exists: false, removed: true) && event(exists: true))      // 삭제 → 재수신
        assert(!event(exists: false, busy: true) && !event(exists: true))        // 다루는 중에 잠깐 없어져도 한 번만
        assert(!event(exists: false, paused: true) && seen.isEmpty)              // 멈춘 동안에도 떠난 건 잊고
        assert(!event(exists: true, paused: true) && seen.isEmpty)               // 새 파일은 띄우지 않는다
        assert(!event(exists: false, removed: true) && seen.isEmpty)             // 모르는 파일의 삭제
        assert(event(exists: false) && !event(exists: true, busy: true))         // Safari: 이름 바꾸기 직후 아직 안 보여도 한 번만

        // 프리셋 경로의 ~ 확장
        let p = Preset(name: "t", path: "~/Documents")
        assert(p.url.path == NSHomeDirectory() + "/Documents", p.url.path)
        assert(!p.url.path.contains("~"))

        // 키 정규화: 0~9 또는 a~z 한 글자
        assert(normalizedKey("3") == "3")
        assert(normalizedKey(" 7 ") == "7")
        assert(normalizedKey("12") == "2")          // 나중에 친 글자가 이긴다 (덮어쓰기)
        assert(normalizedKey("3a") == "a")          // 숫자 위에 알파벳을 쳐도 바뀐다
        assert(normalizedKey("a!") == nil)          // 마지막이 못 쓰는 글자면 비운다
        assert(normalizedKey("0") == "0")           // 0도 일반 키 (펼치기는 스페이스)
        assert(normalizedKey("٣") == nil)           // ASCII 가 아닌 숫자는 못 씀
        assert(normalizedKey("a") == "a")
        assert(normalizedKey("K") == "k")           // 대문자는 소문자로
        assert(normalizedKey("문서") == nil)         // 한글은 키로 못 씀
        assert(normalizedKey("") == nil && normalizedKey(nil) == nil)

        // 전부 자동 → 위에서부터 1,2,3
        let auto = [Preset(name: "a", path: "~"), Preset(name: "b", path: "~"), Preset(name: "c", path: "~")]
        assert(assignShortcuts(auto) == ["1", "2", "3"])

        // 명시된 번호가 우선, 나머지는 남은 번호를 채운다
        let mixed = [Preset(name: "a", path: "~"),
                     Preset(name: "b", path: "~", key: "1"),
                     Preset(name: "c", path: "~"),
                     Preset(name: "d", path: "~", key: "9")]
        assert(assignShortcuts(mixed) == ["2", "1", "3", "9"], "\(assignShortcuts(mixed))")

        // 10개째는 0, 11개째부터 알파벳, 37개째부터는 단축키 없음
        let many = (1...38).map { Preset(name: "p\($0)", path: "~") }
        let got = assignShortcuts(many)
        assert(got.prefix(9).elementsEqual((1...9).map(String.init)), "\(got.prefix(9))")
        assert(got[9] == "0", "\(got[9] ?? "-")")
        assert(got[10] == "a" && got[35] == "z", "\(got[10] ?? "-") \(got[35] ?? "-")")
        assert(got[36] == nil && got[37] == nil)

        // 명시된 알파벳 키는 자동 배정 풀에서 빠진다
        let letters = [Preset(name: "a", path: "~", key: "b"), Preset(name: "b", path: "~")]
        assert(assignShortcuts(letters) == ["b", "1"], "\(assignShortcuts(letters))")

        // 순서를 바꿔도 알파벳은 행을 따라가고, 숫자는 위치대로 다시 매겨진다
        var thirteen = (1...13).map { Preset(name: "p\($0)", path: "~") }
        pinLetterShortcuts(&thirteen)
        assert(thirteen.prefix(10).allSatisfy { $0.key == nil }, "숫자(0 포함)는 고정하지 않는다")
        assert(thirteen[10...].map(\.key) == ["a", "b", "c"], "\(thirteen[10...].map(\.key))")
        thirteen.insert(thirteen.remove(at: 12), at: 10)   // c 를 a 앞으로 (SwiftUI onMove 와 같은 결과)
        assert(assignShortcuts(thirteen).suffix(3) == ["c", "a", "b"], "\(assignShortcuts(thirteen).suffix(3))")
        assert(assignShortcuts(thirteen).prefix(10).elementsEqual((1...9).map(String.init) + ["0"]))

        // 가져오기·내보내기: 같은 형식으로 오가고, 비었거나 깨진 파일은 거절
        let roundTrip = try decodePresets(encodePresets(mixed))
        assert(roundTrip.map(\.name) == mixed.map(\.name) && roundTrip.map(\.key) == mixed.map(\.key))
        for bad in ["[]", "not json", #"{"name":"a"}"#] {
            assert((try? decodePresets(Data(bad.utf8))) == nil, bad)
        }

        // 합치기: 같은 폴더는 건너뛰고, 기존에 배정된 키와 겹치는 키는 비운다
        let existingSet = [Preset(name: "a", path: "~/A"), Preset(name: "b", path: "~/B", key: "3"), Preset(name: "c", path: "~/C")]
        assert(assignShortcuts(existingSet) == ["1", "3", "2"])
        let incoming = [Preset(name: "d", path: "~/D", key: "2"),                 // c 의 자동 키와 겹침 → 비움
                        Preset(name: "e", path: "~/E", key: "3"),                 // b 의 키와 겹침 → 비움
                        Preset(name: "f", path: "~/F", key: "4"),                 // 안 겹침 → 유지
                        Preset(name: "a2", path: NSHomeDirectory() + "/A", key: "9"), // ~ 를 풀면 a 와 같은 폴더 → 건너뜀
                        Preset(name: "h", path: "~/H", key: "K")]
        let merged = mergePresets(existingSet, incoming)
        assert(merged.map(\.name) == ["a", "b", "c", "d", "e", "f", "h"], "\(merged.map(\.name))")
        assert(assignShortcuts(merged) == ["1", "3", "2", "5", "6", "4", "k"], "\(assignShortcuts(merged))")

        // 어떤 조합이든 합친 뒤 기존 프리셋의 단축키는 그대로다
        var seed: UInt64 = 42
        func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        let keyChoices: [String?] = [nil, nil, nil] + ["1", "2", "3", "5", "0", "a", "b"]
        func randomPresets(_ prefix: String) -> [Preset] {
            (0..<rnd(14)).map { Preset(name: "\(prefix)\($0)", path: "~/\(prefix)\(rnd(20))", key: keyChoices[rnd(keyChoices.count)]) }
        }
        for _ in 0..<500 {
            let old = randomPresets("x"), new = randomPresets(rnd(2) == 0 ? "x" : "y")
            let before = assignShortcuts(old)
            let after = assignShortcuts(mergePresets(old, new))
            assert(Array(after.prefix(old.count)) == before, "\(old) + \(new)")
        }

        // 하위 폴더: 폴더만, 숨김·패키지 빼고, Finder 이름순
        let tree = URL(fileURLWithPath: "/tmp/flick-checks-tree")
        try? FileManager.default.removeItem(at: tree)
        for d in ["10주차", "2주차", "1주차", ".숨김", "Tool.app", "2주차/과제"] {
            try FileManager.default.createDirectory(at: tree.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        try Data().write(to: tree.appendingPathComponent("파일.txt"))
        assert(subfolders(of: tree).map(\.lastPathComponent) == ["1주차", "2주차", "10주차"], "\(subfolders(of: tree))")
        assert(subfolders(of: tree.appendingPathComponent("1주차")).isEmpty)
        assert(subfolders(of: tree.appendingPathComponent("없는 폴더")).isEmpty)

        // 파일에 id 는 저장되지 않는다
        let json = String(data: try JSONEncoder().encode(auto), encoding: .utf8)!
        assert(!json.contains("id"), json)

        // key 없는 옛 파일도 그대로 읽힌다
        let old = #"[{"name":"문서","path":"~/Documents"}]"#
        let decoded = try JSONDecoder().decode([Preset].self, from: Data(old.utf8))
        assert(decoded.count == 1 && decoded[0].key == nil)

        // 기록: 예전 줄(path 없음)도 읽히고, 다시 써도 같은 줄이 나온다
        let oldLine = #"{"dest":"/d","ext":"pdf","from":"","name":"a.pdf","ts":"2026-09-17T05:06:41Z"}"#
        let entries = decodeHistory(oldLine + "\n깨진 줄\n")
        assert(entries.count == 1 && entries[0].path == nil)
        assert(String(data: encodeHistory(entries), encoding: .utf8) == oldLine + "\n")

        // 보관 기간(0 = 영구)과 골라 지우기. 결과는 최신순.
        let hfile = URL(fileURLWithPath: "/tmp/flick-checks-history.jsonl")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ daysAgo: Double, _ name: String) -> HistoryEntry {
            HistoryEntry(ts: Date(timeIntervalSince1970: now.timeIntervalSince1970 - daysAgo * 86400),
                         name: name, ext: "", from: "", dest: "/d", path: "/d/" + name)
        }
        try encodeHistory([at(40, "old"), at(10, "mid"), at(1, "new")]).write(to: hfile)
        assert(pruneHistory(days: 0, now: now, file: hfile).map(\.name) == ["new", "mid", "old"])
        assert(pruneHistory(days: 30, now: now, file: hfile).map(\.name) == ["new", "mid"])
        deleteHistory([at(10, "mid")], file: hfile)
        assert(pruneHistory(days: 0, now: now, file: hfile).map(\.name) == ["new"])

        // 위젯 상태: 그대로 둔 파일은 최근 것이 앞, 기록은 최신순 그대로 limit 개, 예전 기록은 폴더 + 이름으로 짐작
        let old1 = HistoryEntry(ts: now, name: "옛.pdf", ext: "pdf", from: "", dest: "/d", path: nil)
        assert(old1.movedPath == "/d/옛.pdf")
        let snap = widgetSnapshot(kept: ["/k/first", "/k/second"], history: [at(1, "new"), old1, at(10, "mid")], limit: 2)
        assert(snap.kept == ["/k/second", "/k/first"], "\(snap.kept)")
        assert(snap.moved.map(\.path) == ["/d/new", "/d/옛.pdf"], "\(snap.moved)")
        assert(snap.locale == AppLanguage.current.rawValue && !snap.strings.keptTitle.isEmpty)
        assert(String(format: snap.strings.more, 3).contains("3"))

        // 같은 내용으로 다시 돌아오고, 깨진 파일은 nil
        assert(WidgetSnapshot(data: snap.encoded()) == snap)
        assert(WidgetSnapshot(data: Data("깨진 파일".utf8)) == nil)

        // 내용이 같으면 다시 쓰지 않는다 — 위젯을 괜히 다시 그리지 않게
        let wfile = URL(fileURLWithPath: "/tmp/flick-checks-widget/widget.json")
        try? FileManager.default.removeItem(at: wfile.deletingLastPathComponent())
        assert(writeWidgetSnapshot(snap, to: wfile))          // 폴더가 없어도 만들어 쓴다
        assert(!writeWidgetSnapshot(snap, to: wfile))
        var changed = snap
        changed.kept.removeFirst()
        assert(writeWidgetSnapshot(changed, to: wfile))
        let written = try Data(contentsOf: wfile)
        assert(WidgetSnapshot(data: written) == changed)

        // 위젯 주소: 이상한 글자가 든 경로도 그대로 돌아오고, 엉뚱한 주소는 거른다
        for path in ["/Users/a/Downloads/a&b=c+d #1 ?% 파일 (2).pdf", "/x/y.zip"] {
            assert(WidgetLink(url: WidgetLink.kept(path).url) == .kept(path), path)
            assert(WidgetLink(url: WidgetLink.reveal(path).url) == .reveal(path), path)
        }
        for bad in ["flick://kept?path=relative/x.pdf", "flick://open?path=/x", "flick://kept",
                    "https://kept?path=/x", "flick://reveal?file=/x"] {
            assert(WidgetLink(url: URL(string: bad)!) == nil, bad)
        }

        // 번역: 코드의 L("…") 이 모두 표에 있고, 빈 번역이 없고, %ld 개수가 원문과 같다
        let sources = try FileManager.default.contentsOfDirectory(atPath: "Sources")
            .filter { $0.hasSuffix(".swift") && $0 != "Strings.swift" }
            .map { try String(contentsOfFile: "Sources/" + $0, encoding: .utf8) }
            .joined()
        let used = try NSRegularExpression(pattern: #"L\("([^"]+)""#)
            .matches(in: sources, range: NSRange(sources.startIndex..., in: sources))
            .map { String(sources[Range($0.range(at: 1), in: sources)!]) }
        assert(!used.isEmpty)
        for key in used { assert(translations[key] != nil, "번역 없음: \(key)") }
        for (ko, t) in translations {
            for s in [t.en, t.de] {
                assert(!s.isEmpty, ko)
                assert(s.components(separatedBy: "%ld").count == ko.components(separatedBy: "%ld").count, "\(ko) → \(s)")
            }
        }

        checkPackage()
        try checkFont()
        try checkInstall()

        print("모든 점검 통과")
    }

    /// 설치 프로그램은 띄우지 않고 판정과 상태만 본다.
    static func checkPackage() {
        for name in ["a.pkg", "a.PKG", "a.mpkg", "a.b.Mpkg"] { assert(InstallKind(URL(fileURLWithPath: "/x/" + name)) == .package, name) }
        for name in ["pkg", "a.pkg.zip", "a.pkgx"] { assert(InstallKind(URL(fileURLWithPath: "/x/" + name)) == nil, name) }
        let trash = L("휴지통으로"), open = L("설치 프로그램 열기")
        assert(InstallKind.package.title(.ready(note: nil)) == open)
        assert(InstallKind.package.title(.working) == L("여는 중…"))
        assert(InstallKind.package.title(InstallPhase(openingFailedWith: nil)) == trash)
        // 열지 못하면 휴지통이 아니라 다시 열기이고, 이유가 보인다.
        let failed = InstallPhase(openingFailedWith: CocoaError(.fileNoSuchFile))
        assert(InstallKind.package.title(failed) == open && failed != .ready(note: nil))
    }

    /// 시스템 글꼴의 복사본을 임시 폴더에 설치해 본다. 휴지통도 임시 폴더다.
    static func checkFont() throws {
        for name in ["a.ttf", "a.OTF", "a.Ttc"] { assert(InstallKind(URL(fileURLWithPath: "/x/" + name)) == .font, name) }
        assert(InstallKind(URL(fileURLWithPath: "/x/a.DMG")) == .app)
        for name in ["a.pdf", "ttf", "a.ttf.zip"] { assert(InstallKind(URL(fileURLWithPath: "/x/" + name)) == nil, name) }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("flick-font-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let inbox = root.appendingPathComponent("inbox"), fonts = root.appendingPathComponent("Fonts"), bin = root.appendingPathComponent("trash")
        for dir in [inbox, bin] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let system = "/System/Library/Fonts/Supplemental/"
        let arial = try Data(contentsOf: URL(fileURLWithPath: system + "Arial.ttf"))
        let georgia = try Data(contentsOf: URL(fileURLWithPath: system + "Georgia.ttf"))
        let file = inbox.appendingPathComponent("내 글꼴.ttf"), dest = fonts.appendingPathComponent("내 글꼴.ttf")
        func read(_ url: URL) -> Data? { try? Data(contentsOf: url) }
        func names(_ dir: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }
        var trashFails = false
        func install(_ replace: Bool = false) -> FontResult {
            installFont(file, into: fonts, as: file.lastPathComponent, replace: replace) {
                if trashFails { throw CocoaError(.fileWriteUnknown) }
                try fm.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent))
            }
        }

        // 깨진 글꼴은 폴더도 만들지 않는다. 정상 글꼴은 옮기고, 출처 같은 속성도 따라간다.
        for bad in [Data(), Data("글꼴이 아님".utf8), arial.prefix(200)] {
            try bad.write(to: file)
            assert(install() == .notFont && read(file) == bad && !fm.fileExists(atPath: fonts.path), "\(bad.count)")
        }
        try arial.write(to: file)
        assert(install() == .installed(dest) && read(dest) == arial && names(inbox).isEmpty)

        // 같은 내용이면 replace 여도 그대로, 다르면 묻기만 한다.
        try arial.write(to: file)
        assert(install() == .same && install(true) == .same && names(inbox) == [file.lastPathComponent])
        try georgia.write(to: file)
        assert(setxattr(file.path, "com.apple.quarantine", "0083;0;;", 8, 0, 0) == 0)
        assert(install() == .different && read(dest) == arial && read(file) == georgia)

        // 교체하다 실패하면 이전 글꼴과 받은 파일이 모두 남고 임시 폴더는 없다. 성공하면 이전 것만 휴지통에 있다.
        trashFails = true
        let failed = install(true)
        if case .failed = failed {} else { assertionFailure("\(failed)") }
        assert(read(dest) == arial && read(file) == georgia && names(fonts) == [dest.lastPathComponent])
        trashFails = false
        assert(install(true) == .installed(dest) && read(dest) == georgia && names(inbox).isEmpty)
        assert(getxattr(dest.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        assert(names(fonts) == [dest.lastPathComponent] && read(bin.appendingPathComponent(dest.lastPathComponent)) == arial)

        // 되돌리기와 같은 이동: 새 글꼴은 받은 폴더로, 이전 글꼴은 휴지통에 그대로
        assert(try! move(dest, into: inbox) == file && read(file) == georgia && names(fonts).isEmpty && names(bin).count == 1)
    }

    /// 임시로 만든 .dmg 를 임시 폴더에 설치해 본다. 휴지통도 임시 폴더다.
    static func checkInstall() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("flick-install-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let bin = root.appendingPathComponent("trash")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)

        @discardableResult func run(_ args: [String], input: String = "") throws -> String {
            let p = Process(), i = Pipe(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            (p.standardInput, p.standardOutput, p.standardError) = (i, o, FileHandle.nullDevice)
            try p.run()
            i.fileHandleForWriting.write(Data(input.utf8))
            try i.fileHandleForWriting.close()
            let out = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            assert(p.terminationStatus == 0, "hdiutil \(args)")
            return String(decoding: out, as: UTF8.self)
        }
        func makeApp(_ url: URL, version: String, id: String = "test.flick.sample") throws {
            try fm.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
        }
        func version(_ app: URL) -> String? {
            NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }
        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        /// quarantine 이 붙은, 방금 받은 것 같은 이미지.
        func makeImage(_ name: String, fill: (URL) throws -> Void) throws -> URL {
            let src = try folder("src-" + name), dmg = root.appendingPathComponent(name + ".dmg")
            try fill(src)
            try run(["makehybrid", "-hfs", "-hfs-volume-name", "Flick " + name, "-o", dmg.path, src.path])
            let q = "0083;66000000;Safari;11111111-2222-3333-4444-555555555555"
            assert(setxattr(dmg.path, "com.apple.quarantine", q, q.utf8.count, 0, 0) == 0)
            return dmg
        }
        func quarantined(_ url: URL) -> Bool { getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0 }
        func attached(_ dmg: URL) -> Bool { try! run(["info"]).contains(root.lastPathComponent + "/" + dmg.lastPathComponent) }
        func names(_ dir: URL) -> [String] { try! fm.contentsOfDirectory(atPath: dir.path).sorted() }
        var running = false
        var trashFails = false
        func install(_ dmg: URL, _ dir: URL, replace: Bool = false) -> InstallResult {
            installApp(from: dmg, into: dir, replace: replace, isRunning: { _ in running }, trash: {
                if trashFails { throw CocoaError(.fileWriteUnknown) }
                try fm.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent))
            })
        }
        /// 설치하지 않은 경우: 이미지는 떼고, 원본은 바이트까지 그대로, 대상 폴더도 그대로.
        func untouched(_ dmg: URL, _ dir: URL, replace: Bool = false, _ expected: (InstallResult) -> Bool) throws {
            let bytes = try Data(contentsOf: dmg), before = names(dir)
            let result = install(dmg, dir, replace: replace)
            assert(expected(result), "\(dmg.lastPathComponent): \(result)")
            assert(!attached(dmg) && (try? Data(contentsOf: dmg)) == bytes && names(dir) == before, dmg.lastPathComponent)
        }

        // 정상 설치. 이름에 공백과 셸 문자가 있어도 되고, quarantine 이 남고, .dmg 만 휴지통으로 간다.
        let apps = try folder("Applications"), app = apps.appendingPathComponent("Sample $(x) 앱.app", isDirectory: false)
        let v1 = try makeImage("v1 '$(x)'") {
            try makeApp($0.appendingPathComponent(app.lastPathComponent), version: "1.0")
            try fm.createSymbolicLink(atPath: $0.appendingPathComponent("Link.app").path, withDestinationPath: "/System/Applications/Calculator.app")
        }
        assert(install(v1, apps) == .installed(app: app, dmgTrashed: true))
        assert(version(app) == "1.0" && quarantined(app) && quarantined(app.appendingPathComponent("Contents/Info.plist")))
        assert(!attached(v1) && names(apps) == [app.lastPathComponent] && names(bin) == [v1.lastPathComponent])

        // 이미 있으면 묻고, 켜져 있으면 안 바꾸고, 도중에 실패하면 이전 앱이 남는다.
        let v2 = try makeImage("v2") { try makeApp($0.appendingPathComponent(app.lastPathComponent), version: "2.0") }
        try untouched(v2, apps) { $0 == .exists(old: "1.0", new: "2.0") }
        running = true
        try untouched(v2, apps, replace: true) { $0 == .running(name: "Sample $(x) 앱") }
        running = false
        trashFails = true
        try untouched(v2, apps, replace: true) { if case .failed = $0 { true } else { false } }
        trashFails = false
        assert(version(app) == "1.0")
        assert(install(v2, apps, replace: true) == .installed(app: app, dmgTrashed: true))
        assert(!attached(v2) && version(app) == "2.0" && quarantined(app) && names(apps) == [app.lastPathComponent])
        assert(version(bin.appendingPathComponent(app.lastPathComponent)) == "1.0")

        // 사용자가 이미 열어 둔 이미지는 떼지 않는다.
        let opened = try makeImage("opened") { try makeApp($0.appendingPathComponent(app.lastPathComponent), version: "3.0") }
        let mount = try run(["attach", "-nobrowse", "-readonly", opened.path])
            .components(separatedBy: "\t").last!.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = install(opened, apps), still = attached(opened)
        try run(["detach", mount])
        assert(result == .exists(old: "2.0", new: "3.0") && still, "\(result)")

        // 자동으로 설치하지 않는 이미지
        var manual = try [
            ("none", { try Data("x".utf8).write(to: $0.appendingPathComponent("a.txt")) }),
            ("two", { try makeApp($0.appendingPathComponent("A.app"), version: "1"); try makeApp($0.appendingPathComponent("B.app"), version: "1") }),
            ("link", { try fm.createSymbolicLink(atPath: $0.appendingPathComponent("L.app").path, withDestinationPath: "/System/Applications/Calculator.app") }),
            ("pkg", { try makeApp($0.appendingPathComponent("A.app"), version: "1"); try Data("x".utf8).write(to: $0.appendingPathComponent("a.pkg")) }),
            ("other", { try makeApp($0.appendingPathComponent(app.lastPathComponent), version: "1", id: "test.flick.other") }),
        ].map { (name: String, fill: (URL) throws -> Void) in try makeImage(name, fill: fill) }
        let broken = root.appendingPathComponent("broken.dmg")
        try Data("이미지가 아님".utf8).write(to: broken)

        // 암호 · 사용권: 입력을 기다리지 않고 바로 돌아온다. 쓰기 권한이 없으면 붙이지도 않는다.
        let plain = try makeImage("plain") { try makeApp($0.appendingPathComponent("New.app"), version: "1") }
        let locked = root.appendingPathComponent("locked.dmg"), licensed = root.appendingPathComponent("licensed.dmg")
        try run(["convert", plain.path, "-format", "UDZO", "-encryption", "-stdinpass", "-o", locked.path], input: "pw")
        try run(["convert", plain.path, "-format", "UDZO", "-o", licensed.path])
        func resource(_ bytes: [UInt8]) -> [[String: Any]] { [["Attributes": "0x0000", "Data": Data(bytes), "ID": "5000", "Name": ""]] }
        let labels = ["English", "Agree", "Disagree", "Print", "Save", "text"].flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) }
        let rez = root.appendingPathComponent("license.xml")
        try PropertyListSerialization.data(fromPropertyList: [
            "LPic": resource([0, 0, 0, 1, 0, 0, 0, 0, 0, 0]), "STR#": resource([0, 6] + labels), "TEXT": resource(Array("License".utf8)),
        ], format: .xml, options: 0).write(to: rez)
        try run(["udifrez", "-xml", rez.path, "", licensed.path])
        manual += [broken, locked, licensed]
        let start = Date()
        DispatchQueue.concurrentPerform(iterations: manual.count) { i in
            try! untouched(manual[i], apps) { $0 == .manual }
        }
        assert(Date().timeIntervalSince(start) < 60)
        let readOnly = try folder("read-only")
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        try untouched(plain, readOnly) { $0 == .manual }
        assert(install(plain, apps) == .installed(app: apps.appendingPathComponent("New.app", isDirectory: false), dmgTrashed: true))
    }
}
