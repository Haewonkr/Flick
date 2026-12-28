import AppKit

// MARK: - 팝업 맨 위 버튼

/// 옮기기 말고 할 일이 있는 파일. 팝업 맨 위에 버튼이 하나 더 보인다.
enum InstallKind {
    case app, font, package

    init?(_ file: URL) {
        switch file.pathExtension.lowercased() {
        case "dmg": self = .app
        case "ttf", "otf", "ttc": self = .font
        case "pkg", "mpkg": self = .package
        default: return nil
        }
    }

    func title(_ phase: InstallPhase) -> String {
        switch (phase, self) {
        case (.ready, .app): L("지금 설치")
        case (.ready, .font): L("글꼴 설치")
        case (.ready, .package): L("설치 프로그램 열기")
        case (.working, .package): L("여는 중…")
        case (.working, _): L("설치하는 중…")
        case (.confirm, .font): L("이미 있는 글꼴 교체")
        case (.confirm, _): L("이미 있는 앱 교체")
        case (.installed, _): L("설치됨 · 열기")
        case (.opened, _): L("휴지통으로")
        }
    }
}

enum InstallPhase: Equatable {
    case ready(note: String?)
    case working
    case confirm(note: String)      // 이미 있는 것을 바꿀지 묻는 중
    case installed(app: URL, dmgTrashed: Bool)
    case opened(note: String)       // 설치 프로그램에 넘겼다. 언제 끝나는지 알 수 없어 버리는 건 사용자가 정한다

    /// 설치 프로그램을 연 결과. 열지 못했으면 휴지통 버튼으로 바뀌지 않는다.
    init(openingFailedWith error: Error?) {
        if let error {
            self = .ready(note: L("설치 프로그램을 열지 못했습니다") + "\n" + error.localizedDescription)
        } else {
            self = .opened(note: L("설치가 끝나면 누르세요."))
        }
    }

    init(_ result: InstallResult) {
        switch result {
        case .installed(let app, let trashed): self = .installed(app: app, dmgTrashed: trashed)
        case .exists(let old, let new): self = .confirm(note: L("설치된 버전 %@ → 새 버전 %@. 이전 앱은 휴지통으로 갑니다.", old, new))
        case .running(let name): self = .ready(note: L("%@ 앱이 켜져 있습니다. 종료한 뒤 다시 누르세요.", name))
        case .manual: self = .ready(note: L("자동으로 설치할 수 없어 이미지를 열었습니다. 직접 설치하세요."))
        case .failed(let reason): self = .ready(note: L("설치하지 못했습니다") + "\n" + reason)
        }
    }

    /// 설치된 글꼴은 다른 폴더로 옮긴 것과 같아서 팝업이 바로 닫힌다. 그래서 상태가 없다.
    init?(_ result: FontResult) {
        switch result {
        case .installed: return nil
        case .same: self = .ready(note: L("이미 설치됨. 파일은 그대로 두었습니다."))
        case .different: self = .confirm(note: L("이름은 같고 내용이 다릅니다. 이전 글꼴은 휴지통으로 갑니다."))
        case .notFont: self = .ready(note: L("글꼴로 읽을 수 없는 파일이라 설치하지 않았습니다."))
        case .failed(let reason): self = .ready(note: L("설치하지 못했습니다") + "\n" + reason)
        }
    }
}

let moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

