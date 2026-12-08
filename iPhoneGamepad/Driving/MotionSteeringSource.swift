import CoreMotion
import Foundation

/// Runs Core Motion device-motion updates only while motion steering is in active use and feeds
/// them through `MotionSteeringProcessor`. Device motion (accelerometer and gyroscope) does not
/// require a motion-activity permission prompt.
@MainActor
final class MotionSteeringSource {
    static let updateInterval = 1.0 / 60

    /// Called with the processor's steering output (-1...1, before `SteeringTuning`) and on status changes.
    var onUpdate: (Double) -> Void = { _ in }
    /// The current interface orientation, or nil when it is not a supported landscape orientation.
    var orientationProvider: () -> MotionOrientation? = { nil }

    private(set) var processor = MotionSteeringProcessor()
    private(set) var isRunning = false
    private let manager = CMMotionManager()

    var status: MotionSteeringProcessor.Status { processor.status }
    var output: Double { processor.output }

    var tuning: MotionTuning {
        get { processor.tuning }
        set { processor.tuning = newValue }
    }

    func start() {
        guard !isRunning else { return }
        guard manager.isDeviceMotionAvailable else {
            processor.markUnavailable()
            onUpdate(0)
            return
        }
        isRunning = true
        // Restarting never restores stale steering: re-arm from the calibrated center.
        processor.interrupt()
        manager.deviceMotionUpdateInterval = Self.updateInterval
        // Delivered on the main queue: the processing is a few arithmetic operations, and the
        // report is composed with touch input on the main thread anyway.
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let sample = MotionSample(
                gravityX: motion.gravity.x, gravityY: motion.gravity.y, gravityZ: motion.gravity.z,
                timestamp: motion.timestamp)
            _ = MainActor.assumeIsolated { self?.receive(sample) }
        }
        onUpdate(0)
    }

    func stop() {
        guard isRunning else { return }
        manager.stopDeviceMotionUpdates()
        isRunning = false
        processor.interrupt()
        onUpdate(0)
    }

    /// Leaving gameplay, a reset, or a connection change: neutral until back near center.
    func interrupt() {
        processor.interrupt()
        onUpdate(0)
    }

    /// Uses the newest sample as neutral. Returns false when there is no fresh, reliable sample.
    @discardableResult
    func calibrate() -> Bool {
        let calibrated = processor.calibrate()
        onUpdate(processor.output)
        return calibrated
    }

    private func receive(_ sample: MotionSample) {
        guard isRunning else { return }
        guard let orientation = orientationProvider() else {
            processor.interrupt()
            onUpdate(0)
            return
        }
        let previousStatus = processor.status
        let previousOutput = processor.output
        processor.process(sample, orientation: orientation)
        if processor.output != previousOutput || processor.status != previousStatus { onUpdate(processor.output) }
    }
}
