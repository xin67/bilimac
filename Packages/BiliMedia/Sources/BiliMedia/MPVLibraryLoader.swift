import Darwin
import Foundation

public struct MPVEventHeader: Sendable, Equatable {
    public let eventID: Int32
    public let error: Int32

    public static let none: Int32 = 0
    public static let shutdown: Int32 = 1
    public static let endFile: Int32 = 7
    public static let fileLoaded: Int32 = 8
}

public enum MPVFormat {
    public static let flag: Int32 = 3
    public static let int64: Int32 = 4
    public static let double: Int32 = 5
}

public final class MPVLoadedLibrary: @unchecked Sendable {
    public typealias CreateFn = @convention(c) () -> OpaquePointer?
    public typealias SetOptionFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
    public typealias SetOptionStringFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    public typealias InitializeFn = @convention(c) (OpaquePointer?) -> Int32
    public typealias CommandFn = @convention(c) (OpaquePointer?, UnsafePointer<UnsafePointer<CChar>?>?) -> Int32
    public typealias SetPropertyStringFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    public typealias GetPropertyFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
    public typealias WaitEventFn = @convention(c) (OpaquePointer?, Double) -> UnsafeRawPointer?
    public typealias TerminateDestroyFn = @convention(c) (OpaquePointer?) -> Void
    public typealias ErrorStringFn = @convention(c) (Int32) -> UnsafePointer<CChar>?

    public let path: String
    private let dlHandle: UnsafeMutableRawPointer

    public let mpvCreate: CreateFn
    public let mpvSetOption: SetOptionFn?
    public let mpvSetOptionString: SetOptionStringFn
    public let mpvInitialize: InitializeFn
    public let mpvCommand: CommandFn
    public let mpvSetPropertyString: SetPropertyStringFn
    public let mpvGetProperty: GetPropertyFn
    public let mpvWaitEvent: WaitEventFn
    public let mpvTerminateDestroy: TerminateDestroyFn
    public let mpvErrorString: ErrorStringFn

    fileprivate init?(path: String, dlHandle: UnsafeMutableRawPointer) {
        func resolve<T>(_ name: String, as type: T.Type) -> T? {
            guard let symbol = dlsym(dlHandle, name) else { return nil }
            return unsafeBitCast(symbol, to: type)
        }

        guard let create = resolve("mpv_create", as: CreateFn.self),
              let setOption = resolve("mpv_set_option_string", as: SetOptionStringFn.self),
              let initialize = resolve("mpv_initialize", as: InitializeFn.self),
              let command = resolve("mpv_command", as: CommandFn.self),
              let setProp = resolve("mpv_set_property_string", as: SetPropertyStringFn.self),
              let getProp = resolve("mpv_get_property", as: GetPropertyFn.self),
              let waitEvent = resolve("mpv_wait_event", as: WaitEventFn.self),
              let terminate = resolve("mpv_terminate_destroy", as: TerminateDestroyFn.self),
              let errorString = resolve("mpv_error_string", as: ErrorStringFn.self) else {
            return nil
        }

        self.path = path
        self.dlHandle = dlHandle
        self.mpvCreate = create
        self.mpvSetOption = resolve("mpv_set_option", as: SetOptionFn.self)
        self.mpvSetOptionString = setOption
        self.mpvInitialize = initialize
        self.mpvCommand = command
        self.mpvSetPropertyString = setProp
        self.mpvGetProperty = getProp
        self.mpvWaitEvent = waitEvent
        self.mpvTerminateDestroy = terminate
        self.mpvErrorString = errorString
    }

    deinit {
        dlclose(dlHandle)
    }

    public func errorDescription(for code: Int32) -> String {
        guard let cStr = mpvErrorString(code) else {
            return "mpv error (\(code))"
        }
        return String(cString: cStr)
    }

    public func runCommand(_ handle: OpaquePointer, _ args: [String]) -> Int32 {
        let cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        defer {
            for ptr in cStrings {
                free(ptr)
            }
        }
        var pointers: [UnsafePointer<CChar>?] = cStrings.map { $0.map { UnsafePointer($0) } }
        pointers.append(nil)
        return pointers.withUnsafeBufferPointer { buffer in
            mpvCommand(handle, buffer.baseAddress)
        }
    }

    public func getDoubleProperty(_ handle: OpaquePointer, name: String) -> Double? {
        var value: Double = 0
        let status = name.withCString { cName in
            mpvGetProperty(handle, cName, MPVFormat.double, &value)
        }
        return status >= 0 ? value : nil
    }

    public func getInt64Property(_ handle: OpaquePointer, name: String) -> Int64? {
        var value: Int64 = 0
        let status = name.withCString { cName in
            mpvGetProperty(handle, cName, MPVFormat.int64, &value)
        }
        return status >= 0 ? value : nil
    }

    public func getFlagProperty(_ handle: OpaquePointer, name: String) -> Bool? {
        var value: Int32 = 0
        let status = name.withCString { cName in
            mpvGetProperty(handle, cName, MPVFormat.flag, &value)
        }
        return status >= 0 ? (value != 0) : nil
    }

    public func pollEvent(_ handle: OpaquePointer, timeout: Double = 0) -> MPVEventHeader? {
        guard let raw = mpvWaitEvent(handle, timeout) else { return nil }
        let eventID = raw.load(fromByteOffset: 0, as: Int32.self)
        let error = raw.load(fromByteOffset: 4, as: Int32.self)
        return MPVEventHeader(eventID: eventID, error: error)
    }
}

public enum MPVLibraryLoader {
    public static func defaultSearchPaths(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        var paths: [String] = []
        if let envPath = environment["BILIMAC_LIBMPV_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            paths.append(envPath)
        }
        paths.append("/opt/homebrew/lib/libmpv.dylib")
        paths.append("/usr/local/lib/libmpv.dylib")
        return paths
    }

    public static var resolvedPath: String? {
        probe(searchPaths: defaultSearchPaths()).resolvedPath
    }

    public static var isAvailable: Bool {
        resolvedPath != nil
    }

    public static func probe(searchPaths: [String]) -> (isAvailable: Bool, resolvedPath: String?) {
        if let loaded = load(searchPaths: searchPaths) {
            return (true, loaded.path)
        }
        return (false, nil)
    }

    public static func load(searchPaths: [String]? = nil) -> MPVLoadedLibrary? {
        let candidates = searchPaths ?? defaultSearchPaths()
        for path in candidates where !path.isEmpty {
            guard FileManager.default.fileExists(atPath: path) else {
                continue
            }
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
                continue
            }
            if let library = MPVLoadedLibrary(path: path, dlHandle: handle) {
                return library
            }
            dlclose(handle)
        }
        return nil
    }
}
