// Печатает в лог текст с каждого снимка экрана: видно, что на экране, не скачивая архив.
import AppKit
import Vision

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "png" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
for file in files {
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["ru-RU", "zh-Hans", "en-US"]
    try VNImageRequestHandler(url: file).perform([request])
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    print("--- \(file.lastPathComponent): \(lines.joined(separator: " | "))")
}
