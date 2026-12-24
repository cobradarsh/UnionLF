import AVKit
import SwiftUI

extension View {
    /// Only since iOS 17.2 an app can take pictures with the volume buttons; on iOS 16 they change the volume.
    public func onCameraCaptureEvent(isEnabled: Bool = true, action: @escaping (AVCaptureEvent) -> Void) -> some View { self }
    public func onCameraCaptureEvent(isEnabled: Bool = true, primaryAction: @escaping (AVCaptureEvent) -> Void, secondaryAction: @escaping (AVCaptureEvent) -> Void) -> some View { self }
}
