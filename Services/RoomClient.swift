//
//  RoomClient.swift
//  Star
//
//  Created by Mr.tan on 2025/11/26.
//

import Foundation
import Mediasoup
import WebRTC
import AVFoundation // 必须引入

// MARK: - 代理协议
protocol RoomClientDelegate: AnyObject {
    /// 本地采集成功，准备好展示本地画面
    func didAddLocalVideo(track: RTCVideoTrack)
    /// 收到远端用户的视频流
    func didAddRemoteVideo(track: RTCVideoTrack, producerId: String)
    /// 远端用户停止推流
    func didRemoveRemoteVideo(producerId: String)
}

final class RoomClient: NSObject {
    
    // MARK: - 基础属性
    weak var delegate: RoomClientDelegate?
    
    private let signaling: SignalingService
    private let device: Device
    private let pcFactory: RTCPeerConnectionFactory
    
    // WebRTC 传输通道
    private var sendTransport: SendTransport? // 发送通道 (推流)
    private var recvTransport: ReceiveTransport? // 接收通道 (拉流)
    
    // 媒体对象字典
    private var producers: [String: Producer] = [:] // 本地推流对象
    private var consumers: [String: Consumer] = [:] // 远端接收对象
    
    // [重要] 摄像头采集器必须被强引用，否则是一个局部变量，函数结束后会被释放导致黑屏
    private var localCapturer: RTCCameraVideoCapturer?
    
    // 房间信息
    private var roomId: String = ""
    private var userId: String = ""
    
    // 防止重复初始化的标记
    private var isInitializing = false
    
    // MARK: - 初始化
    init(signaling: SignalingService) {
        self.signaling = signaling
        self.device = Device()
        
        // 1. 初始化 WebRTC SSL 环境
        RTCInitializeSSL()
        
        // 2. 创建 WebRTC 工厂
        let options = RTCPeerConnectionFactoryOptions()
        self.pcFactory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        
        super.init()
        // 设置信令代理
        self.signaling.delegate = self
        print("✨ RoomClient 初始化完成")
    }
    
    deinit {
        print("💀 RoomClient 销毁")
        close()
    }
    
    // MARK: - 公共方法
    
    func connect(url: String, roomId: String, userId: String) {
        self.roomId = roomId
        self.userId = userId
        
        guard let urlObj = URL(string: url) else { return }
        print("🚀 [Step 0] 开始连接信令服务器: \(url)")
        signaling.connect(url: urlObj)
    }
    
    func close() {
        signaling.disconnect()
        sendTransport?.close()
        recvTransport?.close()
        localCapturer?.stopCapture()
        localCapturer = nil
        producers.removeAll()
        consumers.removeAll()
        isInitializing = false
    }
    
    // MARK: - Mediasoup 初始化流程
    
    private func initRoom() {
        if isInitializing { return }
        isInitializing = true
        
        print("🚀 [Step 1] 获取服务器 Router 能力...")
        signaling.request(method: "getRouterRtpCapabilities") { [weak self] result in
            switch result {
            case .success(let data):
                self?.loadDevice(routerRtpCapabilities: data)
            case .failure(let error):
                print("❌ 获取 Router Capabilities 失败: \(error)")
            }
        }
    }
    
    private func loadDevice(routerRtpCapabilities: [String: Any]) {
        do {
            let capsData = try JSONSerialization.data(withJSONObject: routerRtpCapabilities)
            guard let capsStr = String(data: capsData, encoding: .utf8) else { return }
            
            if !device.isLoaded() {
                try device.load(with: capsStr)
                print("✅ [Step 2] Device 加载成功")
            }
            createTransports()
        } catch {
            print("❌ Device 加载失败: \(error)")
        }
    }
    
