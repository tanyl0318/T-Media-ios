//
//  MeetingViewModel.swift
//  Star
//
//  Created by Mr.tan on 2025/11/26.
//

import Foundation
import WebRTC
import Combine

/// 标准的 ViewModel，负责持有状态供 View 渲染
class MeetingViewModel: ObservableObject {
    
    // MARK: - UI 状态 (已绑定 @Published)
    
    /// 本地视频流 (自己的画面)
    @Published var localTrack: RTCVideoTrack?
    
    /// 远端视频流列表 (别人的画面)
    /// 使用字典存储方便增删，但为了 View 渲染顺序，我们通常会在 View 层转为数组
    @Published var remoteTracks: [String: RTCVideoTrack] = [:]
    
    // 内部逻辑对象
    private let roomClient: RoomClient
    private var isConnected = false // 防止重入
    
    init() {
        let signaling = SignalingService()
        self.roomClient = RoomClient(signaling: signaling)
        self.roomClient.delegate = self
    }
    
    /// 启动连接
    func start() {
        if isConnected { return }
        isConnected = true
        
        print("🚀 ViewModel: start() 被调用，开始连接...")
        
        // 配置参数 (请根据实际情况修改)
        let roomId = "ca72624ba49748b2a9e777c7e94b5581"
        let userId = "0f48924e1d5a4203a61fe7d2ae1c7d4c"
        let meetingServer = "sfu-hd.zonekey.com.cn:1442"
        let serverUrl = "ws://\(meetingServer)/?roomId=\(roomId)&peerId=\(userId)"
        
        roomClient.connect(url: serverUrl, roomId: roomId, userId: userId)
    }
}

// MARK: - RoomClientDelegate 回调
extension MeetingViewModel: RoomClientDelegate {
    
    /// 收到本地视频流
    func didAddLocalVideo(track: RTCVideoTrack) {
        // WebRTC 的回调可能在非主线程，必须切回主线程更新 UI
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            print("📹 ViewModel: 收到本地视频流，正在更新 localTrack...\(track)")
            
            // 赋值给 @Published 属性，这会自动触发 View 刷新
            self.localTrack = track
            
            // 调试打印
            print("✅ ViewModel: localTrack 更新完毕 (View 应该刷新了)")
        }
    }
    
    /// 收到远端视频流
    func didAddRemoteVideo(track: RTCVideoTrack, producerId: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            print("👤 ViewModel: 收到远端流 \(producerId)，正在更新 remoteTracks...")
            
            self.remoteTracks[producerId] = track
        }
    }
    
    /// 远端视频流移除
    func didRemoveRemoteVideo(producerId: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            print("🗑️ ViewModel: 移除远端流 \(producerId)")
            
            self.remoteTracks.removeValue(forKey: producerId)
        }
    }
}
