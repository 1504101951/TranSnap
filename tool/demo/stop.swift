import AppKit
import ApplicationServices
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil }
let a = NSRunningApplication.runningApplications(withBundleIdentifier: "com.coolyang.transnap").first!
let root = AXUIElementCreateApplication(a.processIdentifier)
let bar = attr(root, "AXExtrasMenuBar") as! AXUIElement
let item = (attr(bar, "AXChildren") as! [AXUIElement])[0]
DispatchQueue.global().async { AXUIElementPerformAction(item, "AXPress" as CFString) }
Thread.sleep(forTimeInterval: 0.6)
let menu = (attr(item, "AXChildren") as? [AXUIElement] ?? []).first
let items = menu.flatMap { attr($0, "AXChildren") as? [AXUIElement] } ?? []
let names: Set<String> = ["停止采集", "停止实时翻译"]
let target = items.first { names.contains(attr($0, "AXTitle") as? String ?? "") }
print(items.compactMap { attr($0, "AXTitle") as? String }, target.map { attr($0, "AXEnabled") as Any } ?? "none")
if let target { print(AXUIElementPerformAction(target, "AXPress" as CFString).rawValue) }
else { AXUIElementPerformAction(item, "AXCancel" as CFString); exit(1) }
