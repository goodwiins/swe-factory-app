import Foundation

@main
struct ModelTests {
    static func main() throws {
        let args = CommandLine.arguments
        let probe = URL(fileURLWithPath: args[1])
        if args.count > 2 {
            for id in ["", args[2]] {
                let data = try Probe.run(.hardware, on: id, script: probe)
                print(String(decoding: data, as: UTF8.self))
            }
            return
        }
        for id in ["work-laptop", "dev@192.0.2.23", "mac.local"] { precondition(Probe.valid(id)) }
        for id in ["", "-t", "a b", "user@-host", "host;cmd", "a\nb"] { precondition(!Probe.valid(id)) }
        let unsafe = try? Probe.run(.start("claude", "$HOME", "abc"), on: "work-laptop", script: probe)
        precondition(unsafe == nil)
        let data = try Probe.run(.snapshot, on: "", script: probe)
        let local = try JSONDecoder().decode(Mac.self, from: data)
        var remote = local
        remote.id = "work-laptop"
        let all = [local, remote].flatMap(Item.all)
        precondition(Set(all.map(\.id)).count == all.count)
        precondition(all.filter { $0.belongs(to: .queue) }.count == 6)
        precondition(all.filter { $0.belongs(to: .needs) }.count == 2)
        precondition(all.filter { $0.belongs(to: .prs) }.count == 2)
        precondition(all.filter { $0.belongs(to: .history) }.count == 2)
        precondition(all.filter { $0.belongs(to: .agents) }.count == 6)
        precondition(all.filter { $0.belongs(to: .blocked) }.count == 2)
        precondition(all.filter { $0.search.contains("DEV-204") && $0.agent != nil }.count == 4)
        print("Swift probe, search, filters, cross-Mac identity and validation passed")
    }
}
