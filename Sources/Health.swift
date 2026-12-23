import AppKit
import Network

@MainActor final class NetworkChanges {
    private var monitor: NWPathMonitor?
    private var debounce: Task<Void,Never>?
    private var first = true
    func start(_ notify: @escaping @MainActor (Bool)->Void) {
        stop()
        let item = NWPathMonitor()
        monitor = item
        item.pathUpdateHandler = { [weak self,weak item] path in
            let lost = path.status != .satisfied
            Task { @MainActor in
                guard let self,let item,self.monitor === item else { return }
                defer { self.first = false }
                if self.first && !lost { return }
                self.debounce?.cancel()
                self.debounce = Task {
                    if !lost { try? await Task.sleep(for:.milliseconds(600)) }
                    if !Task.isCancelled { notify(lost) }
                }
            }
        }
        item.start(queue:.global(qos:.utility))
    }
    func stop() {
        monitor?.cancel()
        monitor = nil
        debounce?.cancel()
        first = true
    }
}

@MainActor extension Model {
    // An older menu and a joined window can both edit the live kernel. Preserve
    // only explicit choices, never pin a default, fallback or URL test group.
    func syncJoinedChoices(routing: Routing, choices: [String:String], link:Link, writeBack:Bool = true) {
        guard joined else { return }
        let disk = try? load(Preferences.self, store.prefsURL)
        var merged = disk ?? preferences
        merged.routing = routing
        merged.link = link
        for group in profile?.groups ?? [] where group.adjustable {
            if (merged.choices[group.tag] != nil || preferences.choices[group.tag] != nil),
               let choice = choices[group.tag], group.members.contains(choice) {
                merged.choices[group.tag] = choice
            }
        }
        if preferences != merged { preferences = merged }
        if writeBack, let disk, disk != merged { persist() }
    }
    func displayState(_ state:[String:JSON], report:Policy.Report? = nil) {
        var choices = current, times = [String:Int]()
        var delays = state.compactMapValues { Policy.history($0,seconds:120) }
        if let report {
            delays.merge(report.success) { _,fresh in fresh }
            for tag in report.failed { delays[tag] = nil }
        }
        for g in profile?.groups ?? [] {
            // Periodic probes may overlap a manual change. Never restore a
            // selector from the copy taken before probing.
            guard let probe = report != nil && g.adjustable ? current[g.tag] : state[g.tag]?["now"] as? String else { continue }
            let selection = g.original(probe)
            choices[g.tag] = selection
            if g.ordered, let index = g.members.firstIndex(of:selection),
               let aliases = g.probes, aliases.indices.contains(index) {
                times[g.tag] = delays[aliases[index]]
            } else { times[g.tag] = delays[probe] }
        }
        if current != choices { current = choices }
        if latencies != times { latencies = times }
        if nodeDelays != delays { nodeDelays = delays }
    }
    @discardableResult func inspect() -> Task<Void,Never>? {
        guard let s = active, online, !applying else { return nil }
        inspection += 1
        let revision = inspection
        return Task {
            do {
                let state = try await s.api.proxies()
                let mode = joined ? try await s.api.call("/configs")["mode"] as? String : nil
                guard active === s, online, !applying, revision == inspection else { return }
                displayState(state)
                if joined, let mode, let routing = Routing(rawValue:mode.lowercased()) {
                    syncJoinedChoices(routing:routing,choices:current,link:s.settings.link)
                }
            } catch {
                if active === s && online && revision == inspection { self.error = "暂时无法读取内核状态" }
            }
        }
    }
    func pathChanged(offline lost: Bool) {
        clearConnectivity()
        guard online && !joined else { return }
        offline = lost
        checkTimer?.invalidate()
        lastCheck.removeAll()
        latencies.removeAll()
        nodeDelays.removeAll()
        if checking {
            refreshPending = !lost
            probes?.cancel()
        } else if !lost { check(force:true,automatic:true) }
    }
    private func dueTime(_ group: Group) -> Date {
        (lastCheck[group.id] ?? .distantPast).addingTimeInterval(Double(max(15,group.interval ?? 60)))
    }
    private func armCheck() {
        checkTimer?.invalidate()
        guard online, !joined, !offline, let date = profile?.groups.filter(\.ordered).map(dueTime).min() else { return }
        let timer = Timer(fire:max(date,Date().addingTimeInterval(1)),interval:0,repeats:false) { [weak self] _ in
            Task { @MainActor in self?.check(force:false) }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer,forMode:.common)
        checkTimer = timer
    }
    func check(force: Bool, initial:Bool = false, automatic:Bool = false) {
        guard let s = active, online, let profile, !offline, !checking else { return }
        let now = Date()
        let due = Set(profile.groups.filter { $0.ordered && (force || dueTime($0) <= now.addingTimeInterval(1)) }.map(\.id))
        if !force && due.isEmpty { armCheck(); return }
        checking = true
        for id in due { lastCheck[id] = now }
        probes = Task {
            defer {
                if active === s {
                    checking = false
                    if refreshPending && online && !offline {
                        refreshPending = false
                        check(force:true,automatic:true)
                    } else { armCheck() }
                }
            }
            do {
                // A network change must not fan out to hundreds of manual nodes.
                let report = try await Policy.refresh(profile,api:s.api,force:force,due:due,initial:initial,
                                                      includeManual:!automatic)
                try Task.checkCancellation()
                guard active === s && online else { return }
                let results = report.success
                if !force { displayState(report.state,report:report) }
                if force && !automatic {
                    let noResponse = "没有节点响应测速，已保留原选择"
                    if results.isEmpty {
                        notice = nil
                        if error == nil { error = noResponse }
                    } else {
                        if error == noResponse { error = nil }
                        notice = "测速收到 \(results.count) 个响应。可点「实测联网」检查当前出口。"
                    }
                }
                unavailable = results.isEmpty && !profile.groups.allSatisfy(\.adjustable)
                // A forced check can change native URL-test winners.
                if force { inspect() }
            } catch {
                if active === s && online && !Task.isCancelled { self.error = "线路检查未完成"; inspect() }
            }
        }
    }
}
