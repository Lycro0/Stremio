import Foundation
@main struct RemuxTests {
    static func main() {
        let file = URL(fileURLWithPath:"/test.mkv")
        func check(_ v: RemuxPlan.Streams.Video, _ a: RemuxPlan.Streams.Audio,
                   encrypted: Bool = false, subs: Bool = false) -> RemuxPlan {
            RemuxPlan.evaluate(enabled:true, url:file,
                streams:.init(video:v, audio:a, encrypted:encrypted, needsSubtitleConversion:subs))
        }
        precondition(RemuxPlan.evaluate(enabled:false,url:file,streams:nil) == .disabled)
        precondition(RemuxPlan.evaluate(enabled:true,url:file,streams:nil) == .needsInspection)
        precondition(RemuxPlan.evaluate(enabled:true,url:URL(string:"https://example.invalid/a.mkv")!,streams:nil) == .ineligible)
        precondition(check(.dualLayerDV,.aac) == .unsupported)
        precondition(check(.hevc,.trueHD) == .unsupported)
        precondition(check(.hevc,.dts) == .unsupported)
        precondition(check(.h264,.aac,encrypted:true) == .unsupported)
        precondition(check(.hevc,.aac,subs:true) == .unsupported)
        precondition(check(.hevc,.eac3) == .candidate)
        print("Remux eligibility tests passed (9)")
    }
}