/// source 를 같은 볼륨의 숨김 폴더에 복사해 두고 이름만 바꿔 dest 에 놓는다. 있던 것은 휴지통으로 보낸다.
/// 어디서 실패해도 있던 것은 dest 에 그대로 있고 source 도 건드리지 않는다. check 는 바꾸기 직전에 복사본을 본다.
private func place(_ source: URL, at dest: URL, replacing: Bool, trash: (URL) throws -> Void,
                   check: (URL) throws -> Void = { _ in }) throws {
    let fm = FileManager.default
    let stage = dest.deletingLastPathComponent().appendingPathComponent(".flick-" + UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    var stageHoldsOld = false
    defer { if !stageHoldsOld { try? fm.removeItem(at: stage) } }
    let copy = stage.appendingPathComponent(dest.lastPathComponent)
    try fm.copyItem(at: source, to: copy)
    try check(copy)
    guard replacing else { return try rename(copy, dest, RENAME_EXCL) }
    try rename(copy, dest, RENAME_SWAP)   // 이제 copy 자리에 이전 것이 있다
    stageHoldsOld = true
    // ponytail: 휴지통의 "되돌려 놓기" 는 사라진 임시 폴더를 가리킨다. 끌어서 꺼내는 건 된다.
    do { try trash(copy) } catch {
        try rename(copy, dest, RENAME_SWAP)   // 되돌리지 못하면 이전 것이 든 임시 폴더를 남긴다
        stageHoldsOld = false
        throw error
    }
    stageHoldsOld = false
}

private func rename(_ from: URL, _ to: URL, _ flag: Int32) throws {
    guard renamex_np(from.path, to.path, UInt32(flag)) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
}

// MARK: - 글꼴 설치

let fontsDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Fonts")

enum FontResult: Equatable {
    case installed(URL)
    case same           // 같은 이름, 같은 내용
    case different      // 같은 이름, 다른 내용. replace 로 다시 부르면 바꾼다
    case notFont
    case failed(String)
}

/// 글꼴을 dir 로 옮긴다. 같은 글꼴이 둘 생기지 않게 이름이 겹쳐도 (2) 를 붙이지 않는다.
func installFont(_ file: URL, into dir: URL = fontsDir, as name: String, replace: Bool,
                 trash: (URL) throws -> Void = moveToTrash) -> FontResult {
    let fm = FileManager.default
    guard let fonts = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor], !fonts.isEmpty
    else { return .notFont }
    let dest = dir.appendingPathComponent(name)
    do {
        // attributesOfItem 은 링크를 따라가지 않아서, 깨진 링크가 있어도 "없음" 으로 보지 않는다.
        guard (try? fm.attributesOfItem(atPath: dest.path)) != nil else { return .installed(try move(file, into: dir, as: name)) }
        if fm.contentsEqual(atPath: file.path, andPath: dest.path) { return .same }
        guard replace else { return .different }
        try place(file, at: dest, replacing: true, trash: trash)
        try? fm.removeItem(at: file)   // 같은 내용이 dest 에 있다. 못 지우면 원본이 남을 뿐이다
        return .installed(dest)
    } catch {
        return .failed(error.localizedDescription)
    }
}

// MARK: - .dmg 의 앱 설치

enum InstallResult: Equatable {
    case installed(app: URL, dmgTrashed: Bool)
    case exists(old: String, new: String)   // 같은 앱이 이미 있다. replace 로 다시 부르면 바꾼다
    case running(name: String)              // 바꿀 앱이 켜져 있다
    case manual                             // 자동으로 설치할 수 없는 이미지. 사용자가 직접 연다
    case failed(String)
}

private struct NeedsManualInstall: Error {}
private struct AppRunning: Error {}

/// 이미지를 숨겨서 마운트하고 하나뿐인 .app 을 dir 에 복사한다. 오래 걸리니 메인 스레드에서 부르지 않는다.
/// 어떻게 끝나든 여기서 붙인 이미지는 떼고, 설치에 성공했을 때만 .dmg 를 휴지통으로 보낸다.
func installApp(from dmg: URL, into dir: URL = URL(fileURLWithPath: "/Applications"), replace: Bool,
                isRunning: (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
                trash: (URL) throws -> Void = moveToTrash) -> InstallResult {
    guard FileManager.default.isWritableFile(atPath: dir.path) else { return .manual }
    // 사용자가 이미 열어 둔 이미지면 그 마운트를 같이 쓰고, 떼지 않는다.
    let wasAttached = attachedDevice(of: dmg) != nil
    var device: String?
    let result: InstallResult
    do {
        let image = try attach(dmg)
        device = image.device
        result = try copyApp(from: image.mounts, dmg: dmg, into: dir, replace: replace, isRunning: isRunning, trash: trash)
    } catch is NeedsManualInstall {
        result = .manual
    } catch CocoaError.fileWriteNoPermission, POSIXError.EPERM, POSIXError.EACCES {
        result = .manual   // 관리자나 "앱 관리" 권한이 필요하다. Finder 는 직접 물어볼 수 있다
    } catch {
        result = .failed(error.localizedDescription)
    }
    let detached = wasAttached || detach(device ?? attachedDevice(of: dmg))
    guard case .installed(let app, _) = result else { return result }
    return .installed(app: app, dmgTrashed: detached && (try? trash(dmg)) != nil)
}

private func copyApp(from mounts: [URL], dmg: URL, into dir: URL, replace: Bool,
                     isRunning: (String) -> Bool, trash: (URL) throws -> Void) throws -> InstallResult {
    let fm = FileManager.default
    let items = try mounts.flatMap { try fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
    let apps = items.filter { $0.pathExtension.lowercased() == "app" && isRealDirectory($0) }
    guard apps.count == 1, let source = apps.first,
          !items.contains(where: { ["pkg", "mpkg"].contains($0.pathExtension.lowercased()) }),
          let new = appInfo(source), new.id != Bundle.main.bundleIdentifier   // 켜져 있는 Flick 은 자신을 바꿀 수 없다
    else { throw NeedsManualInstall() }

    let dest = dir.appendingPathComponent(source.lastPathComponent, isDirectory: false)
    let name = source.deletingPathExtension().lastPathComponent
    // attributesOfItem 은 링크를 따라가지 않아서, 깨진 링크가 있어도 "없음" 으로 보지 않는다.
    let exists = (try? fm.attributesOfItem(atPath: dest.path)) != nil
    if exists {
        // 이름만 같은 다른 앱이나 링크는 바꾸지 않는다.
        guard isRealDirectory(dest), let old = appInfo(dest), old.id == new.id else { throw NeedsManualInstall() }
        if isRunning(new.id) { return .running(name: name) }
        guard replace else { return .exists(old: old.version, new: new.version) }
    }

    do {
        try place(source, at: dest, replacing: exists, trash: trash) { copy in
            // 받은 이미지의 quarantine 은 복사본에도 있어야 Gatekeeper 가 검사한다. 없으면 설치하지 않는다.
            guard !isQuarantined(dmg) || isQuarantined(copy) else { throw NeedsManualInstall() }
            if exists, isRunning(new.id) { throw AppRunning() }   // 복사하는 사이에 켰을 수 있다
        }
    } catch is AppRunning { return .running(name: name) }
    return .installed(app: dest, dmgTrashed: false)
}

private func isRealDirectory(_ url: URL) -> Bool {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
}

private func isQuarantined(_ url: URL) -> Bool {
    getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0
}

/// Bundle 은 경로별로 캐시해 바뀐 앱의 옛 버전을 줄 수 있어 직접 읽는다.
private func appInfo(_ app: URL) -> (id: String, version: String)? {
    guard let plist = (try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))).flatMap(readPlist),
          let id = plist["CFBundleIdentifier"] as? String else { return nil }
    return (id, plist["CFBundleShortVersionString"] as? String ?? plist["CFBundleVersion"] as? String ?? "?")
}

