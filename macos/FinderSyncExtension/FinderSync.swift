import Cocoa
import FinderSync

class FinderSync: FIFinderSync {
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "")
        switch menuKind {
        case .contextualMenuForItems, .contextualMenuForContainer:
            let item = NSMenuItem(
                title: "Send with AgentOS",
                action: #selector(sendWithAgentOS(_:)),
                keyEquivalent: ""
            )
            item.image = NSImage(named: NSImage.shareTemplateName)
            item.tag = menuKind == .contextualMenuForContainer ? 1 : 0
            menu.addItem(item)
        default:
            break
        }
        return menu
    }

    @IBAction func sendWithAgentOS(_ sender: AnyObject?) {
        var paths: [String] = []

        if let menuItem = sender as? NSMenuItem, menuItem.tag == 1 {
            if let dirURL = FIFinderSyncController.default().targetedURL() {
                paths = [dirURL.path]
            }
        } else {
            if let selectedURLs = FIFinderSyncController.default().selectedItemURLs(),
               !selectedURLs.isEmpty {
                paths = selectedURLs.map { $0.path }
            }
        }

        guard !paths.isEmpty else { return }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: paths) else {
            return
        }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+/=")
        let base64 = jsonData.base64EncodedString()
        guard let encoded = base64.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return
        }

        let urlString = "agentos://nearby-send?files=\(encoded)"
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
