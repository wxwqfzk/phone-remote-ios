import SwiftUI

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

    // Defaults: LAN IPv4 first (same WiFi, no IPv6/DDNS dependency), DDNS domain kept as fallback.
    static let defaultServer = "http://192.168.1.165:8081"
    static let defaultToken = "29dbe8d7ae3714112116d300e4dec268444c42c8ef69d823"

    init() {
        let savedServer = UserDefaults.standard.string(forKey: "server") ?? ""
        let savedToken = UserDefaults.standard.string(forKey: "token") ?? ""
        self.server = savedServer.isEmpty ? Api.defaultServer : savedServer
        self.token = savedToken.isEmpty ? Api.defaultToken : savedToken
    }

    // Wipe stale saved settings and restore known-good defaults.
    func resetToDefaults() {
        UserDefaults.standard.removeObject(forKey: "server")
        UserDefaults.standard.removeObject(forKey: "token")
        server = Api.defaultServer
        token = Api.defaultToken
        message = "已恢复默认地址和密钥"
    }

    // Build a URL, tolerating raw IPv6 literals (wrap in brackets if needed).
    private func makeURL(_ path: String) -> URL? {
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.contains(":") && !base.contains("[") && !base.hasPrefix("http://[") && !base.hasPrefix("https://[") {
            // Likely a bare IPv6 literal host; wrap the host part in brackets.
            if let schemeRange = base.range(of: "://") {
                let scheme = String(base[..<schemeRange.lowerBound])
                var hostPort = String(base[schemeRange.upperBound...])
                if let firstColon = hostPort.range(of: ":") {
                    let host = String(hostPort[..<firstColon.lowerBound])
                    let port = String(hostPort[firstColon.upperBound...])
                    hostPort = "[\(host)]\(port)"
                } else {
                    hostPort = "[\(hostPort)]"
                }
                base = "\(scheme)://\(hostPort)"
            }
        }
        if !base.hasSuffix("/") { /* keep as-is; paths start with / */ }
        return URL(string: base + path)
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async -> ApiResponse? {
        guard let url = makeURL(path) else {
            message = "地址无效"
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(token, forHTTPHeaderField: "X-Token")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        if let body = body {
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 {
                message = "鉴权失败：检查 Token"
                return nil
            }
            let decoded = try? JSONDecoder().decode(ApiResponse.self, from: data)
            return decoded
        } catch {
            message = "连接失败：\(error.localizedDescription)"
            return nil
        }
    }

    func call(_ path: String, method: String = "GET", body: [String: Any]? = nil, label: String) async {
        busy = true
        defer { busy = false }
        let r = await request(path, method: method, body: body)
        if let e = r?.error {
            message = "\(label)失败：\(e)"
        } else {
            message = "\(label)完成"
            if let out = r?.out, !out.isEmpty { message += " · \(out)" }
            if let p = r?.path, !p.isEmpty { message += " · 已保存" }
        }
    }

    func refresh() async {
        busy = true
        defer { busy = false }
        status = await request("/status")
        message = status == nil ? "获取状态失败" : "状态已更新"
    }

    // Start/stop the mic server, then silently refresh status so the
    // "麦克风监听" row immediately flips between 运行中 / 已停止.
    func mic(_ path: String, label: String) async {
        busy = true
        defer { busy = false }
        let r = await request(path, method: "POST")
        if let e = r?.error {
            message = "\(label)失败：\(e)"
        } else {
            let running = r?.running ?? false
            message = "\(label)完成 · \(running ? "运行中" : "已停止")"
        }
        if let s = await request("/status") { status = s }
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
                var lines: [String] = []
                for item in arr {
                    let sender = item["number"] as? String ?? item["sender"] ?? "-"
                    let body = item["body"] as? String ?? item["content"] ?? item["title"] ?? ""
                    let date = item["date"] as? String ?? ""
                    lines.append("\(sender)  \(date)\n\(body)")
                }
                listContent = lines.isEmpty ? "（空）" : lines.joined(separator: "\n\n")
            } else {
                listContent = String(data: data, encoding: .utf8) ?? "无法解析"
            }
            message = "\(label)已读取"
        } catch {
            message = "\(label)失败：\(error.localizedDescription)"
            listContent = message
        }
    }
}