private func readPlist(_ data: Data) -> [String: Any]? {
    (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
}

// MARK: hdiutil

/// 붙이고 마운트된 자리를 돌려준다. 입력이 비어 있어서 암호나 사용권 동의가 필요한 이미지는 묻지 않고 바로 실패한다.
private func attach(_ dmg: URL) throws -> (device: String?, mounts: [URL]) {
    guard let plist = hdiutil(["attach", "-plist", "-nobrowse", "-readonly", "-noautoopen", "-stdinpass", dmg.path]).flatMap(readPlist),
          let entities = plist["system-entities"] as? [[String: Any]] else { throw NeedsManualInstall() }
    return (wholeDisk(entities), entities.compactMap { $0["mount-point"] as? String }.map { URL(fileURLWithPath: $0) })
}

/// 붙은 게 없으면 할 일이 없으니 true. 읽기 전용이라 강제로 떼도 잃을 게 없다.
private func detach(_ device: String?) -> Bool {
    guard let device else { return true }
    return hdiutil(["detach", device]) != nil || hdiutil(["detach", "-force", device]) != nil
}

private func attachedDevice(of dmg: URL) -> String? {
    // hdiutil 은 /var 와 /private/var 를 섞어 알려줘서 양쪽 다 풀어서 비교한다.
    func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
    guard let path = real(dmg.path) else { return nil }
    let images = hdiutil(["info", "-plist"]).flatMap(readPlist)?["images"] as? [[String: Any]] ?? []
    let image = images.first { ($0["image-path"] as? String).flatMap(real) == path }
    return (image?["system-entities"] as? [[String: Any]]).flatMap(wholeDisk)
}

/// 파티션이나 APFS 컨테이너가 아니라 이미지 전체의 장치. 이걸 떼면 나머지도 같이 떨어진다.
/// 순서는 보장되지 않고, APFS 는 합성된 디스크가 따로 생기므로 번호가 가장 작은 디스크를 고른다.
private func wholeDisk(_ entities: [[String: Any]]) -> String? {
    entities.compactMap { $0["dev-entry"] as? String }.min { $0.localizedStandardCompare($1) == .orderedAscending }
}

/// 성공했을 때만 출력을 돌려준다.
private func hdiutil(_ arguments: [String]) -> Data? {
    let process = Process(), out = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    // 큰 이미지는 검증에 몇 분 걸린다. 그보다 오래면 멈춘 것으로 보고 끊는다.
    let timeout = DispatchWorkItem { process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + 600, execute: timeout)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    timeout.cancel()
    return process.terminationStatus == 0 ? data : nil
}
