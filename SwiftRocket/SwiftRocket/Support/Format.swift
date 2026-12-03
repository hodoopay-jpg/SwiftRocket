import Foundation

enum Format {
    static func bytes(_ count: Int) -> String {
        let value = Double(count)
        let units = ["B", "KB", "MB", "GB", "TB"]
        var index = 0
        var scaled = value
        while scaled >= 1024, index < units.count - 1 {
            scaled /= 1024
            index += 1
        }
        if index == 0 {
            return "\(Int(scaled)) \(units[index])"
        }
        return String(format: "%.1f %@", scaled, units[index])
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        bytes(Int(bytesPerSecond)) + "/s"
    }
}
