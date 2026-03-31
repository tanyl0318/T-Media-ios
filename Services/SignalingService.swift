//
//  SignalingService.swift
//  Star
//
//  Created by Mr.tan on 2025/11/26.
//

import Foundation

// MARK: - 信令服务代理协议
protocol SignalingServiceDelegate: AnyObject {
    /// WebSocket 连接成功（此时可以开始初始化房间）
    func signalingDidConnect()
    /// WebSocket 断开连接
    func signalingDidDisconnect(error: Error?)
    /// 收到服务器的通知 (Notification)，如 newPeer (有人加入)
    func signalingDidReceiveNotification(method: String, data: [String: Any])
    /// 收到服务器的请求 (Request)，如 newConsumer (有流需要接收)
    /// 必须调用 accept 或 reject 来响应服务器
    func signalingDidReceiveRequest(id: Int, method: String, data: [String: Any], accept: @escaping ([String: Any]) -> Void, reject: @escaping (String) -> Void)
}

/// 信令服务类：负责处理 WebSocket 连接和 Protoo 协议消息
class SignalingService {
    
    weak var delegate: SignalingServiceDelegate?
    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    
    // 请求 ID 计数器 (Protoo 协议要求每次请求有唯一 ID)
    private var requestId = 0
    // 存储发出的请求回调: [RequestId: (成功回调, 失败回调)]
    private var pendingRequests: [Int: (([String: Any]) -> Void, (Error) -> Void)] = [:]
    // 线程锁，保证 requestId 和 pendingRequests 的线程安全
    private let lock = NSLock()
    
    // [修复] 防止重复触发连接成功回调的标记
    private var hasConnected = false
    
    // MARK: - 连接管理
    
    /// 连接到指定 URL
    func connect(url: URL) {
        // 1. 重置状态
        hasConnected = false
        disconnect() // 先断开旧连接
        
        urlSession = URLSession(configuration: .default)
        
        // 2. 构造 Request，必须添加 Protoo 协议头
        var request = URLRequest(url: url)
        request.addValue("protoo", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        
        // 3. 创建 WebSocket 任务
        webSocketTask = urlSession?.webSocketTask(with: request)
        webSocketTask?.resume()
        
        print("🔌 Signaling: 正在连接 \(url.absoluteString)")
        
        // 4. 发送 Ping 帧来确认连接真的建立了 (iOS 的 WS 连接建立时没有独立的 Delegate 方法)
        webSocketTask?.sendPing { [weak self] error in
            guard let self = self else { return }
            
            if let error = error {
                print("❌ Ping 失败，连接可能未建立: \(error)")
                self.delegate?.signalingDidDisconnect(error: error)
            } else {
                print("✅ WebSocket 连接确认建立 (Ping 成功)")
                
                // [修复] 确保只回调一次 signalingDidConnect
                DispatchQueue.main.async {
                    if !self.hasConnected {
                        self.hasConnected = true
                        self.delegate?.signalingDidConnect()
                    }
                }
                
                // 5. 开始监听消息
                self.listen()
            }
        }
    }
    
    /// 断开连接
    func disconnect() {
        hasConnected = false
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
    }
    
    // MARK: - Protoo 协议方法
    
    /// 发送请求 (Request)
    /// - Parameters:
    ///   - method: 请求方法名 (如 join, createWebRtcTransport)
    ///   - data: 请求参数
    ///   - completion: 结果回调
    func request(method: String, data: [String: Any] = [:], completion: @escaping (Result<[String: Any], Error>) -> Void) {
        lock.lock()
        requestId += 1
        let currentId = requestId
        lock.unlock()
        
        // 构造 Protoo 请求体
        let payload: [String: Any] = [
            "request": true,
            "id": currentId,
            "method": method,
            "data": data
        ]
        
        // 保存回调，等待 Response
        lock.lock()
        pendingRequests[currentId] = ({ responseData in
            completion(.success(responseData))
        }, { error in
            completion(.failure(error))
        })
        lock.unlock()
        
        // 发送 JSON 字符串
        sendDict(payload)
    }
    
    /// 接受服务器请求 (Response OK)
    func accept(id: Int, data: [String: Any] = [:]) {
        let payload: [String: Any] = ["response": true, "id": id, "ok": true, "data": data]
        sendDict(payload)
    }
    
    /// 拒绝服务器请求 (Response Error)
    func reject(id: Int, errorReason: String) {
        let payload: [String: Any] = ["response": true, "id": id, "ok": false, "errorReason": errorReason]
        sendDict(payload)
    }
    
    // MARK: - 底层网络
    
    private func sendDict(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else { return }
        
        let message = URLSessionWebSocketTask.Message.string(str)
        webSocketTask?.send(message) { error in
            if let error = error {
                print("❌ 发送消息失败: \(error)")
            }
        }
    }
    
    private func listen() {
        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                self.handleMessage(message)
                self.listen() // 继续循环监听下一条消息
            case .failure(let error):
                print("❌ WebSocket 断开: \(error)")
                self.delegate?.signalingDidDisconnect(error: error)
            }
        }
    }
    
    private func handleMessage(_ message: URLSessionWebSocketTask.Message) {
        guard case .string(let text) = message,
              let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        
        DispatchQueue.main.async {
            // 1. 处理 Response (我发给服务器请求的回复)
            if let isResponse = json["response"] as? Bool, isResponse, let id = json["id"] as? Int {
                self.lock.lock()
                let handler = self.pendingRequests.removeValue(forKey: id)
                self.lock.unlock()
                
                if let handler = handler {
                    if let ok = json["ok"] as? Bool, ok {
                        handler.0(json["data"] as? [String: Any] ?? [:]) // 成功回调
                    } else {
                        let reason = json["errorReason"] as? String ?? "Unknown Error"
                        handler.1(NSError(domain: "Signaling", code: -1, userInfo: [NSLocalizedDescriptionKey: reason])) // 失败回调
                    }
                }
                return
            }
            
            // 2. 处理 Request (服务器发给我的请求，如 newConsumer)
            if let isRequest = json["request"] as? Bool, isRequest,
               let id = json["id"] as? Int,
               let method = json["method"] as? String {
                
                let reqData = json["data"] as? [String: Any] ?? [:]
                self.delegate?.signalingDidReceiveRequest(id: id, method: method, data: reqData, accept: { [weak self] acceptData in
                    self?.accept(id: id, data: acceptData)
                }, reject: { [weak self] reason in
                    self?.reject(id: id, errorReason: reason)
                })
                return
            }
            
            // 3. 处理 Notification (服务器发给我的通知，无需回复)
            if let isNotification = json["notification"] as? Bool, isNotification,
               let method = json["method"] as? String {
                let notifData = json["data"] as? [String: Any] ?? [:]
                self.delegate?.signalingDidReceiveNotification(method: method, data: notifData)
            }
        }
    }
}
