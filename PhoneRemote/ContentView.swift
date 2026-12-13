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

    init() {
        self.server = UserDefaults.standard.string(forKey: "server") ?? "http://phone.69622558.xyz:8081"
        self.token = UserDefaults.standard.string(forKey: "token") ?? "29dbe8d7ae3714112116d300e4dec268444c42c8ef69d823"
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async -> ApiResponse? {
        guard let url = URL(string: server + path) else {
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
        // Refresh device status (keeps the operation result message intact).
        if let s = await request("/status") {
            status = s
        }
    }

    func fetchList(_ path: String, label: String) async {
        busy = true
        defer { busy = false }
        guard let url = URL(string: server + path) else { message = "地址无效"; return }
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
    @State private var smsList: String = ""
    @State private var notifList: String = ""

    var body: some View {
        NavigationView {
            List {
                Section("连接") {
                    TextField("服务地址", text: $api.server)
                        .textFieldStyle(.roundedBorder)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .keyboardType(.URL)
                    TextField("Token", text: $api.token)
                        .textFieldStyle(.roundedBorder)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    HStack {
                        Button("刷新状态") { Task { await api.refresh() } }
                        Spacer()
                        Text(api.message).font(.caption).foregroundColor(.secondary)
                    }
                }

                Section("设备状态") {
                    if let s = api.status {
                        StatusRow(title: "时间", value: s.time ?? "-")
                        StatusRow(title: "电池", value: "\(s.battery?.status ?? "-") \(s.battery?.percentage.map { "\($0)%" } ?? "")")
                        StatusRow(title: "充电", value: s.battery?.plugged ?? "-")
                        StatusRow(title: "WiFi", value: s.wifi?.ssid ?? "-")
                        StatusRow(title: "本机 IP", value: s.wifi?.ip ?? "-")
                        StatusRow(title: "麦克风监听", value: s.mic == true ? "运行中" : "已停止")
                        StatusRow(title: "短信转发", value: s.sms_forward == true ? "运行中" : "已停止")
                    } else {
                        Text("点“刷新状态”查看").foregroundColor(.secondary)
                    }
                }

                Section("音频监听") {
                    HStack(spacing: 12) {
                        Button("开始监听") { Task { await api.mic("/mic/start", label: "开始监听") } }
                        Button("停止监听") { Task { await api.mic("/mic/stop", label: "停止监听") } }
                    }
                    if let s = api.status {
                        StatusRow(title: "监听状态", value: s.mic == true ? "● 运行中" : "○ 已停止")
                    }
                    let micBase = api.server.replacingOccurrences(of: ":8081", with: ":8080")
                    // The audio service requires the secret as a path prefix.
                    let encodedToken = api.token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? api.token
                    if let url = URL(string: micBase + "/" + encodedToken + "/") {
                        Link("在 Safari 打开实时收听页", destination: url)
                    }
                    Text("收听链接含访问密钥，请勿外传。点开始/停止后状态自动更新").font(.caption).foregroundColor(.secondary)
                }

                Section("短信") {
                    TextField("接收号码", text: $smsNumber)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.phonePad)
                    TextField("短信内容", text: $smsText)
                        .textFieldStyle(.roundedBorder)
                    Button("发送短信") {
                        Task {
                            await api.call("/sms", method: "POST",
                                           body: ["number": smsNumber, "message": smsText], label: "短信")
                        }
                    }
                    Button("查看最近短信") {
                        Task {
                            await api.fetchList("/sms/list?limit=20", label: "短信")
                            showSms = true
                        }
                    }
                }

                Section("语音与提醒") {
                    TextField("要播报的文字", text: $ttsText)
                        .textFieldStyle(.roundedBorder)
                    Button("手机语音播报") {
                        Task { await api.call("/tts", method: "POST", body: ["text": ttsText], label: "播报") }
                    }
                    TextField("通知标题", text: $notifyTitle)
                        .textFieldStyle(.roundedBorder)
                    TextField("通知内容", text: $notifyContent)
                        .textFieldStyle(.roundedBorder)
                    Button("发通知到手机") {
                        Task {
                            await api.call("/notify", method: "POST",
                                           body: ["title": notifyTitle, "content": notifyContent], label: "通知")
                        }
                    }
                }

                Section("设备操作") {
                    HStack(spacing: 12) {
                        Button("拍照") { Task { await api.call("/camera", method: "POST", label: "拍照") } }
                        Button("手电筒开") { Task { await api.call("/torch", method: "POST", body: ["state": "on"], label: "手电筒") } }
                        Button("手电筒关") { Task { await api.call("/torch", method: "POST", body: ["state": "off"], label: "手电筒") } }
                    }
                    Button("震动 500ms") { Task { await api.call("/vibrate", method: "POST", body: ["ms": 500], label: "震动") } }
                    TextField("写入剪贴板的文字", text: $clipText)
                        .textFieldStyle(.roundedBorder)
                    Button("写入剪贴板") { Task { await api.call("/clipboard", method: "POST", body: ["text": clipText], label: "剪贴板") } }
                    TextField("拨号号码", text: $callNumber)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.phonePad)
                    Button("拨打电话") { Task { await api.call("/call", method: "POST", body: ["number": callNumber], label: "拨号") } }
                }

                Section("查看") {
                    Button("读取通知列表") {
                        Task {
                            await api.fetchList("/notifications", label: "通知")
                            showNotif = true
                        }
                    }
                }
            }
            .navigationTitle("手机遥控")
            .navigationBarItems(trailing:
                Button("刷新") { Task { await api.refresh() } }
            )
            .overlay {
                if api.busy {
                    ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .sheet(isPresented: $showSms) {
            NavigationView {
                Text(api.listContent).font(.system(.body, design: .monospaced))
                    .navigationTitle("最近短信")
                    .navigationBarItems(trailing: Button("关闭") { showSms = false })
            }
        }
        .sheet(isPresented: $showNotif) {
            NavigationView {
                Text(api.listContent).font(.system(.body, design: .monospaced))
                    .navigationTitle("通知列表")
                    .navigationBarItems(trailing: Button("关闭") { showNotif = false })
            }
        }
        .onAppear { Task { await api.refresh() } }
    }
}

struct StatusRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack {
            Text(title).foregroundColor(.secondary)
            Spacer()
            Text(value)
        }
    }
}
