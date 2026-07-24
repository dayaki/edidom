import AppKit
import Foundation

/// Launches and supervises the local Python backend so the whole thing "just
/// works" when the app opens.
///
/// - If a backend is already healthy on :8000 (e.g. you ran uvicorn by hand),
///   it is reused and left alone.
/// - Otherwise we spawn `<backend>/.venv/bin/python -m uvicorn app.main:app`
///   (no --reload — embedded mode wants one stable process), wait for health,
///   and terminate it when the app quits. SIGTERM triggers the backend's
///   lifespan shutdown, which already kills any in-flight ffmpeg process groups.
@MainActor
final class BackendManager: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case starting
        case connected(managed: Bool)
        case needsBackendFolder
        case failed(String)
    }

    @Published var status: Status = .idle
    @Published var logTail: String = ""

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    private let api = APIClient()
    private let defaults = UserDefaults.standard
    private var process: Process?
    private var outPipe: Pipe?

    // Shutdown is driven synchronously from AppDelegate.applicationWillTerminate
    // (see edidomApp.swift) so the spawned backend is never left orphaned.

    // MARK: Backend location

    var backendDir: URL? {
        get { defaults.string(forKey: "backendDir").map { URL(fileURLWithPath: $0) } }
        set { defaults.set(newValue?.path, forKey: "backendDir") }
    }

    /// Out-of-the-box guess: ~/Developer/vibecoded/edidom/backend.
    private func defaultBackendDir() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Developer/vibecoded/edidom/backend")
    }

    private func isValidBackend(_ dir: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent(".venv/bin/python").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("app/main.py").path)
    }

    private func resolveBackendDir() -> URL? {
        if let dir = backendDir, isValidBackend(dir) { return dir }
        let guess = defaultBackendDir()
        if isValidBackend(guess) {
            backendDir = guess
            return guess
        }
        return nil
    }

    func chooseBackendFolder() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use this backend folder"
        panel.message = "Select the edidom backend/ folder (must contain .venv and app/main.py)."
        if panel.runModal() == .OK, let url = panel.url {
            backendDir = url
            await start()
        }
    }

    // MARK: Lifecycle

    func start() async {
        status = .checking
        // Reuse a backend that's already up (manual run, or a prior instance).
        if await isHealthy() {
            status = .connected(managed: false)
            return
        }
        guard let dir = resolveBackendDir() else {
            status = .needsBackendFolder
            return
        }
        do {
            try launch(dir: dir)
        } catch {
            status = .failed("Could not start backend: \(error.localizedDescription)")
            return
        }
        status = .starting
        if await waitForHealth(timeout: 45) {
            status = .connected(managed: true)
        } else {
            let tail = logTail.isEmpty ? "" : "\n\n\(logTail)"
            status = .failed("Backend did not become healthy in time.\(tail)")
            stop()
        }
    }

    private func launch(dir: URL) throws {
        let python = dir.appendingPathComponent(".venv/bin/python")
        let proc = Process()
        proc.executableURL = python
        proc.arguments = ["-m", "uvicorn", "app.main:app", "--port", "8000"]
        proc.currentDirectoryURL = dir

        // A GUI app doesn't inherit the shell PATH, so ffmpeg/ffprobe (Homebrew)
        // wouldn't resolve for the backend's subprocesses. Fix PATH and also pass
        // absolute tool paths the backend reads from the environment.
        var env = ProcessInfo.processInfo.environment
        let binDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        env["PATH"] = (binDirs + [env["PATH"] ?? ""]).joined(separator: ":")
        if let ff = firstExisting(binDirs.map { "\($0)/ffmpeg" }) { env["EDIDOM_FFMPEG"] = ff }
        if let fp = firstExisting(binDirs.map { "\($0)/ffprobe" }) { env["EDIDOM_FFPROBE"] = fp }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.appendLog(text) }
        }
        outPipe = pipe

        proc.terminationHandler = { [weak self] finished in
            Task { @MainActor in self?.handleTermination(finished) }
        }

        try proc.run()
        process = proc
    }

    func stop() {
        guard let proc = process else { return }
        outPipe?.fileHandleForReading.readabilityHandler = nil
        if proc.isRunning {
            proc.terminate()  // SIGTERM -> FastAPI lifespan shutdown -> ffmpeg cleanup
            let deadline = Date().addingTimeInterval(4)
            while proc.isRunning && Date() < deadline { usleep(100_000) }
            if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
        }
        process = nil
        outPipe = nil
    }

    func retry() async {
        await start()
    }

    // MARK: Health

    private func isHealthy() async -> Bool {
        (try? await api.health())?.ok == true
    }

    private func waitForHealth(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // If the process died during startup, stop waiting.
            if let proc = process, !proc.isRunning { return false }
            if await isHealthy() { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    // MARK: Helpers

    private func appendLog(_ text: String) {
        logTail = String((logTail + text).suffix(4000))
    }

    private func handleTermination(_ proc: Process) {
        if process === proc {
            if case .connected(true) = status {
                status = .failed("Backend exited unexpectedly (code \(proc.terminationStatus)).")
            }
            process = nil
        }
    }

    private func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.fileExists(atPath: $0) }
    }
}