    private func createTransports() {
        print("🚀 [Step 3] 创建发送通道 (SendTransport)...")
        let sendParams: [String: Any] = ["forceTcp": false, "producing": true, "consuming": false, "sctpCapabilities": ""]
        
        signaling.request(method: "createWebRtcTransport", data: sendParams) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let data):
                self.handleCreateSendTransport(data: data)
                self.createRecvTransport()
            case .failure(let error):
                print("❌ 创建 SendTransport 失败: \(error)")
            }
        }
    }
    
    private func createRecvTransport() {
        print("🚀 [Step 4] 创建接收通道 (RecvTransport)...")
        let recvParams: [String: Any] = ["forceTcp": false, "producing": false, "consuming": true]
        
        signaling.request(method: "createWebRtcTransport", data: recvParams) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let data):
                self.handleCreateRecvTransport(data: data)
                self.join()
            case .failure(let error):
                print("❌ 创建 RecvTransport 失败: \(error)")
            }
        }
    }
    
    private func handleCreateSendTransport(data: [String: Any]) {
        guard let id = data["id"] as? String,
              let iceParameters = jsonToString(data["iceParameters"]),
              let iceCandidates = jsonToString(data["iceCandidates"]),
              let dtlsParameters = jsonToString(data["dtlsParameters"]) else { return }
        
        do {
            self.sendTransport = try device.createSendTransport(id: id, iceParameters: iceParameters, iceCandidates: iceCandidates, dtlsParameters: dtlsParameters, sctpParameters: nil, appData: nil)
            self.sendTransport?.delegate = self
            print("✅ SendTransport 本地对象创建成功")
        } catch { print("❌ SendTransport 创建异常: \(error)") }
    }
    
    private func handleCreateRecvTransport(data: [String: Any]) {
        guard let id = data["id"] as? String,
              let iceParameters = jsonToString(data["iceParameters"]),
              let iceCandidates = jsonToString(data["iceCandidates"]),
              let dtlsParameters = jsonToString(data["dtlsParameters"]) else { return }
        
        do {
            self.recvTransport = try device.createReceiveTransport(id: id, iceParameters: iceParameters, iceCandidates: iceCandidates, dtlsParameters: dtlsParameters, sctpParameters: nil, appData: nil)
            self.recvTransport?.delegate = self
            print("✅ RecvTransport 本地对象创建成功")
        } catch { print("❌ RecvTransport 创建异常: \(error)") }
    }
    
    private func join() {
        print("🚀 [Step 5] 发送 Join 请求...")
        let deviceData: [String: Any] = ["flag": "ios", "name": "iOS App", "version": "1.0"]
        let displayName: [String: Any] = ["id": self.userId, "name": "iOS User", "userPhoto": ""]
        
        guard let rtpCapsStr = try? device.rtpCapabilities() else { return }
        let rtpCaps = stringToJson(rtpCapsStr) ?? [:]
        
        let joinParams: [String: Any] = ["displayName": displayName, "device": deviceData, "rtpCapabilities": rtpCaps, "sctpCapabilities": ""]
        
        signaling.request(method: "join", data: joinParams) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let data):
                print("✅ [Step 5] Join 成功! 房间数据: \(data)")
                
                // Join 成功后，同时开启 视频 和 音频
                self.enableLocalVideo()
                self.enableLocalAudio()
                
            case .failure(let error):
                print("❌ Join 失败: \(error)")
            }
        }
    }
    
    // MARK: - 视频 (Video)
    
    func enableLocalVideo() {
        print("🎥 [Step 6.1] 准备开启摄像头...")
        let source = pcFactory.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: source)
        self.localCapturer = capturer
        
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front }) else {
            print("❌ 无法获取前置摄像头")
            return
        }
        
        let targetWidth = 1280
        let targetHeight = 720
        let targetFps = 30
        let format = device.formats.first { format in
            let dim = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let pixelFormat = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            let validPixel = (pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
            return dim.width == targetWidth && dim.height == targetHeight && validPixel && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Float64(targetFps) }
        } ?? device.formats.last!
        
        capturer.startCapture(with: device, format: format, fps: targetFps)
        print("✅ 摄像头已启动")
        
        let track = pcFactory.videoTrack(with: source, trackId: "local_video")
        delegate?.didAddLocalVideo(track: track)
        produceVideo(track: track)
    }
    
    private func produceVideo(track: RTCVideoTrack) {
        guard let transport = sendTransport else { return }
        print("🚀 [Step 7.1] 请求推流 (Produce Video)...")
        do {
            let producer = try transport.createProducer(for: track, encodings: nil, codecOptions: nil, codec: nil, appData: nil)
            producers[producer.id] = producer
            print("✅ Video Producer 本地创建成功 ID: \(producer.id)")
        } catch { print("❌ 视频推流异常: \(error)") }
    }

    // MARK: - 音频 (Audio)
    
    func enableLocalAudio() {
        print("🎤 [Step 6.2] 准备开启麦克风...")
        
        // 1. 配置并激活音频会话
        // [修复] 这里直接使用 WebRTC 提供的 RTCAudioSession，它是 AVAudioSession 的单例封装
        // 并且使用 swift 友好的枚举值，不再使用 .rawValue
        let audioSession = RTCAudioSession.sharedInstance()
        audioSession.lockForConfiguration()
        do {
            // 设置 Category: PlayAndRecord (同时播放和录音)
            // 允许蓝牙设备，默认外放
            try audioSession.setCategory(.playAndRecord, with: [.allowBluetooth, .defaultToSpeaker])
            
            // 设置 Mode: VideoChat (专为视频通话优化)
            try audioSession.setMode(.videoChat)
            
            // 激活 Session
            try audioSession.setActive(true)
            print("✅ AudioSession 配置成功")
        } catch {
            print("❌ AudioSession 配置失败: \(error)")
        }
        audioSession.unlockForConfiguration()
        
        // 2. 创建音频源 (Audio Source)
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let source = pcFactory.audioSource(with: constraints)
        
        // 3. 创建音频轨道 (Audio Track)
        let track = pcFactory.audioTrack(with: source, trackId: "local_audio")
        
        // 4. 开始推流
        produceAudio(track: track)
    }
    
    private func produceAudio(track: RTCAudioTrack) {
        guard let transport = sendTransport else { return }
        print("🚀 [Step 7.2] 请求推流 (Produce Audio)...")
        
        do {
            // 创建音频 Producer
            let producer = try transport.createProducer(
                for: track,
                encodings: nil,
                codecOptions: nil,
                codec: nil,
                appData: nil
            )
            producers[producer.id] = producer
            print("✅ Audio Producer 本地创建成功 ID: \(producer.id)")
        } catch {
            print("❌ 音频推流异常: \(error)")
        }
    }
    
    // MARK: - 工具方法
    private func jsonToString(_ json: Any?) -> String? {
        guard let json = json else { return nil }
        if let data = try? JSONSerialization.data(withJSONObject: json), let str = String(data: data, encoding: .utf8) { return str }
        return nil
    }
    private func stringToJson(_ str: String) -> [String: Any]? {
        guard let data = str.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

// MARK: - SignalingServiceDelegate
extension RoomClient: SignalingServiceDelegate {
    func signalingDidConnect() {
        print("🔗 信令连接成功，开始 initRoom")
        initRoom()
    }
    func signalingDidDisconnect(error: Error?) { print("🔌 信令断开") }
    func signalingDidReceiveNotification(method: String, data: [String : Any]) {
        if method == "newPeer" { print("👤 通知: 新用户加入: \(data)") }
    }
    func signalingDidReceiveRequest(id: Int, method: String, data: [String : Any], accept: @escaping ([String : Any]) -> Void, reject: @escaping (String) -> Void) {
        if method == "newConsumer" {
            print("📩 收到拉流请求 (newConsumer)")
            handleNewConsumer(data: data, accept: accept, reject: reject)
        } else { accept([:]) }
    }
    
    private func handleNewConsumer(data: [String: Any], accept: @escaping ([String : Any]) -> Void, reject: @escaping (String) -> Void) {
        guard let transport = recvTransport else { reject("RecvTransport未就绪"); return }
        guard let consumerId = data["id"] as? String,
              let producerId = data["producerId"] as? String,
              let kindStr = data["kind"] as? String,
              let rtpParameters = jsonToString(data["rtpParameters"]) else { reject("参数错误"); return }
        
        do {
            let consumer = try transport.consume(consumerId: consumerId, producerId: producerId, kind: kindStr == "video" ? .video : .audio, rtpParameters: rtpParameters, appData: nil)
            self.consumers[consumer.id] = consumer
            accept([:])
            print("✅ 拉流成功 Consumer ID: \(consumer.id) Kind: \(kindStr)")
            
            if kindStr == "video", let videoTrack = consumer.track as? RTCVideoTrack {
                delegate?.didAddRemoteVideo(track: videoTrack, producerId: producerId)
            }
        } catch {
            print("❌ Consume 异常: \(error)")
            reject(error.localizedDescription)
        }
    }
}

// MARK: - TransportDelegate
extension RoomClient: SendTransportDelegate, ReceiveTransportDelegate {
    func onConnect(transport: Transport, dtlsParameters: String) {
        print("🤝 Transport (\(transport.id)) onConnect")
        guard let dtls = stringToJson(dtlsParameters) else { return }
        signaling.request(method: "connectWebRtcTransport", data: ["transportId": transport.id, "dtlsParameters": dtls]) { _ in print("✅ DTLS 连接信令已发送") }
    }
    
    func onProduce(transport: Transport, kind: MediaKind, rtpParameters: String, appData: String, callback: @escaping (String?) -> Void) {
        print("📡 SendTransport onProduce Kind: \(kind)")
        guard let rtp = stringToJson(rtpParameters) else { return }
        let kindStr = (kind == .video) ? "video" : "audio"
        let params: [String: Any] = ["transportId": transport.id, "kind": kindStr, "rtpParameters": rtp, "appData": ["share": false]]
        signaling.request(method: "produce", data: params) { result in
            switch result {
            case .success(let data):
                if let id = data["id"] as? String {
                    print("✅ Produce 信令成功，Server ID: \(id)")
                    callback(id)
                } else { callback(nil) }
            case .failure: callback(nil)
            }
        }
    }
    
    func onProduceData(transport: Transport, sctpParameters: String, label: String, protocol: String, appData: String, callback: @escaping (String?) -> Void) {
        guard let sctpParams = stringToJson(sctpParameters) else { return }
        let params: [String: Any] = ["transportId": transport.id, "sctpStreamParameters": sctpParams, "label": label, "protocol": `protocol`, "appData": stringToJson(appData) ?? [:]]
        signaling.request(method: "produceData", data: params) { result in
            if case .success(let data) = result, let id = data["id"] as? String { callback(id) } else { callback(nil) }
        }
    }
    
    func onConnectionStateChange(transport: Transport, connectionState: TransportConnectionState) {
        print("🔄 Transport (\(transport.id)) 状态变化: \(connectionState)")
    }
}
