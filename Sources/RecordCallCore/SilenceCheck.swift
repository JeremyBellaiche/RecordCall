import Foundation

/// Une piste « silencieuse » du début à la fin trahit une autorisation refusée.
public enum SilenceCheck {
    public static let defaultThreshold: Float = 0.001

    public static func isSilent(_ samples: [Float], threshold: Float = defaultThreshold) -> Bool {
        isSilent(peak: samples.reduce(0) { max($0, abs($1)) }, threshold: threshold)
    }

    public static func isSilent(peak: Float, threshold: Float = defaultThreshold) -> Bool {
        peak <= threshold
    }
}
