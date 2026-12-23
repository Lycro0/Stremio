import Foundation

@main struct SyncTests {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = PendingMutationStore(root:root)
        let actor = LibrarySyncActor(store:store)
        let item: API.Object = ["_id":"tt1","name":"A","type":"series","removed":false,
            "state":["watched":"tt1:1:2:31:eJxjaKgPBAAC0wFR","timesWatched":2,"unknown":42] as API.Object]
        let change = LibraryMutation(id:"tt1",name:"A",type:"series",action:.progress("tt1:1:2",500,1000,500,true))
        for i in 1...3 {
            let io = LibraryTransport(scope:"scope"+String(i),read:{ _ in
                if i == 1 { throw URLError(.notConnectedToInternet) }
                if i == 2 { return [["_id":"tt1"]] }
                throw API.ServerError(code:1,message:"Session does not exist")
            },write:{ _ in fatalError("unexpected write") })
            do { try await actor.submit(change,via:io); fatalError("accepted failed read") } catch {}
            let queued = try store.read(io.scope+"-"+LibrarySyncActor.digest("tt1"))
            precondition(queued.count == 1)
        }
        precondition(!API.ServerError(code:999,message:"unknown").isInvalidSession)
        print("SYNC-01 through SYNC-04 passed")
        var row = item
        var writes = 0
        let io = LibraryTransport(scope:"lost",read:{ _ in [row] },write:{ update in
            row = update
            writes += 1
            throw URLError(.timedOut)
        })
        do { try await actor.submit(change,via:io); fatalError() } catch {}
        let recovered = LibrarySyncActor(store:store)
        await recovered.resume(io)
        let queue = try store.read("lost-"+LibrarySyncActor.digest(change.id))
        precondition(queue.isEmpty && writes == 1)
        let newer = LibraryMutation(id:"tt1",name:"A",type:"series",action:.progress("tt1:1:2",900,1000,400,false))
        var later = newer
        later.date = change.date.addingTimeInterval(5)
        let latest = try later.applying(to:row)
        let merged = try change.applying(to:latest)
        let state = merged["state"] as! API.Object
        precondition(state["timeOffset"] as? Int64 == 900)
        let first = SessionStore(secure:MemoryStorage(),mirror:MemoryStorage())
        let second = SessionStore(secure:MemoryStorage(),mirror:MemoryStorage())
        try await ViewerLibrary.device(first).mutate(change)
        precondition(second.cached("deviceList") == nil && first.cached("deviceList")?.count == 1)
        let big = (0..<10000).map { ["_id":"tt"+String($0),"name":"Film","type":"movie"] as API.Object }
        precondition(API.parseLibrary(big).count == 10000)
        let pending = try store.read("scope1-"+LibrarySyncActor.digest(change.id))
        precondition(pending.first?.uuid == change.uuid)
        let removed = try LibraryMutation(id:"tt1",name:"A",type:"series",action:.membership(false)).applying(to:merged)
        let original = item["state"] as! API.Object
        precondition(WatchedBitfield(original).matches(removed["state"] as! API.Object))
        precondition(state["unknown"] as? Int == 42)
        print("SYNC-05 through SYNC-10 passed")
    }
}
