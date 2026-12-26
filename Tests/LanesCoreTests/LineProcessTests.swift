import Foundation
import Testing
@testable import LanesCore

@Suite("Programs that talk in lines", .serialized) struct LineProcessTests {
    private static func threads() -> Int {
        var list: thread_act_array_t?, count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return 0 }
        for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        return Int(count)
    }

    /// Each conversation is a program. Hundreds of them in a day leave nothing behind here.
    @Test func manyThatEndLeaveNoThreads() async throws {
        let before = Self.threads()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<60 {
                group.addTask {
                    let one = LineProcess("/bin/echo", ["{}"], environment: [:], folder: "/")
                    try? one.start()
                    for await _ in one.lines {}
                    await one.close()
                }
            }
        }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        #expect(Self.threads() < before + 25, "\(before) threads, and then \(Self.threads())")
    }
}