// MARK: - Reusable UI components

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

    private let micGreen = Color(red: 0.16, green: 0.72, blue: 0.44)
    private let stopRed = Color(red: 0.92, green: 0.32, blue: 0.34)

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {

                    // Hero header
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
                    .frame(height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .shadow(color: .purple.opacity(0.28), radius: 14, y: 6)

                    // Message banner
                    HStack(spacing: 9) {
                        Image(systemName: api.busy ? "arrow.triangle.2.circlepath" : "info.circle.fill")
                            .foregroundColor(.accentColor)
                        Text(api.message)
                            .font(.subheadline)
                        Spacer()
                    }
                    .padding(12)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 13))

                    // Connection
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
                        Text("默认走局域网 192.168.1.165；外出可把地址改为 http://phone.69622558.xyz:8081")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // Device status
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
                            Text("点“刷新状态”查看设备信息")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    }

                    // Audio monitoring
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
                        let micBase = api.server.replacingOccurrences(of: ":8081", with: ":8080")
                        let encodedToken = api.token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? api.token
                        if let url = URL(string: micBase + "/" + encodedToken + "/") {
                            Link(destination: url) {
                                HStack {
                                    Image(systemName: "safari.fill")
                                    Text("在 Safari 打开实时收听页")
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption)
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.accentColor)
                                .padding(.vertical, 4)
                            }
                        }
                        Text("收听链接含访问密钥，请勿外传。点开始/停止后状态自动更新")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // SMS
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
                    }

                    // Voice & notifications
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

                    // Device operations
                    Card(title: "设备操作", icon: "hand.raised.circle.fill", tint: .teal) {
                        HStack(spacing: 8) {
                            ActionButton(title: "拍照", icon: "camera.fill", tint: .teal, filled: false) {
                                Task { await api.call("/camera", method: "POST", label: "拍照") }
                            }
                            ActionButton(title: "手电开", icon: "flashlight.on.fill", tint: .yellow, filled: false) {
                                Task { await api.call("/torch", method: "POST", body: ["state": "on"], label: "手电筒") }
                            }
                            ActionButton(title: "手电关", icon: "flashlight.off.fill", tint: .gray, filled: false) {
                                Task { await api.call("/torch", method: "POST", body: ["state": "off"], label: "手电筒") }
                            }
                        }
                        ActionButton(title: "震动 500ms", icon: "iphone.radiowaves.left.and.right", tint: .teal, filled: false) {
                            Task { await api.call("/vibrate", method: "POST", body: ["ms": 500], label: "震动") }
                        }
                        Divider()
                        FieldRow(icon: "clipboard.fill", placeholder: "写入剪贴板的文字", text: $clipText)
                        ActionButton(title: "写入剪贴板", icon: "doc.on.clipboard.fill", tint: .teal, filled: false) {
                            Task { await api.call("/clipboard", method: "POST", body: ["text": clipText], label: "剪贴板") }
                        }
                        FieldRow(icon: "phone.arrow.up.right.fill", placeholder: "拨号号码",
                                 text: $callNumber, keyboard: .phonePad)
                        ActionButton(title: "拨打电话", icon: "phone.fill", tint: .red, filled: false) {
                            Task { await api.call("/call", method: "POST", body: ["number": callNumber], label: "拨号") }
                        }
                    }

                    // View
                    Card(title: "查看", icon: "eye.circle.fill", tint: .indigo) {
                        ActionButton(title: "读取通知列表", icon: "bell.badge.fill", tint: .indigo, filled: false) {
                            Task {
                                await api.fetchList("/notifications", label: "通知")
                                showNotif = true
                            }
                        }
                    }

                    Text("手机遥控 · 通过 DDNS 域名远程访问")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.bottom, 8)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("手机遥控")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await api.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                    }
                }
            }
            .overlay {
                if api.busy {
                    ProgressView()
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .sheet(isPresented: $showSms) {
            NavigationView {
                Text(api.listContent)
                    .font(.system(.body, design: .monospaced))
                    .padding()
                    .navigationTitle("最近短信")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("关闭") { showSms = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showNotif) {
            NavigationView {
                Text(api.listContent)
                    .font(.system(.body, design: .monospaced))
                    .padding()
                    .navigationTitle("通知列表")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("关闭") { showNotif = false }
                        }
                    }
            }
        }
        .onAppear { Task { await api.refresh() } }
    }
}
