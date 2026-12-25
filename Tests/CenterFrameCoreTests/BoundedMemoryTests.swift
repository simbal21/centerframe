import Testing
@testable import CenterFrameCore

@Suite("Bounded memory: the oldest goes first")
struct BoundedMemoryTests {
    @Test func beyondTheCapacityOnlyTheOldestIsForgotten() {
        var memory = BoundedMemory<Int, String>(capacity: 3)
        for key in 1...4 { memory[key] = "\(key)" }
        #expect(memory.count == 3)
        #expect(memory[1] == nil)
        #expect(memory[2] == "2" && memory[3] == "3" && memory[4] == "4")
    }

    @Test func settingAgainMakesItTheNewest() {
        var memory = BoundedMemory<Int, String>(capacity: 2)
        memory[1] = "a"
        memory[2] = "b"
        memory[1] = "a2"
        memory[3] = "c"
        #expect(memory[1] == "a2")
        #expect(memory[2] == nil)
        #expect(memory[3] == "c")
    }

    @Test func removingFreesItsPlace() {
        var memory = BoundedMemory<Int, Int>(capacity: 2)
        memory[1] = 1
        memory[2] = 2
        memory[1] = nil
        memory[3] = 3
        #expect(memory[2] == 2 && memory[3] == 3 && memory.count == 2)
    }
}
