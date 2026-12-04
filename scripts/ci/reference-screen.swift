import AppKit
import Vision

let path = CommandLine.arguments[1]
let request = VNRecognizeTextRequest()
try VNImageRequestHandler(url: URL(fileURLWithPath: path)).perform([request])
let labels = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
for label in CommandLine.arguments.dropFirst(2) where !labels.contains(label) {
    print("Missing \(label) in \(path): \(labels)")
    exit(1)
}
