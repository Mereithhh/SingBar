import Foundation

struct Probe: Hashable {
    let tag: String
    let url: String
}
enum Policy {
    struct Report {
        var state: [String:JSON]
        var success: [String:Int]
        var failed: Set<String>
    }
    // Use subscription order, not the fastest successful response. Preserve a
    // known working selection if the entire probe target is down.
    static func winner(_ group: Group, healthy: Set<String>, previous: String?) -> String? {
        let tags = group.probes ?? group.members
        guard group.ordered && tags.count == group.members.count else { return nil }
        if let i = tags.firstIndex(where: healthy.contains) { return group.members[i] }
        if let previous, group.members.contains(previous) { return previous }
        return group.members.first
    }

    static func plan(_ groups:[Group], state:[String:JSON], force:Bool) -> (pending:[Probe], delays:[String:Int]) {
        var priorities = [Probe:Int](), pending = [Probe](), cached = [String:Int]()
        for g in groups {
            guard let url = g.url else { continue }
            for (index,tag) in (g.probes ?? g.members).enumerated() {
                let item = Probe(tag:tag,url:url)
                if let old = priorities[item] {
                    priorities[item] = min(index,old)
                    continue
                }
                priorities[item] = index
                if !force,let delay = history(state[tag],seconds:max(5,(g.interval ?? 60)-5)) {
                    cached[tag] = delay
                } else { pending.append(item) }
            }
        }
        if !force { pending.sort { priorities[$0]! < priorities[$1]! } }
        return (pending,cached)
    }
    // A later candidate cannot affect an ordered group if a higher priority
    // candidate has already succeeded. It may still be needed by another group.
    static func needed(_ probe:Probe, groups:[Group], success:[String:Int]) -> Bool {
        for g in groups where g.url == probe.url {
            for tag in g.probes ?? g.members {
                if tag == probe.tag { return true }
                if g.ordered && success[tag] != nil { break }
            }
        }
        return false
    }
    static func history(_ proxy:JSON?,seconds:Int) -> Int? {
        guard let h = (proxy?["history"] as? [JSON])?.last, let ms = h["delay"] as? Int,ms > 0,
              let stamp = h["time"] as? String,fresh(stamp,seconds:seconds) else { return nil }
        return ms
    }
    static func refresh(_ profile: Profile, api: Controller, force: Bool = false,
                        due: Set<String>? = nil, initial: Bool = false, includeManual:Bool = true) async throws -> Report {
        // Let the engine populate URL-test history before scheduling identical checks.
        if initial && !force { try await Task.sleep(for:.milliseconds(1050)) }
        var state = try await api.proxies()
        let groups = profile.groups.filter { g in
            force ? g.url != nil && (includeManual || !g.adjustable) : g.ordered && (due?.contains(g.tag) ?? true)
        }
        let work = plan(groups,state:state,force:force)
        var success = work.delays
        var failed = Set<String>()
        await withTaskGroup(of:(String,Int?).self) { tasks in
            var iterator = work.pending.makeIterator()
            func next() -> Probe? {
                while let probe = iterator.next() {
                    if force || needed(probe,groups:groups,success:success) { return probe }
                }
                return nil
            }
            // Reserve two of the six HTTP connections for manual switching and the dashboard.
            for _ in 0..<4 {
                if let p = next() { tasks.addTask { (p.tag,await api.delay(p.tag,url:p.url)) } }
            }
            for await (tag,delay) in tasks {
                if Task.isCancelled { tasks.cancelAll(); break }
                success[tag] = delay
                if delay == nil { failed.insert(tag) }
                if let p = next() { tasks.addTask { (p.tag,await api.delay(p.tag,url:p.url)) } }
            }
        }
        let healthy = Set(success.keys)
        for g in groups where g.ordered {
            try Task.checkCancellation()
            let current = state[g.tag]?["now"] as? String
            if let selected = winner(g,healthy:healthy,previous:current), selected != current {
                try await api.select(g.tag,selected)
                state[g.tag]?["now"] = selected
            }
        }
        return Report(state:state,success:success,failed:failed)
    }

    static func fresh(_ value: String, seconds: Int) -> Bool {
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds:value.contains("."))
        guard let date = try? style.parse(value) else { return false }
        return (0...Double(max(0, seconds))).contains(-date.timeIntervalSinceNow)
    }
}
