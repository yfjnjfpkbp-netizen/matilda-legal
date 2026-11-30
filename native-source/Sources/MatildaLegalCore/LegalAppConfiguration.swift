import Foundation

public enum LegalConfigurationError: LocalizedError, Equatable {
    case emptyOption(String)
    case duplicateOption(String)
    case emptyEnvironmentVariable(String)
    case missingDataRoot
    case missingProjectRoot
    case missingNode24
    case nodeIsNotExecutable(String)
    case invalidNodeVersion(String)
    case serviceBundleMissing(String)

    public var errorDescription: String? {
        switch self {
        case let .emptyOption(option): return "\(option) requires a non-empty explicit path."
        case let .duplicateOption(option): return "\(option) was supplied more than once."
        case let .emptyEnvironmentVariable(name): return "\(name) must not be empty when supplied."
        case .missingDataRoot: return "An explicit legal data root or project root is required before starting the service."
        case .missingProjectRoot: return "An explicit legal project root is required to locate the supplied Node service."
        case .missingNode24: return "Node 24 was not found. Set MATILDA_LEGAL_NODE to its executable or add it to PATH."
        case let .nodeIsNotExecutable(path): return "The configured Node executable is not executable: \(path)"
        case let .invalidNodeVersion(version): return "The legal service requires Node 24; the configured executable reported \(version)."
        case let .serviceBundleMissing(path): return "The built legal service is unavailable at \(path)."
        }
    }
}

public struct LegalAppConfiguration: Sendable, Equatable {
    public var projectRoot: URL?
    public var dataRoot: URL?
    public var legacyWorkspace: URL?
    public var nodeExecutable: URL?

    public init(projectRoot: URL? = nil, dataRoot: URL? = nil, legacyWorkspace: URL? = nil, nodeExecutable: URL? = nil) {
        self.projectRoot = projectRoot
        self.dataRoot = dataRoot
        self.legacyWorkspace = legacyWorkspace
        self.nodeExecutable = nodeExecutable
    }

    /// Resolves only explicitly supplied paths. In particular, a project root does not
    /// opt into legacy migration and an absent project root does not trigger discovery.
    public static func fromEnvironment(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = CommandLine.arguments
    ) throws -> LegalAppConfiguration {
        var projectArgument: String?
        var dataArgument: String?
        var legacyArgument: String?

        for argument in arguments {
            try assign(&projectArgument, argument: argument, option: "--project-root=")
            try assign(&dataArgument, argument: argument, option: "--data-root=")
            try assign(&legacyArgument, argument: argument, option: "--legacy-workspace=")
        }

        let packagedProject = Bundle.main.object(forInfoDictionaryKey: "MatildaLegalProjectRoot") as? String
        let packagedDataRoot = Bundle.main.object(forInfoDictionaryKey: "MatildaLegalDataRoot") as? String
        let projectValue = try projectArgument.map { $0 } ?? environmentValue(environment, "MATILDA_LEGAL_PROJECT") ?? packagedProject
        let explicitDataValue = try dataArgument.map { $0 } ?? environmentValue(environment, "MATILDA_LEGAL_DATA_ROOT")
        let projectRoot = projectValue.map(fileURL)
        let dataRoot = explicitDataValue.map(fileURL) ?? packagedDataRoot.map(fileURL) ?? projectRoot?.appendingPathComponent(".development-profile", isDirectory: true)

        let nodeExecutable: URL?
        if let configuredNode = try environmentValue(environment, "MATILDA_LEGAL_NODE") {
            nodeExecutable = fileURL(configuredNode)
        } else {
            nodeExecutable = locateNode(in: environment["PATH"] ?? "")
        }

        return LegalAppConfiguration(
            projectRoot: projectRoot,
            dataRoot: dataRoot,
            legacyWorkspace: legacyArgument.map(fileURL),
            nodeExecutable: nodeExecutable
        )
    }

    public var serviceBundleURL: URL? {
        let source = projectRoot?.appendingPathComponent("services/legal/dist/legal-service.cjs", isDirectory: false).standardizedFileURL
        if let source, FileManager.default.isReadableFile(atPath: source.path) { return source }
        return Bundle.main.url(forResource: "legal-service", withExtension: "cjs", subdirectory: "legal-runtime")?.standardizedFileURL
    }

    func validatedServiceBundle() throws -> URL {
        guard let serviceBundleURL else { throw LegalConfigurationError.missingProjectRoot }
        guard FileManager.default.isReadableFile(atPath: serviceBundleURL.path) else {
            throw LegalConfigurationError.serviceBundleMissing(serviceBundleURL.path)
        }
        return serviceBundleURL
    }

    func validatedDataRoot() throws -> URL {
        guard let dataRoot else { throw LegalConfigurationError.missingDataRoot }
        return dataRoot
    }

    static func requireNode24(at executable: URL) async throws {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw LegalConfigurationError.nodeIsNotExecutable(executable.path)
        }
        let reported = try await Task.detached(priority: .userInitiated) {
            try nodeVersion(at: executable)
        }.value
        let trimmed = reported.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^v24\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            throw LegalConfigurationError.invalidNodeVersion(trimmed.isEmpty ? "no version" : String(trimmed.prefix(80)))
        }
    }

    private static func nodeVersion(at executable: URL) throws -> String {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = ["--version"]
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        // Both outputs are bounded and neither is logged.
        let out = output.fileHandleForReading.readData(ofLength: 257)
        _ = errors.fileHandleForReading.readData(ofLength: 1025)
        process.waitUntilExit()
        guard process.terminationStatus == 0, out.count <= 256 else { return "an invalid version" }
        return String(decoding: out, as: UTF8.self)
    }

    private static func locateNode(in path: String) -> URL? {
        for directory in path.split(separator: ":", omittingEmptySubsequences: true) {
            let candidate = URL(fileURLWithPath: String(directory), isDirectory: true)
                .appendingPathComponent("node", isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate.standardizedFileURL }
        }
        return nil
    }

    private static func environmentValue(_ environment: [String: String], _ name: String) throws -> String? {
        guard let value = environment[name] else { return nil }
        guard !value.isEmpty else { throw LegalConfigurationError.emptyEnvironmentVariable(name) }
        return value
    }

    private static func assign(_ target: inout String?, argument: String, option: String) throws {
        guard argument.hasPrefix(option) else { return }
        guard target == nil else { throw LegalConfigurationError.duplicateOption(String(option.dropLast())) }
        let value = String(argument.dropFirst(option.count))
        guard !value.isEmpty else { throw LegalConfigurationError.emptyOption(String(option.dropLast())) }
        target = value
    }

    private static func fileURL(_ path: String) -> URL {
        URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }
}
