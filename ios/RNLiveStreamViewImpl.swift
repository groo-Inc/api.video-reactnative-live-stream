//
//  RNLiveStreamViewImpl.swift
//  api.video-reactnative-live-stream
//

import ApiVideoLiveStream
import AVFoundation
import CoreGraphics
import Foundation

extension String {
    func toCaptureDevicePosition() -> AVCaptureDevice.Position {
        switch self {
        case "back":
            return AVCaptureDevice.Position.back
        case "front":
            return AVCaptureDevice.Position.front
        default:
            return AVCaptureDevice.Position.unspecified
        }
    }
}

extension AVCaptureDevice.Position {
    func toCameraPositionName() -> String {
        switch self {
        case AVCaptureDevice.Position.back:
            return "back"
        case AVCaptureDevice.Position.front:
            return "front"
        default:
            return "unspecified"
        }
    }
}

@objc(RNLiveStreamViewImpl)
public class RNLiveStreamViewImpl: UIView {
    /// 만들지 못했으면 nil 이다. ApiVideoLiveStream init 은 오디오 세션을 .playAndRecord 로 바꿔 켜는데, 다른 재생 · 통화가 세션을 쥐고 있으면
    /// 그 켜기가 던진다. 예전에는 여기서 fatalError 로 앱을 끝냈다 — 이제는 미리보기 없는 뷰로 두고 송출 시작을 실패로 돌려준다.
    private var liveStream: ApiVideoLiveStream?
    /// liveStream 을 만들지 못한 까닭 — 송출 시작 실패(onStartStreaming)의 error 로 돌려준다
    private var liveStreamError: String?
    private var isStreaming: Bool = false

    private lazy var zoomGesture: UIPinchGestureRecognizer = .init(target: self, action: #selector(zoom(sender:)))
    private let pinchZoomMultiplier: CGFloat = 2.2

    override init(frame: CGRect) {
        super.init(frame: frame)

        do {
            let liveStream = try ApiVideoLiveStream(preview: self, initialAudioConfig: nil, initialVideoConfig: nil, initialCamera: nil)
            liveStream.delegate = self
            self.liveStream = liveStream
        } catch {
            let message = "Can't create a live stream instance: \(error.localizedDescription)"
            liveStreamError = message
            print("[RNLiveStreamView] \(message)")
        }

        addGestureRecognizer(zoomGesture)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 송출 뷰가 해제되면 송출을 닫고 카메라 · 마이크를 뗀다 — SDK 는 해제될 때 캡처를 멈추지 않는다(ApiVideoLiveStream.deinit 은 알림 구독만
    /// 푼다). RNLiveStreamView 가 재활용 풀에 들어가지 않으므로(shouldBeRecycled) 송출 화면을 떠날 때 여기가 돈다. delegate 는 weak 라 해제 중인
    /// 이 뷰로 끊김 알림이 오지 않는다.
    deinit {
        liveStream?.stopStreaming()
        liveStream?.stopPreview()
    }

    @objc public var audio: NSDictionary = [:] {
        didSet {
            liveStream?.audioConfig = AudioConfig(bitrate: audio["bitrate"] as! Int)
        }
    }

    @objc public var video: NSDictionary = [:] {
        didSet {
            if isStreaming {
                liveStream?.videoBitrate = video["bitrate"] as! Int
            } else {
                let resolution = video["resolution"] as! Dictionary<String, Int>
                liveStream?.videoConfig = VideoConfig(bitrate: video["bitrate"] as! Int,
                                                      resolution: CGSize(width: resolution["width"]!, height: resolution["height"]!),
                                                      fps: video["fps"] as! Float64,
                                                      gopDuration: video["gopDuration"] as! Float64)
            }
        }
    }

    @objc public var camera: String {
        get {
            return liveStream?.cameraPosition.toCameraPositionName() ?? "unspecified"
        }
        set {
            guard let liveStream = liveStream else {
                return
            }
            let value = newValue.toCaptureDevicePosition()
            if value == liveStream.cameraPosition {
                return
            }
            liveStream.cameraPosition = value
        }
    }

    @objc public var isMuted: Bool {
        get {
            return liveStream?.isMuted ?? false
        }
        set {
            guard let liveStream = liveStream else {
                return
            }
            if newValue == liveStream.isMuted {
                return
            }
            liveStream.isMuted = newValue
        }
    }

    @objc public var zoomRatio: Float {
        get {
            return Float(liveStream?.zoomRatio ?? 1)
        }
        set {
            liveStream?.zoomRatio = CGFloat(newValue)
        }
    }

    @objc public var enablePinchedZoom: Bool {
        get {
            return zoomGesture.isEnabled
        }
        set {
            zoomGesture.isEnabled = newValue
        }
    }

    @objc public func startStreaming(requestId: Int, streamKey: String, url: String?) {
        guard let liveStream = liveStream else {
            onStartStreaming([
                "requestId": requestId,
                "result": false,
                "error": liveStreamError ?? "Live stream is not available",
            ])
            return
        }
        do {
           if let url = url {
               try liveStream.startStreaming(streamKey: streamKey, url: url)
           } else {
               try liveStream.startStreaming(streamKey: streamKey)
           }
           isStreaming = true
           onStartStreaming([
               "requestId": requestId,
               "result": true,
           ])
       } catch let LiveStreamError.IllegalArgumentError(message) {
           self.onStartStreaming([
               "requestId": requestId,
               "result": false,
               "error": message,
           ])
       } catch {
           onStartStreaming([
               "requestId": requestId,
               "result": false,
               "error": error.localizedDescription,
           ])
       }
    }

    @objc public func stopStreaming() {
        isStreaming = false
        liveStream?.stopStreaming()
    }

    @objc public func setZoomRatio(zoomRatio: CGFloat) {
        liveStream?.zoomRatio = zoomRatio
    }

    @objc
    private func zoom(sender: UIPinchGestureRecognizer) {
        guard let liveStream = liveStream else {
            return
        }
        if sender.state == .changed {
            liveStream.zoomRatio = liveStream.zoomRatio + (sender.scale - 1) * pinchZoomMultiplier
            sender.scale = 1
        }
    }

    @objc public var onConnectionSuccess: (_ dictionnary: [String: Any]) -> Void = { _ in }

    @objc public var onConnectionFailed: (_ dictionnary: [String: Any]) -> Void = { _ in }

    @objc public var onDisconnect: (_ dictionnary: [String: Any]) -> Void = { _ in }

    @objc public var onStartStreaming: (_ dictionnary: [String: Any]) -> Void = { _ in }
    
    @objc override public func removeFromSuperview() {
        super.removeFromSuperview()
        liveStream?.stopPreview()
    }
}

extension RNLiveStreamViewImpl: ApiVideoLiveStreamDelegate {
    /// Called when the connection to the rtmp server is successful
    public func connectionSuccess() {
        onConnectionSuccess([:])
    }

    /// Called when the connection to the rtmp server failed
    public func connectionFailed(_ code: String) {
        isStreaming = false
        onConnectionFailed(["code": code])
    }

    /// Called when the connection to the rtmp server is closed
    public func disconnection() {
        isStreaming = false
        onDisconnect([:])
    }

    /// Called if an error happened during the audio configuration
    public func audioError(_: Error) {}

    /// Called if an error happened during the video configuration
    public func videoError(_: Error) {}
}
