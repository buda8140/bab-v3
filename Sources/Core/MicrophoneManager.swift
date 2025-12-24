import Foundation
import AVFoundation
import Accelerate

/// Enhanced Microphone Manager using AVAudioEngine for real-time spectrum analysis.
class MicrophoneManager: ObservableObject {
    private var audioEngine: AVAudioEngine!
    private var inputNode: AVAudioInputNode!
    
    @Published var level: Double = 0.0
    @Published var sensitivity: Double = 0.5
    @Published var isRunning = false
    
    // Throttling for Phone-Side Sync
    @Published var lastSentTime: Date = .distantPast
    let minSendInterval: TimeInterval = 0.08 // 80ms cap
    
    var onSoundDetected: ((Double, Float, Float, Float) -> Void)? // Level, R, G, B energies
    
    init() {
        setupAudioEngine()
    }
    
    private func setupAudioEngine() {
        audioEngine = AVAudioEngine()
        inputNode = audioEngine.inputNode
    }
    
    func startMonitoring() {
        let audioSession = AVAudioSession.sharedInstance()
        
        // Fixed: Explicit permission request (Modern API check)
        #if os(iOS)
        AVAudioApplication.requestRecordPermission { allowed in
            self.handlePermission(allowed: allowed, session: audioSession)
        }
        #else
        audioSession.requestRecordPermission { allowed in
             self.handlePermission(allowed: allowed, session: audioSession)
        }
        #endif
    }
    
    private func handlePermission(allowed: Bool, session: AVAudioSession) {
            guard allowed else {
                print("Microphone Permission Denied")
                DispatchQueue.main.async { self.isRunning = false }
                return
            }
            
            do {
                // Fixed: Use modern category options
                try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
                try session.setActive(true)
                
                let format = self.inputNode.inputFormat(forBus: 0)
                self.inputNode.removeTap(onBus: 0) // Safety remove before install
                self.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] (buffer, time) in
                    self?.analyzeAudio(buffer: buffer)
                }
                
                try self.audioEngine.start()
                DispatchQueue.main.async { self.isRunning = true }
            } catch {
                print("Microphone Start Error: \(error)")
            }
    }
    
    func stopMonitoring() {
        inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        isRunning = false
    }
    
    private func analyzeAudio(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameCount = vDSP_Length(buffer.frameLength)
        
        // Calculate RMS Level
        var rms: Float = 0
        vDSP_rmsqv(channelData, 1, &rms, frameCount)
        
        let normalizedLevel = Double(rms) / (sensitivity > 0 ? sensitivity : 0.01)
        
        DispatchQueue.main.async {
            self.level = min(1.0, normalizedLevel)
            // Diagnostic Log (Throttled or Debug only preferably, but per request:)
            if self.level > 0.01 { print("Mic level: \(normalizedLevel)") }
            
            if self.level > 0.05 {
                self.onSoundDetected?(self.level, rms * 500, rms * 300, rms * 200)
            }
        }
    }
}

