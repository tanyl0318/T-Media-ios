//
//  VideoRenderer.swift
//  Star
//
//  Created by Mr.tan on 2025/11/26.
//

import SwiftUI
import WebRTC

/// 视频渲染器组件
/// 作用：将 WebRTC 的 RTCVideoTrack 桥接到 SwiftUI 界面上显示
/// 原理：使用 UIViewRepresentable 包装 RTCMTLVideoView (Metal 渲染视图)
struct VideoRenderer: UIViewRepresentable {
    
    /// 要显示的视频轨道
    let track: RTCVideoTrack
    
    /// 视频填充模式 (如：.scaleAspectFill 铺满, .scaleAspectFit 完整显示)
    let contentMode: UIView.ContentMode
    
    init(track: RTCVideoTrack, contentMode: UIView.ContentMode = .scaleAspectFill) {
        self.track = track
        self.contentMode = contentMode
    }
    
    /// 创建 iOS 原生视图 (RTCMTLVideoView)
    func makeUIView(context: Context) -> RTCMTLVideoView {
        // 1. 初始化 Metal 渲染视图
        let view = RTCMTLVideoView(frame: .zero)
        
        // 2. [关键] 设置自动调整掩码
        // 确保视图能自动撑满 SwiftUI 分配给它的父容器空间
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        
        // 3. 设置内容填充模式
        view.videoContentMode = contentMode
        
        // 4. [最关键的一步] 将渲染视图添加到视频轨道中
        // 告诉 Track：“有新的屏幕要看你，把数据发过来”
        self.track.add(view)
        
        return view
    }
    
    /// 更新视图 (当 SwiftUI 状态变化时调用)
    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {
        // 如果填充模式变了，更新一下
        if uiView.videoContentMode != contentMode {
            uiView.videoContentMode = contentMode
        }
        // 注意：通常不需要在这里重新调用 track.add(view)
    }
    
    /// 视图销毁时调用
    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: ()) {
        // 这里可以做一些清理工作
        // 不过 WebRTC 内部会在 Track 销毁时自动移除渲染器
    }
}
