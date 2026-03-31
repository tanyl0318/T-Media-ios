//
//  MeetingView.swift
//  Star
//
//  Created by Mr.tan on 2025/11/26.
//

import SwiftUI
import WebRTC

struct MeetingView: View {
    // 引入 ViewModel
    @StateObject var viewModel = MeetingViewModel()
    
    // 网格布局 (两列)
    let columns = [GridItem(.flexible()), GridItem(.flexible())]
    
    var body: some View {
        ZStack {
            // 背景色
            Color.black.edgesIgnoringSafeArea(.all)
            
            VStack {
                // 标题栏
                HStack {
                    Text("会议室")
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding()
                
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        
                        // [A] 本地视频区域
                        if let localTrack = viewModel.localTrack {
                            // 有流：显示视频
                            VStack {
                                VideoRenderer(track: localTrack, contentMode: .scaleAspectFill)
                                    .frame(height: 200)
                                    .cornerRadius(12)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Color.green, lineWidth: 2)
                                    )
                                Text("我 (Local)")
                                    .font(.caption)
                                    .foregroundColor(.white)
                            }
                        } else {
                            // 无流：显示占位符
                            Rectangle()
                                .fill(Color.gray.opacity(0.3))
                                .frame(height: 200)
                                .cornerRadius(12)
                                .overlay(
                                    Text("等待加入...")
                                        .foregroundColor(.white)
                                )
                        }
                        
                        // [B] 远端视频区域
                        // 将字典 key 排序后遍历，保证列表稳定
                        ForEach(viewModel.remoteTracks.keys.sorted(), id: \.self) { producerId in
                            if let remoteTrack = viewModel.remoteTracks[producerId] {
                                VStack {
                                    VideoRenderer(track: remoteTrack, contentMode: .scaleAspectFill)
                                        .frame(height: 200)
                                        .cornerRadius(12)
                                    Text("用户 \(producerId.prefix(4))")
                                        .font(.caption)
                                        .foregroundColor(.white)
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
        }
        .onAppear {
            // 页面显示时，开始连接
            viewModel.start()
        }
    }
}

#Preview {
    MeetingView()
}
