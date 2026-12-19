// WebAssembly entry point for the Chrome build (a WASI reactor).
// JS talks to the shared Studio with JSON requests through linear memory:
//   ptr = tg_alloc(n); write UTF-8 request; len = tg_call(ptr, n); tg_free(ptr)
//   read `len` bytes of UTF-8 JSON response at tg_result_ptr()
// See web/src/engine/bridge.ts.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import TangibilityModel
import TangibilityStudio

struct Request: Decodable {
    var cmd: String
    var edit: SpecEdit?
    var id: String?
    var drill: String?
    var mode: AppMode?
    var steps: Int?
    var prompt: String?
    var maxNewTokens: Int?
    var temperature: Float?
    var time: Double?
    var spec: ModelSpec?
    var corpus: String?
    var templateID: String?
    var label: String?
    /// Include these in the response.
    var want: [String]?
}

struct TemplateInfo: Encodable { var id: String; var title: String; var summary: String }

struct Response: Encodable {
    var ok = true
    var error: String?
    var status: Status?
    var outline: [OutlineRow]?
    var inspector: Inspector?
    var scene: SceneGraph?
    var runs: [RunSummary]?
    var spec: ModelSpec?
    var text: String?
    var newToken: String?
    var templates: [TemplateInfo]?
}

nonisolated(unsafe) var studio: Studio?
nonisolated(unsafe) var result: [UInt8] = []

func handle(_ r: Request) throws -> Response {
    var res = Response()
    if r.cmd == "init" {
        studio = Studio(corpus: r.corpus ?? "", templateID: r.templateID ?? "transformer")
    }
    guard let s = studio else { throw SpecIssue(.error, "Call init first.") }
    switch r.cmd {
    case "init", "get": break
    case "loadTemplate": try s.loadTemplate(r.templateID ?? "transformer")
    case "setCorpus": s.corpus = r.corpus ?? s.corpus; s.resetRun()
    case "edit": if let e = r.edit { try s.apply(e) }
    case "setSpec": if let sp = r.spec { try s.setSpec(sp) }
    case "select": s.select(r.id)
    case "toggle": if let id = r.id { s.toggleExpanded(id) }
    case "pick": s.pick(componentID: r.id, drillTarget: r.drill)
    case "mode": if let m = r.mode { s.setMode(m) }
    case "startRun": try s.startRun(label: r.label)
    case "resetRun": s.resetRun()
    case "removeRun": if let id = r.id { s.removeRun(id) }
    case "train": try s.train(steps: r.steps ?? 1)
    case "generate":
        // One token per call so the UI can animate each one.
        let prompt = r.prompt ?? ""
        var produced: String?
        let text = try s.generate(prompt: prompt, maxNewTokens: r.maxNewTokens ?? 1,
                                  temperature: r.temperature ?? 0.8) { f in
            produced = f.newTokenIndex.map { f.tokens[$0] }
            return true
        }
        res.text = text
        res.newToken = produced
    default: throw SpecIssue(.error, "Unknown command \(r.cmd).")
    }
    let want = Set(r.want ?? ["status"])
    if want.contains("status") { res.status = s.status() }
    if want.contains("outline") { res.outline = s.outline() }
    if want.contains("inspector"), let id = s.view.selected { res.inspector = s.inspector(for: id) }
    if want.contains("scene") { res.scene = s.scene(time: r.time ?? s.view.time) }
    if want.contains("runs") { res.runs = s.compareRuns() }
    if want.contains("spec") { res.spec = s.spec }
    if want.contains("templates") {
        res.templates = Studio.templates.map { TemplateInfo(id: $0.id, title: $0.title, summary: $0.summary) }
    }
    return res
}

@_expose(wasm, "tg_alloc")
@_cdecl("tg_alloc")
public func tg_alloc(_ n: Int32) -> UnsafeMutableRawPointer {
    UnsafeMutableRawPointer.allocate(byteCount: Int(max(n, 1)), alignment: 16)
}

@_expose(wasm, "tg_free")
@_cdecl("tg_free")
public func tg_free(_ p: UnsafeMutableRawPointer) { p.deallocate() }

@_expose(wasm, "tg_result_ptr")
@_cdecl("tg_result_ptr")
public func tg_result_ptr() -> UnsafeMutableRawPointer {
    result.withUnsafeMutableBytes { $0.baseAddress! }
}

@_expose(wasm, "tg_call")
@_cdecl("tg_call")
public func tg_call(_ p: UnsafeMutableRawPointer, _ n: Int32) -> Int32 {
    let data = Data(bytes: p, count: Int(n))
    let response: Response
    do {
        response = try handle(JSONDecoder().decode(Request.self, from: data))
    } catch let e as SpecIssue {
        response = Response(ok: false, error: e.message, status: studio?.status())
    } catch {
        response = Response(ok: false, error: "\(error)", status: studio?.status())
    }
    let out = (try? JSONEncoder().encode(response)) ?? Data(#"{"ok":false,"error":"encode failed"}"#.utf8)
    result = Array(out)
    if result.isEmpty { result = [0] }
    return Int32(out.count)
}
