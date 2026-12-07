import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct IntakeCapture: Sendable {
    public let text: String
    public let photo: CapturedIntakePhoto?
    public let capturedAt: Date

    public init(text: String, photo: CapturedIntakePhoto? = nil, capturedAt: Date = Date()) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.photo = photo
        self.capturedAt = capturedAt
    }

    public var occurredAt: Date {
        Self.timestamp(text: text, photoDate: photo?.capturedAt, capturedAt: capturedAt)
    }

    public func draft() -> Intake {
        Intake(occurredAt: occurredAt, label: text, captureText: text.isEmpty ? nil : text)
    }

    public func pendingDraft() -> Intake {
        var intake = draft()
        intake.enrichmentStatus = .pending
        return intake
    }

    public static func timestamp(
        text: String,
        photoDate: Date?,
        capturedAt: Date,
        calendar: Calendar = .current
    ) -> Date {
        if let explicit = explicitTime(in: text, relativeTo: capturedAt, calendar: calendar) {
            return explicit
        }
        if let photoDate, abs(photoDate.timeIntervalSince(capturedAt)) <= 24 * 60 * 60 {
            return photoDate
        }
        return capturedAt
    }

    private static func explicitTime(in text: String, relativeTo reference: Date, calendar: Calendar) -> Date? {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "a.m.", with: "am")
            .replacingOccurrences(of: "p.m.", with: "pm")
        let day = normalized.range(of: #"\byesterday\b"#, options: .regularExpression) == nil
            ? reference
            : calendar.date(byAdding: .day, value: -1, to: reference) ?? reference
        let hour: Int
        let minute: Int
        if let matches = captures(#"\b(1[0-2]|0?[1-9])(?::([0-5][0-9]))?\s*(am|pm)\b"#, in: normalized),
           let clockHour = Int(matches[0]) {
            hour = clockHour % 12 + (matches[2] == "pm" ? 12 : 0)
            minute = Int(matches[1]) ?? 0
        } else if let matches = captures(#"(?<![0-9])([01]?[0-9]|2[0-3]):([0-5][0-9])\b"#, in: normalized),
                  let clockHour = Int(matches[0]), let clockMinute = Int(matches[1]) {
            hour = clockHour
            minute = clockMinute
        } else if let matches = captures(#"\b(?:at|um)\s+([01]?[0-9]|2[0-3])\b(?!:)"#, in: normalized),
                  let clockHour = Int(matches[0]) {
            hour = clockHour
            minute = 0
        } else if normalized.range(of: #"\bnoon\b"#, options: .regularExpression) != nil {
            hour = 12
            minute = 0
        } else {
            return nil
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    private static func captures(_ pattern: String, in text: String) -> [String]? {
        let entireString = NSRange(text.startIndex..., in: text)
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: entireString) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}

public struct CapturedIntakePhoto: Sendable {
    public let jpegData: Data
    public let capturedAt: Date?

    public static func prepare(
        _ data: Data,
        timeZone: TimeZone = .current,
        fallbackDate: Date? = nil
    ) throws -> Self {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw CaptureError.unreadablePhoto
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024,
            kCGImageSourceShouldCache: false,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw CaptureError.unreadablePhoto
        }

        let buffer = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CaptureError.unreadablePhoto
        }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw CaptureError.unreadablePhoto }

        return Self(jpegData: buffer as Data, capturedAt: photoDate(in: source, timeZone: timeZone) ?? fallbackDate)
    }

    private static func photoDate(in source: CGImageSource, timeZone: TimeZone) -> Date? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
            formatter.dateFormat += " XXX"
            if let date = formatter.date(from: "\(original) \(offset)") { return date }
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        }
        return formatter.date(from: original)
    }

    private enum CaptureError: LocalizedError {
        case unreadablePhoto

        var errorDescription: String? { "This photo couldn’t be opened." }
    }
}
