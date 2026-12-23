import Foundation

enum TailnetExample {
    static func names() -> TailnetNames {
        let names = ["build","database","git","home","media","runner","staging","studio"]
        let addresses = Dictionary(uniqueKeysWithValues:names.enumerated().map { ($1,["100.70.0.\($0+2)"]) })
        let servers:[[String:Any]] = [
            ["type":"hosts","tag":"tailnet-hosts","predefined":addresses],
            ["type":"udp","tag":"dns","server":"100.100.100.100","detour":"gateway"]
        ]
        let dns:JSON = ["servers":servers,"rules":[
            ["domain":names,"server":"tailnet-hosts"],["domain_suffix":["mesh.example"],"server":"dns"]
        ] as [JSON]]
        var rules:[JSON] = names.map {
            ["domain":[$0],"action":"route-options","override_address":addresses[$0]![0]]
        }
        rules.append(["domain_suffix":["mesh.example"],"outbound":"gateway"])
        rules.append(["ip_cidr":["100.70.0.0/16"],"outbound":"gateway"])
        return TailnetNames(["dns":dns,"route":["rules":rules],"outbounds":[["type":"selector","tag":"gateway"]]])!
    }
    static func checkAnswers() {
        let info = names()
        precondition(info.live != nil)
        let row:JSON = ["name":"build.mesh.example.","type":1,"data":"100.70.0.38"]
        func read(_ rows:[JSON],truncated:Bool = false,status:Int = 0) -> String? {
            info.address(for:"build",answer:["Status":status,"TC":truncated,"Answer":rows])
        }
        precondition(read([row]) == "100.70.0.38")
        precondition(read([row],truncated:true) == nil && read([row],status:3) == nil)
        precondition(read([]) == nil && read([row,row]) == nil)
        for (key,value) in [("name","other.mesh.example."),("data","100.71.0.8"),("data","127.0.0.1")] {
            var bad = row
            bad[key] = value
            precondition(read([bad]) == nil)
        }
        print("private DNS inspector: exact question, status, single A record and profile subnet OK")
    }
}
