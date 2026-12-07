import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation
import HealthTrackerCore
import Testing

@Test func captureTimestampUsesExplicitTimeThenRecentPhotoThenCaptureTime() throws {
    let now = try Date.ISO8601FormatStyle().parse("2026-04-04T18:00:00Z")
    let recentEXIF = try Date.ISO8601FormatStyle().parse("2026-04-04T12:15:00Z")
    let oldEXIF = try Date.ISO8601FormatStyle().parse("2026-04-02T12:15:00Z")
    let explicit = try Date.ISO8601FormatStyle().parse("2026-04-04T13:00:00Z")
    let yesterday = try Date.ISO8601FormatStyle().parse("2026-04-03T19:30:00Z")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))

    #expect(IntakeCapture.timestamp(text: "Lunch at 1pm", photoDate: recentEXIF, capturedAt: now, calendar: calendar) == explicit)
    #expect(IntakeCapture.timestamp(text: "Dinner yesterday at 19:30", photoDate: recentEXIF, capturedAt: now, calendar: calendar) == yesterday)
    #expect(IntakeCapture.timestamp(text: "2 dosas", photoDate: recentEXIF, capturedAt: now, calendar: calendar) == recentEXIF)
    #expect(IntakeCapture.timestamp(text: "Dal", photoDate: oldEXIF, capturedAt: now, calendar: calendar) == now)
}

@Test func photoPreparationMakesA1024PixelJPEGAndRetainsItsCaptureTime() throws {
    let context = try #require(CGContext(
        data: nil,
        width: 1440,
        height: 1080,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    let image = try #require(context.makeImage())
    let original = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(original, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2026:04:04 13:15:00",
            kCGImagePropertyExifOffsetTimeOriginal: "+02:00",
        ],
    ] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))

    let prepared = try CapturedIntakePhoto.prepare(original as Data)
    let converted = try #require(CGImageSourceCreateWithData(prepared.jpegData as CFData, nil))
    let thumbnail = try #require(CGImageSourceCreateImageAtIndex(converted, 0, nil))
    #expect(max(thumbnail.width, thumbnail.height) == 1024)
    #expect(CGImageSourceGetType(converted) as String? == UTType.jpeg.identifier)
    #expect(prepared.capturedAt == (try Date.ISO8601FormatStyle().parse("2026-04-04T11:15:00Z")))
}
