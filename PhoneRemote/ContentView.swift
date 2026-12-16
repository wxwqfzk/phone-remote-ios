import SwiftUI
import WebKit
import AVFoundation

// MARK: - In-app microphone browser (WKWebView)
// Loads the microphone service's HTML page, which contains an <audio> element
// streaming HLS. Keeps listening inside the app instead of jumping to Safari.
struct MicWebView: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // Let the page's <audio autoplay> start without a second tap.
        config.mediaTypesRequiringUserActionForPlayback = []
        if #available(iOS 14.5, *) {
            config.defaultWebpagePreferences.allowsContentJavaScript = true
        }
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .automatic
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        // Keep the audio session active so playback survives screen lock/background.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }
}

// Full-screen in-app browser for the microphone stream.
struct MicBrowserView: View {
    @ObservedObject var api: Api
    let dismiss: () -> Void
    @State private var reloadToken = 0

    private var listenURL: URL? {
        let base = api.audioBase()
        let encoded = api.token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? api.token
        return URL(string: base + "/" + encoded + "/")
    }

    var body: some View {
        NavigationView {
            Group {
                if let url = listenURL {
                    MicWebView(url: url)
                        .id(reloadToken)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "link.badge.plus")
                            .font(.largeTitle)
                        Text("收听地址无效，请检查设置里的服务地址")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("实时收听")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        Button { reloadToken += 1 } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        if let url = listenURL {
                            Link(destination: url) {
                                Image(systemName: "safari")
                            }
                        }
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - API client

struct ApiResponse: Decodable {
    let ok: Bool?
    let error: String?
    let out: String?
    let err: String?
    let path: String?
    let text: String?
    let running: Bool?
    let mic: Bool?
    let sms_forward: Bool?
    let time: String?
    let battery: Battery?
    let wifi: Wifi?

    struct Battery: Decodable {
        let status: String?
        let percentage: Int?
        let plugged: String?
    }
    struct Wifi: Decodable {
        let ip: String?
        let ssid: String?
    }
}

private struct RequestResult {
    var response: ApiResponse?
    var error: String?
}

// One row in the recent-SMS / notification list sheet.
struct ListEntry: Identifiable {
    let id = UUID()
    let sender: String
    let when: String
    let body: String
}

@MainActor
class Api: ObservableObject {
    @Published var server: String {
        didSet { UserDefaults.standard.set(server, forKey: "server") }
    }
    @Published var token: String {
        didSet { UserDefaults.standard.set(token, forKey: "token") }
    }
    @Published var message: String = "就绪"
    @Published var busy = false
    @Published var status: ApiResponse?
    @Published var listContent: String = ""
    @Published var listItems: [ListEntry] = []

    // HTTPS build: the DDNS domain has AAAA records only, so DNS resolution
    // always yields IPv6 and every request travels over IPv6. TLS with a
    // publicly-trusted Let's Encrypt certificate means ATS allows the
    // connection even if a signing tool strips ATS keys from Info.plist.
    static let defaultServer = "https://phone.69622558.xyz:50123"
    static let defaultToken = "29dbe8d7ae3714112116d300e4dec268444c42c8ef69d823"
    // Control/audio ports moved off the well-known 8081/8080 to random high
    // ports. Existing installs persisted the old address, so force one migration.
    private static let portMigrationKey = "migratedToRandomPorts_v1"

    // One-time migration for the pure-IPv6 build: older installs persisted the
    // IPv4 LAN address (192.168.1.165) and, since overwrite installs keep
    // UserDefaults, would otherwise keep using IPv4. Force the AAAA-only domain
    // once, so this version never connects over IPv4 regardless of stale data.
    private static let ipv6MigrationKey = "migratedToIPv6Only_v1"
    // One-time migration for the HTTPS build: the pure-IPv6 build persisted the
    // http:// domain. Upgrade any saved http:// address to https:// so ATS no
    // longer blocks it. Preserves a customised token.
    private static let httpsMigrationKey = "migratedToHTTPS_v1"

    init() {
        let defaults = UserDefaults.standard
        var savedServer = defaults.string(forKey: "server") ?? ""
        let savedToken = defaults.string(forKey: "token") ?? ""
        if !defaults.bool(forKey: Api.ipv6MigrationKey) {
            defaults.set(Api.defaultServer, forKey: "server")
            defaults.set(true, forKey: Api.ipv6MigrationKey)
            savedServer = Api.defaultServer
        }
        if !defaults.bool(forKey: Api.httpsMigrationKey) {
            defaults.set(Api.defaultServer, forKey: "server")
            defaults.set(true, forKey: Api.httpsMigrationKey)
            savedServer = Api.defaultServer
        }
        if savedServer.lowercased().hasPrefix("http://") {
            savedServer = Api.defaultServer
            defaults.set(savedServer, forKey: "server")
        }
        if !defaults.bool(forKey: Api.portMigrationKey) {
            defaults.set(Api.defaultServer, forKey: "server")
            defaults.set(true, forKey: Api.portMigrationKey)
            savedServer = Api.defaultServer
        }
        self.server = savedServer.isEmpty ? Api.defaultServer : savedServer
        self.token = savedToken.isEmpty ? Api.defaultToken : savedToken
    }

    func resetToDefaults() {
        UserDefaults.standard.removeObject(forKey: "server")
        UserDefaults.standard.removeObject(forKey: "token")
        server = Api.defaultServer
        token = Api.defaultToken
        message = "已恢复默认地址和密钥"
    }

    private static let candidates = [
        "https://phone.69622558.xyz:50123",
    ]

    // Wrap a bare IPv6 literal host in brackets; leave IPv4 / domain hosts alone.
    private func makeURL(_ path: String, base override: String? = nil) -> URL? {
        var base = (override ?? server).trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if let schemeRange = base.range(of: "://") {
            let scheme = String(base[..<schemeRange.lowerBound])
            let rest = String(base[schemeRange.upperBound...])
            let end = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
            let authority = String(rest[..<end])
            let suffix = String(rest[end...])
            var host = authority
            var port = ""
            if !authority.hasPrefix("[") {
                if let lastColon = authority.lastIndex(of: ":"),
                   authority[authority.index(after: lastColon)...].allSatisfy({ $0.isNumber }),
                   !authority[authority.index(after: lastColon)...].isEmpty {
                    host = String(authority[..<lastColon])
                    port = String(authority[lastColon...])
                }
            }
            let hostColons = host.filter { $0 == ":" }.count
            if !authority.hasPrefix("[") && hostColons > 1 {
                base = "\(scheme)://[\(host)]\(port)\(suffix)"
            } else {
                base = "\(scheme)://\(authority)\(suffix)"
            }
        }
        return URL(string: base + path)
    }

    // Derive the microphone service URL from the control address by replacing
    // its port with the audio port (50124). Works for domains, IPv4 and IPv6
    // literals, so a customised server address still opens the right link.
    fileprivate func audioBase() -> String {
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let schemeRange = base.range(of: "://") else { return base }
        let scheme = String(base[..<schemeRange.lowerBound])
        let rest = String(base[schemeRange.upperBound...])
        let end = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        var authority = String(rest[..<end])
        let suffix = String(rest[end...])
        if authority.hasPrefix("[") {
            if let close = authority.firstIndex(of: "]") {
                let after = authority[authority.index(after: close)...]
                if after.hasPrefix(":") { authority = String(authority[...close]) }
            }
        } else if let lastColon = authority.lastIndex(of: ":"),
                  authority[authority.index(after: lastColon)...].allSatisfy({ $0.isNumber }),
                  !authority[authority.index(after: lastColon)...].isEmpty {
            authority = String(authority[..<lastColon])
        }
        return "\(scheme)://\(authority):50124\(suffix)"
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         base: String? = nil, quiet: Bool = false) async -> RequestResult {
        guard let url = makeURL(path, base: base) else {
            if !quiet { message = "地址无效" }
            return RequestResult(error: "地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(token, forHTTPHeaderField: "X-Token")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 12
        if let body = body {
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 {
                if !quiet { message = "鉴权失败：检查 Token" }
                return RequestResult(error: "鉴权失败(401)")
            }
            if code == 404 {
                return RequestResult(error: "地址错误(404)")
            }
            let decoded = try? JSONDecoder().decode(ApiResponse.self, from: data)
            if decoded == nil {
                return RequestResult(error: "响应解析失败(code \(code))")
            }
            return RequestResult(response: decoded)
        } catch {
            let msg = "连接失败：\(error.localizedDescription)"
            if !quiet { message = msg }
            return RequestResult(error: msg)
        }
    }

    func call(_ path: String, method: String = "GET", body: [String: Any]? = nil, label: String) async {
        busy = true
        defer { busy = false }
        let r = await request(path, method: method, body: body)
        if let e = r.error {
            message = "\(label)失败：\(e)"
        } else {
            message = "\(label)完成"
            if let out = r.response?.out, !out.isEmpty { message += " · \(out)" }
            if let p = r.response?.path, !p.isEmpty { message += " · 已保存" }
        }
    }

    func refresh() async {
        busy = true
        defer { busy = false }
        var tried: [String] = []
        var seen = Set<String>()
        func enqueue(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !seen.contains(t) { seen.insert(t); tried.append(t) }
        }
        enqueue(server)
        for c in Api.candidates { enqueue(c) }

        var lastError = "未知错误"
        for base in tried {
            let r = await request("/status", base: base, quiet: true)
            if let s = r.response {
                status = s
                if base != server {
                    server = base
                    message = "状态已更新 · 已切换可用地址"
                } else {
                    message = "状态已更新"
                }
                return
            }
            lastError = r.error ?? lastError
        }
        status = nil
        message = "获取状态失败：\(lastError)"
    }

    func mic(_ path: String, label: String) async {
        busy = true
        defer { busy = false }
        let r = await request(path, method: "POST")
        if let e = r.error {
            message = "\(label)失败：\(e)"
        } else {
            let running = r.response?.running ?? false
            message = "\(label)完成 · \(running ? "运行中" : "已停止")"
        }
        let sr = await request("/status", quiet: true)
        if let s = sr.response { status = s }
    }

    func smsForward(_ path: String, label: String) async {
        busy = true
        defer { busy = false }
        let r = await request(path, method: "POST")
        if let e = r.error {
            message = "\(label)失败：\(e)"
        } else {
            let running = r.response?.running ?? false
            message = "\(label)完成 · \(running ? "运行中" : "已停止")"
        }
        let sr = await request("/status", quiet: true)
        if let s = sr.response { status = s }
    }

    func fetchList(_ path: String, label: String) async {
        busy = true
        defer { busy = false }
        guard let url = makeURL(path) else { message = "地址无效"; return }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(token, forHTTPHeaderField: "X-Token")
        req.timeoutInterval = 15
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let obj = try JSONSerialization.jsonObject(with: data)
            if let arr = obj as? [[String: Any]] {
                var items: [ListEntry] = []
                for item in arr {
                    let sender = (item["number"] as? String) ?? (item["address"] as? String)
                        ?? (item["sender"] as? String) ?? (item["title"] as? String)
                        ?? (item["packageName"] as? String) ?? "-"
                    let body = (item["body"] as? String) ?? (item["content"] as? String) ?? ""
                    var when = item["received"] as? String
                        ?? item["when"] as? String
                        ?? item["date"] as? String
                        ?? item["time"] as? String
                        ?? ""
                    if when.hasPrefix("1970-01-01") { when = "" }
                    items.append(ListEntry(sender: sender, when: when, body: body))
                }
                listItems = items
                message = "\(label)已读取 · \(items.count) 条"
            } else {
                listItems = []
                listContent = String(data: data, encoding: .utf8) ?? "无法解析"
                message = "\(label)已读取"
            }
        } catch {
            message = "\(label)失败：\(error.localizedDescription)"
            listContent = message
        }
    }
}

// MARK: - Reusable UI components

private struct ListSheet: View {
    let title: String
    let items: [ListEntry]
    let raw: String
    let onClose: () -> Void

    var body: some View {
        NavigationView {
            Group {
                if items.isEmpty {
                    ScrollView {
                        Text(raw.isEmpty ? "（空）" : raw)
                            .font(.system(.body, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(items) { entry in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Label(entry.sender, systemImage: "phone.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        if !entry.when.isEmpty {
                                            Text(entry.when)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Text(entry.body)
                                        .font(.body)
                                        .foregroundColor(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("\(title) · \(items.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { onClose() }
                }
            }
        }
    }
}

private struct Card<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(tint, in: RoundedRectangle(cornerRadius: 9))
                Text(title)
                    .font(.headline)
                Spacer()
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct StatusPill: View {
    let title: String
    let value: String
    var active: Bool? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let active = active {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(active ? .green : .secondary)
            }
            Text(title).foregroundColor(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
                .lineLimit(1)
        }
        .font(.subheadline)
    }
}

private struct ActionButton: View {
    let title: String
    let icon: String
    var tint: Color = .accentColor
    var filled: Bool = true
    var expand: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: expand ? CGFloat.infinity : nil)
            .foregroundColor(filled ? .white : tint)
            .background {
                if filled {
                    RoundedRectangle(cornerRadius: 11).fill(tint)
                } else {
                    RoundedRectangle(cornerRadius: 11).fill(Color.clear)
                }
            }
            .overlay {
                if !filled {
                    RoundedRectangle(cornerRadius: 11)
                        .stroke(tint.opacity(0.55), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct FieldRow: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(.secondary)
                .frame(width: 20)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .keyboardType(keyboard)
        }
    }
}

// Compact message banner shown at the top of every tab so action feedback is
// visible no matter which page the user is on.
private struct MessageBanner: View {
    let message: String
    let busy: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: busy ? "arrow.triangle.2.circlepath" : "info.circle.fill")
                .foregroundColor(.accentColor)
            Text(message)
                .font(.subheadline)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct RefreshButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise.circle.fill")
        }
    }
}

// MARK: - Root view

struct ContentView: View {
    @StateObject private var api = Api()
    @State private var smsNumber = ""
    @State private var smsText = ""
    @State private var ttsText = ""
    @State private var notifyTitle = "提醒"
    @State private var notifyContent = ""
    @State private var clipText = ""
    @State private var callNumber = ""
    @State private var showSms = false
    @State private var showNotif = false
    @State private var showMicWeb = false
    @State private var selection = 0

    private let micGreen = Color(red: 0.16, green: 0.72, blue: 0.44)
    private let stopRed = Color(red: 0.92, green: 0.32, blue: 0.34)
    private let opColumns = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    var body: some View {
        TabView(selection: $selection) {
            NavigationView { statusPage }
                .tabItem { Label("状态", systemImage: "iphone") }
                .tag(0)

            NavigationView { micPage }
                .tabItem { Label("监听", systemImage: "mic.circle") }
                .tag(1)

            NavigationView { smsPage }
                .tabItem { Label("短信", systemImage: "message.circle") }
                .tag(2)

            NavigationView { toolsPage }
                .tabItem { Label("工具", systemImage: "square.grid.2x2") }
                .tag(3)

            NavigationView { settingsPage }
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        }
        .sheet(isPresented: $showSms) {
            ListSheet(title: "最近短信", items: api.listItems, raw: api.listContent) { showSms = false }
        }
        .sheet(isPresented: $showNotif) {
            ListSheet(title: "通知列表", items: api.listItems, raw: api.listContent) { showNotif = false }
        }
        .fullScreenCover(isPresented: $showMicWeb) {
            MicBrowserView(api: api) { showMicWeb = false }
        }
        .overlay {
            if api.busy {
                ProgressView()
                    .padding(22)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .onAppear { Task { await api.refresh() } }
    }

    // MARK: - Pages

    @ViewBuilder private var statusPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroHeader
                MessageBanner(message: api.message, busy: api.busy)
                deviceStatusCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("状态")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                RefreshButton { Task { await api.refresh() } }
            }
        }
    }

    @ViewBuilder private var micPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                MessageBanner(message: api.message, busy: api.busy)
                micCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("音频监听")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                RefreshButton { Task { await api.refresh() } }
            }
        }
    }

    @ViewBuilder private var smsPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                MessageBanner(message: api.message, busy: api.busy)
                smsCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("短信")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                RefreshButton { Task { await api.refresh() } }
            }
        }
    }

    @ViewBuilder private var toolsPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                MessageBanner(message: api.message, busy: api.busy)
                voiceNotifyCard
                deviceOpsCard
                viewCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("工具")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                RefreshButton { Task { await api.refresh() } }
            }
        }
    }

    @ViewBuilder private var settingsPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                MessageBanner(message: api.message, busy: api.busy)
                connectionCard
                Text("手机遥控 · HTTPS / IPv6 · DDNS 域名远程访问")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                RefreshButton { Task { await api.refresh() } }
            }
        }
    }

    // MARK: - Cards

    private var heroHeader: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [Color.indigo, Color.purple, Color.blue],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.system(size: 30, weight: .semibold))
                        Text("手机遥控")
                            .font(.system(size: 27, weight: .bold))
                    }
                    Text("远程控制 · 环境监听")
                        .font(.subheadline)
                        .opacity(0.88)
                }
                Spacer()
                VStack(spacing: 4) {
                    Circle()
                        .fill(api.status == nil ? Color.white.opacity(0.45) : Color.green)
                        .frame(width: 13, height: 13)
                        .shadow(color: .white.opacity(0.5), radius: 3)
                    Text(api.status == nil ? "未连接" : "已连接")
                        .font(.caption2)
                }
            }
            .padding(20)
            .foregroundColor(.white)
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .purple.opacity(0.28), radius: 14, y: 6)
    }

    @ViewBuilder private var connectionCard: some View {
        Card(title: "连接设置", icon: "link.circle.fill", tint: .blue) {
            FieldRow(icon: "server.rack", placeholder: "服务地址",
                     text: $api.server, keyboard: .URL)
            FieldRow(icon: "key.fill", placeholder: "访问密钥", text: $api.token)
            HStack {
                ActionButton(title: "刷新状态", icon: "arrow.clockwise", tint: .blue) {
                    Task { await api.refresh() }
                }
                ActionButton(title: "恢复默认", icon: "arrow.counterclockwise", tint: .blue, filled: false) {
                    api.resetToDefaults()
                    Task { await api.refresh() }
                }
                Spacer()
            }
            Text("HTTPS 版：仅通过 DDNS 域名 phone.69622558.xyz 加密连接，需当前网络支持 IPv6")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var deviceStatusCard: some View {
        Card(title: "设备状态", icon: "iphone.circle.fill", tint: .purple) {
            if let s = api.status {
                StatusPill(title: "时间", value: s.time ?? "-")
                StatusPill(title: "电池",
                           value: "\(s.battery?.status ?? "-") \(s.battery?.percentage.map { "\($0)%" } ?? "")")
                StatusPill(title: "充电", value: s.battery?.plugged ?? "-")
                StatusPill(title: "WiFi", value: s.wifi?.ssid ?? "-")
                StatusPill(title: "本机 IP", value: s.wifi?.ip ?? "-")
                Divider()
                StatusPill(title: "麦克风监听",
                           value: s.mic == true ? "运行中" : "已停止", active: s.mic == true)
                StatusPill(title: "短信转发",
                           value: s.sms_forward == true ? "运行中" : "已停止",
                           active: s.sms_forward == true)
            } else {
                Text("点右上角刷新按钮查看设备信息")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private var micCard: some View {
        Card(title: "音频监听", icon: "mic.circle.fill", tint: .pink) {
            HStack(spacing: 10) {
                ActionButton(title: "开始监听", icon: "play.fill", tint: micGreen) {
                    Task { await api.mic("/mic/start", label: "开始监听") }
                }
                ActionButton(title: "停止监听", icon: "stop.fill", tint: stopRed) {
                    Task { await api.mic("/mic/stop", label: "停止监听") }
                }
                Spacer()
            }
            if let s = api.status {
                HStack {
                    Image(systemName: s.mic == true ? "waveform" : "waveform.slash")
                        .foregroundColor(s.mic == true ? micGreen : .secondary)
                    Text(s.mic == true ? "正在监听" : "已停止")
                        .foregroundColor(s.mic == true ? micGreen : .secondary)
                    Spacer()
                }
                .font(.subheadline.weight(.medium))
            }
            Button {
                showMicWeb = true
            } label: {
                HStack {
                    Image(systemName: "waveform.circle.fill")
                    Text("在 App 内实时收听")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                }
                .font(.subheadline.weight(.medium))
                .foregroundColor(.accentColor)
                .padding(.vertical, 4)
            }
            Text("内嵌播放器直接收听，不跳转 Safari；支持锁屏后台播放。点开始/停止后状态自动更新")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var smsCard: some View {
        Card(title: "短信", icon: "message.circle.fill", tint: .green) {
            FieldRow(icon: "phone.fill", placeholder: "接收号码",
                     text: $smsNumber, keyboard: .phonePad)
            FieldRow(icon: "text.bubble.fill", placeholder: "短信内容", text: $smsText)
            HStack(spacing: 10) {
                ActionButton(title: "发送短信", icon: "paperplane.fill", tint: .green) {
                    Task {
                        await api.call("/sms", method: "POST",
                                       body: ["number": smsNumber, "message": smsText], label: "短信")
                    }
                }
                ActionButton(title: "最近短信", icon: "list.bullet", tint: .green, filled: false) {
                    Task {
                        await api.fetchList("/sms/list?limit=20", label: "短信")
                        showSms = true
                    }
                }
                Spacer()
            }
            Divider()
            HStack {
                Image(systemName: api.status?.sms_forward == true ? "arrowshape.turn.up.right.fill" : "arrowshape.turn.up.right")
                    .foregroundColor(api.status?.sms_forward == true ? micGreen : .secondary)
                Text("短信转发")
                    .font(.subheadline.weight(.medium))
                Text(api.status?.sms_forward == true ? "运行中" : "已停止")
                    .font(.caption)
                    .foregroundColor(api.status?.sms_forward == true ? micGreen : .secondary)
                Spacer()
            }
            HStack(spacing: 10) {
                ActionButton(title: "开始转发", icon: "play.fill", tint: micGreen) {
                    Task { await api.smsForward("/smsforward/start", label: "开始转发") }
                }
                ActionButton(title: "停止转发", icon: "stop.fill", tint: stopRed) {
                    Task { await api.smsForward("/smsforward/stop", label: "停止转发") }
                }
                Spacer()
            }
            Text("转发到 Telegram；列表条目显示手机收到时间")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var voiceNotifyCard: some View {
        Card(title: "语音与提醒", icon: "bell.circle.fill", tint: .orange) {
            FieldRow(icon: "megaphone.fill", placeholder: "要播报的文字", text: $ttsText)
            ActionButton(title: "手机语音播报", icon: "speaker.wave.2.fill", tint: .orange) {
                Task { await api.call("/tts", method: "POST", body: ["text": ttsText], label: "播报") }
            }
            Divider()
            FieldRow(icon: "bell.fill", placeholder: "通知标题", text: $notifyTitle)
            FieldRow(icon: "doc.text.fill", placeholder: "通知内容", text: $notifyContent)
            ActionButton(title: "发通知到手机", icon: "bell.badge.fill", tint: .orange, filled: false) {
                Task {
                    await api.call("/notify", method: "POST",
                                   body: ["title": notifyTitle, "content": notifyContent], label: "通知")
                }
            }
        }
    }

    @ViewBuilder private var deviceOpsCard: some View {
        Card(title: "设备操作", icon: "hand.raised.circle.fill", tint: .teal) {
            LazyVGrid(columns: opColumns, spacing: 10) {
                ActionButton(title: "拍照", icon: "camera.fill", tint: .teal, filled: false, expand: true) {
                    Task { await api.call("/camera", method: "POST", label: "拍照") }
                }
                ActionButton(title: "手电开", icon: "flashlight.on.fill", tint: .yellow, filled: false, expand: true) {
                    Task { await api.call("/torch", method: "POST", body: ["state": "on"], label: "手电筒") }
                }
                ActionButton(title: "手电关", icon: "flashlight.off.fill", tint: .gray, filled: false, expand: true) {
                    Task { await api.call("/torch", method: "POST", body: ["state": "off"], label: "手电筒") }
                }
                ActionButton(title: "震动", icon: "iphone.radiowaves.left.and.right", tint: .teal, filled: false, expand: true) {
                    Task { await api.call("/vibrate", method: "POST", body: ["ms": 500], label: "震动") }
                }
                ActionButton(title: "写剪贴板", icon: "doc.on.clipboard.fill", tint: .teal, filled: false, expand: true) {
                    Task { await api.call("/clipboard", method: "POST", body: ["text": clipText], label: "剪贴板") }
                }
                ActionButton(title: "拨号", icon: "phone.fill", tint: .red, filled: false, expand: true) {
                    Task { await api.call("/call", method: "POST", body: ["number": callNumber], label: "拨号") }
                }
            }
            Divider()
            FieldRow(icon: "clipboard.fill", placeholder: "写入剪贴板的文字", text: $clipText)
            FieldRow(icon: "phone.arrow.up.right.fill", placeholder: "拨号号码",
                     text: $callNumber, keyboard: .phonePad)
        }
    }

    @ViewBuilder private var viewCard: some View {
        Card(title: "查看", icon: "eye.circle.fill", tint: .indigo) {
            ActionButton(title: "读取通知列表", icon: "bell.badge.fill", tint: .indigo, filled: false, expand: true) {
                Task {
                    await api.fetchList("/notifications", label: "通知")
                    showNotif = true
                }
            }
        }
    }
}
