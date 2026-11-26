// Diagnostic only (NOT part of yWindow product): which process does macOS treat as "responsible"
// for this process? Uses private libsystem symbol via dlsym, read-only, for permission attribution debugging.
import Foundation
import ApplicationServices
typealias F = @convention(c) (pid_t) -> pid_t
let h = dlopen(nil, RTLD_NOW)
if let s = dlsym(h, "responsibility_get_pid_responsible_for_pid") {
    let f = unsafeBitCast(s, to: F.self)
    var p = getpid()
    for _ in 0..<6 {
        let r = f(p)
        var buf = [CChar](repeating: 0, count: 4096)
        proc_pidpath(r, &buf, 4096)
        print("pid \(p) -> responsible pid \(r) \(String(cString: buf))")
        if r == p { break }; p = getppid() == p ? p : getppid(); break
    }
    for q in [getppid()] { let r = f(q); var b = [CChar](repeating: 0, count: 4096); proc_pidpath(r, &b, 4096); print("parent \(q) -> responsible \(r) \(String(cString: b))") }
} else { print("symbol not available") }
print("AXIsProcessTrusted(this diag process) = \(AXIsProcessTrusted())")
