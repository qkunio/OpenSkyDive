import Foundation

/// Factory wiring all live macOS native system services into `OpenSkyDiveOrchestrator`.
public enum NativeServiceBundle {
    public static func makeLive(enableVoiceProcessing: Bool = true) -> ServiceBundle {
        ServiceBundle(
            screenCapture: ScreenCaptureService(),
            audioDuplex: AudioDuplexService(enableVoiceProcessing: enableVoiceProcessing),
            computerUse: ComputerUseExecutor(),
            humanControl: HumanControlService(),
            permissions: PermissionService(),
            cameraCapture: CameraCaptureService(),
            desktopContext: DesktopContextService()
        )
    }
}
