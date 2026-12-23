import Foundation

// The rough run's first layer: hours of listening in seconds. scripts/rough_run.sh starts it.
//
//   Rough [--seeds 1-24] [--hours 12] [--story] [--follow book-25]
//
// Exit code 1 when anything went wrong. `--seeds 7-7 --story` tells what led up to each fault, and
// `--follow` prints every tap and every change of one book's place, here and on the server.

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments
func value(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
}
let ends = (value("--seeds") ?? "1-24").split(separator: "-").compactMap { Int($0) }
let seeds = ends.count == 2 && ends[0] <= ends[1] ? ends[0]...ends[1] : 1...24
let hours = Double(value("--hours") ?? "") ?? 12
let tellsStory = arguments.contains("--story")

let time = VirtualTime.shared
time.takeOver()
let root = FileManager.default.temporaryDirectory.appending(path: "UnfoldRough/\(UUID().uuidString)")
let began = Date()
var faults: [Fault] = []
var total = (hours: 0.0, heard: 0.0, counted: 0.0, actions: 0, calls: 0, signIns: 0, delayed: 0, ended: 0)
var playing = (seconds: 0.0, calls: 0), paused = (seconds: 0.0, calls: 0, redraws: [String: Int](), writes: 0, rounds: 0)
var reasons: [String: Int] = [:], paths: [String: Int] = [:]
var longest = 0.0

/// Memory the system holds this process to account for, in megabytes.
func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

for seed in seeds {
    let start = time.seconds
    time.forgetLongest()
    let listener = Listener(seed: seed, root: root)
    listener.followed = value("--follow")
    let isDone = Flag()
    Task { @MainActor in
        await listener.listen(hours: hours)
        isDone.isSet = true
    }
    switch time.run(until: { isDone.isSet }) {
    case .done: break
    case .stuck: listener.fault("hang", "nothing left to do, and the listening is not over")
    case .spinning: listener.fault("hang", "200,000 rounds of work with no time passing")
    }
    faults += listener.faults
    total.hours += (time.seconds - start) / 3600
    total.heard += listener.heard
    total.counted += listener.heardByServer
    total.actions += listener.actions
    total.calls += listener.asked
    total.signIns += listener.signIns
    total.delayed += listener.delayed
    total.ended += listener.booksEnded
    playing.seconds += listener.secondsPlaying
    playing.calls += listener.callsPlaying
    paused.seconds += listener.secondsPaused
    paused.calls += listener.callsPaused
    paused.redraws.merge(listener.redrawsPaused, uniquingKeysWith: +)
    paths.merge(listener.pathsPaused, uniquingKeysWith: +)
    paused.writes += listener.writesPaused
    paused.rounds += listener.roundsPaused
    longest = max(longest, time.longestMain)
    for (reason, count) in listener.reasons { reasons[reason, default: 0] += count }
}

func rate(_ count: Int, _ seconds: Double) -> Double { seconds > 0 ? Double(count) * 3600 / seconds : 0 }
let callsPlaying = rate(playing.calls, playing.seconds)
let roundsPaused = paused.seconds > 0 ? Double(paused.rounds) / paused.seconds : 0
@MainActor func overall(_ kind: String, _ detail: String) { faults.append(Fault(kind: kind, detail: detail, seed: 0, at: 0, story: [])) }
if callsPlaying > Limits.callsPlaying { overall("busy while playing", "\(Int(callsPlaying)) calls an hour") }
if roundsPaused > Limits.roundsPaused { overall("busy while paused", "\(roundsPaused) rounds of work a second") }
for (what, count) in paused.redraws.sorted(by: { $0.key < $1.key }) where rate(count, paused.seconds) > 1 {
    overall("busy while paused", "\(count) changes to the screen: \(what)")
}
if rate(paused.writes, paused.seconds) > 1 { overall("busy while paused", "\(paused.writes) pauses with writes to the disk") }
if rate(paused.calls, paused.seconds) > 1 { overall("busy while paused", "\(paused.calls) calls to the server") }

print(String(format: "Package layer: %d seeds, %.0f hours lived, %.0f listened, %d taps, %d books ended, %d calls, in %.0f s",
             seeds.count, total.hours, total.heard / 3600, total.actions, total.ended, total.calls, Date().timeIntervalSince(began)))
print(String(format: "  longest on the main actor %.0f ms; %.0f calls an hour playing; memory %.0f MB",
             longest * 1000, callsPlaying, footprint()))
print(String(format: "  paused, %.0f hours: %d calls, %d writes, %d screen changes, %.1f rounds of work a second",
             paused.seconds / 3600, paused.calls, paused.writes, paused.redraws.values.reduce(0, +), roundsPaused))
for (path, count) in paths.sorted(by: { ($0.value, $0.key) > ($1.value, $1.key) }) { print("    \(count) of \(path)") }
print(String(format: "  listening counted on the server: %.1f%% of what was heard; signed in again %d times",
             total.heard > 0 ? total.counted / total.heard * 100 : 0, total.signIns))
if total.delayed > 0 { print("  places that waited a day after three refusals: \(total.delayed)") }
for (reason, count) in reasons.sorted(by: { $0.key < $1.key }) { print("  shown \(count) times: \(reason)") }

if faults.isEmpty {
    print("  no faults")
    exit(0)
}
for (kind, all) in Dictionary(grouping: faults, by: \.kind).sorted(by: { $0.key < $1.key }) {
    print("FAULT \(kind): \(all.count) times, seeds \(Set(all.map(\.seed)).sorted().prefix(12).map(String.init).joined(separator: " "))")
    for one in all.prefix(tellsStory ? 3 : 6) {
        print("    seed \(one.seed) at \(Int(one.at)) s: \(one.detail)")
        if tellsStory { one.story.forEach { print("      \($0)") } }
    }
}
exit(1)

final class Flag: @unchecked Sendable { var isSet = false }
