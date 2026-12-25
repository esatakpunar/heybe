import Foundation

/// Writes a GIF frame by frame. ImageIO keeps every frame until the end, which
/// takes gigabytes for a few seconds of screen recording. Here only the current
/// picture is in memory, and a frame holds only the pixels that changed.
/// Pixels are BGRA, eight bits each, top row first.
final class GIFWriter {
    enum Failure: Error { case size, write }
    /// Video compression shifts still pixels slightly; that is not a change.
    private static let tolerance = 4
    private let width: Int, height: Int
    private let file: FileHandle
    /// What the GIF shows now, as it was before colors were reduced.
    private var shown: [UInt8]
    private var hasFrame = false
    /// The last frame waits here: its length is known when the next one starts.
    private var pending: (start: Int, transparent: Int?, image: Data)?
    private var palette = GIFPalette()
    private var compressor = GIFCompressor()
    private(set) var byteCount = 0

    init(url: URL, width: Int, height: Int) throws {
        guard (1...65_535).contains(width), (1...65_535).contains(height) else { throw Failure.size }
        self.width = width; self.height = height
        shown = [UInt8](repeating: 0, count: width * height * 4)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Failure.write }
        file = try FileHandle(forWritingTo: url)
        var header = Data("GIF89a".utf8)
        header.append(word: width); header.append(word: height)
        header.append(contentsOf: [0x70, 0, 0])
        // Loop forever.
        header.append(contentsOf: [0x21, 0xFF, 11]); header.append(Data("NETSCAPE2.0".utf8)); header.append(contentsOf: [3, 1, 0, 0, 0])
        try write(header)
    }
    deinit { try? file.close() }

    /// `time` is in seconds and must not go backwards.
    func add(_ pixels: UnsafePointer<UInt8>, bytesPerRow: Int, at time: Double) throws {
        let start = Int((time * 100).rounded())
        var left = width, right = -1, top = height, bottom = -1
        shown.withUnsafeBufferPointer { shown in
            for y in 0..<height {
                let new = pixels + y * bytesPerRow, old = shown.baseAddress! + y * width * 4
                if hasFrame, memcmp(new, old, width * 4) == 0 { continue }
                for x in 0..<width where !hasFrame || Self.differs(new + x * 4, old + x * 4) {
                    if x < left { left = x }; if x > right { right = x }
                    if y < top { top = y }; bottom = y
                }
            }
        }
        guard right >= left else { return }
        try flush(until: start)
        let w = right - left + 1, h = bottom - top + 1, isFirst = !hasFrame
        var indices = [UInt8](repeating: 0, count: w * h), colors = [UInt8](), transparent: Int?
        shown.withUnsafeMutableBufferPointer { shown in
            palette.begin()
            var unchanged = 0
            for y in 0..<h {
                let new = pixels + (y + top) * bytesPerRow + left * 4, old = shown.baseAddress! + ((y + top) * width + left) * 4
                for x in 0..<w {
                    if isFirst || Self.differs(new + x * 4, old + x * 4) { palette.count(new + x * 4) } else { unchanged += 1 }
                }
            }
            colors = palette.build(limit: 255)
            if unchanged > 0 { transparent = colors.count / 3 }
            indices.withUnsafeMutableBufferPointer { indices in
                for y in 0..<h {
                    let new = pixels + (y + top) * bytesPerRow + left * 4, old = shown.baseAddress! + ((y + top) * width + left) * 4
                    for x in 0..<w {
                        if isFirst || Self.differs(new + x * 4, old + x * 4) {
                            indices[y * w + x] = palette.index(new + x * 4)
                            memcpy(old + x * 4, new + x * 4, 4)
                        } else { indices[y * w + x] = UInt8(transparent!) }
                    }
                }
            }
        }
        let entries = colors.count / 3 + (transparent == nil ? 0 : 1)
        var bits = 1; while 1 << bits < entries { bits += 1 }
        var image = Data([0x2C])
        for value in [left, top, w, h] { image.append(word: value) }
        image.append(0x80 | UInt8(bits - 1))
        image.append(contentsOf: colors); image.append(Data(count: (3 << bits) - colors.count))
        let codeSize = max(2, bits)
        image.append(UInt8(codeSize))
        compressor.compress(indices, codeSize: codeSize, into: &image)
        pending = (start, transparent, image); hasFrame = true
    }

    /// Ends the GIF; the last picture stays until `time`.
    func finish(at time: Double) throws {
        guard hasFrame else { throw Failure.write }
        try flush(until: Int((time * 100).rounded()))
        try write(Data([0x3B])); try file.close()
    }

    private func flush(until end: Int) throws {
        guard let pending else { return }
        // Viewers slow down frames shorter than two hundredths of a second.
        let delay = min(65_535, max(2, end - pending.start))
        var control = Data([0x21, 0xF9, 4, 0x04 | (pending.transparent == nil ? 0 : 1)])
        control.append(word: delay); control.append(contentsOf: [UInt8(pending.transparent ?? 0), 0])
        try write(control); try write(pending.image)
        self.pending = nil
    }
    private func write(_ data: Data) throws { try file.write(contentsOf: data); byteCount += data.count }
    @inline(__always) private static func differs(_ a: UnsafePointer<UInt8>, _ b: UnsafePointer<UInt8>) -> Bool {
        abs(Int(a[0]) - Int(b[0])) > tolerance || abs(Int(a[1]) - Int(b[1])) > tolerance || abs(Int(a[2]) - Int(b[2])) > tolerance
    }
}

private extension Data {
    mutating func append(word value: Int) { append(UInt8(value & 255)); append(UInt8((value >> 8) & 255)) }
}

/// Picks up to 255 colors: groups similar ones and splits the group with the
/// largest error until enough are left. Few colors stay exact.
private struct GIFPalette {
    private struct Bin { var count = 0, red = 0, green = 0, blue = 0 }
    private struct Box { var range: Range<Int>; var error = 0.0; var axis = 0; var mean = 0.0 }
    private var bins = [Bin](repeating: Bin(), count: 1 << 16)
    private var lookup = [UInt8](repeating: 0, count: 1 << 16)
    private var used = [Int]()

    @inline(__always) private static func key(_ p: UnsafePointer<UInt8>) -> Int { (Int(p[2]) >> 3) << 11 | (Int(p[1]) >> 2) << 5 | Int(p[0]) >> 3 }

    mutating func begin() { for key in used { bins[key] = Bin() }; used.removeAll(keepingCapacity: true) }
    @inline(__always) mutating func count(_ p: UnsafePointer<UInt8>) {
        let key = Self.key(p)
        if bins[key].count == 0 { used.append(key) }
        bins[key].count += 1; bins[key].red += Int(p[2]); bins[key].green += Int(p[1]); bins[key].blue += Int(p[0])
    }
    @inline(__always) func index(_ p: UnsafePointer<UInt8>) -> UInt8 { lookup[Self.key(p)] }

    /// The colors as red, green, blue bytes.
    mutating func build(limit: Int) -> [UInt8] {
        var boxes = [measured(0..<used.count)]
        while boxes.count < min(limit, used.count) {
            guard let widest = boxes.indices.max(by: { boxes[$0].error < boxes[$1].error }), boxes[widest].range.count > 1 else { break }
            let box = boxes[widest]
            var keys = used[box.range]
            let middle = keys.partition { value(bins[$0], box.axis) > box.mean }
            used.replaceSubrange(box.range, with: keys)
            // Equal values cannot be told apart by their mean.
            let cut = middle > box.range.lowerBound && middle < box.range.upperBound ? middle : box.range.lowerBound + box.range.count / 2
            boxes[widest] = measured(box.range.lowerBound..<cut); boxes.append(measured(cut..<box.range.upperBound))
        }
        var colors = [UInt8](); colors.reserveCapacity(boxes.count * 3)
        for (index, box) in boxes.enumerated() {
            var total = Bin()
            for key in used[box.range] {
                lookup[key] = UInt8(index)
                total.count += bins[key].count; total.red += bins[key].red; total.green += bins[key].green; total.blue += bins[key].blue
            }
            let n = max(1, total.count)
            colors += [UInt8((total.red + n / 2) / n), UInt8((total.green + n / 2) / n), UInt8((total.blue + n / 2) / n)]
        }
        return colors
    }
    private func value(_ bin: Bin, _ axis: Int) -> Double { Double(axis == 0 ? bin.red : axis == 1 ? bin.green : bin.blue) / Double(bin.count) }
    private func measured(_ range: Range<Int>) -> Box {
        var box = Box(range: range)
        guard range.count > 1 else { return box }
        for axis in 0..<3 {
            var weight = 0.0, sum = 0.0, squares = 0.0
            for key in used[range] {
                let bin = bins[key], v = value(bin, axis), w = Double(bin.count)
                weight += w; sum += v * w; squares += v * v * w
            }
            let error = squares - sum * sum / weight
            if error > box.error || axis == 0 { box.error = max(error, 1e-6); box.axis = axis; box.mean = sum / weight }
        }
        return box
    }
}

/// The LZW compression every GIF uses.
private struct GIFCompressor {
    /// Next code for (code, color), stamped so that a reset needs no clearing.
    private var table = [UInt32](repeating: 0, count: 4096 << 8)
    private var generation: UInt32 = 0

    mutating func compress(_ indices: [UInt8], codeSize: Int, into data: inout Data) {
        var out = [UInt8](); out.reserveCapacity(indices.count / 4)
        var buffer: UInt32 = 0, filled = 0
        func emit(_ code: Int, _ bits: Int) {
            buffer |= UInt32(code) << UInt32(filled); filled += bits
            while filled >= 8 { out.append(UInt8(buffer & 255)); buffer >>= 8; filled -= 8 }
        }
        let clear = 1 << codeSize
        var next = clear + 2, bits = codeSize + 1
        restart()
        emit(clear, bits)
        table.withUnsafeMutableBufferPointer { table in
            var code = Int(indices[0])
            for position in 1..<max(1, indices.count) {
                let color = Int(indices[position]), slot = code << 8 | color, entry = table[slot]
                if entry >> 12 == generation { code = Int(entry & 4095); continue }
                emit(code, bits)
                if next < 4096 {
                    table[slot] = generation << 12 | UInt32(next)
                    if next == 1 << bits { bits += 1 }
                    next += 1
                } else {
                    emit(clear, bits)
                    generation += 1; next = clear + 2; bits = codeSize + 1
                }
                code = color
            }
            emit(code, bits)
            if next == 1 << bits, bits < 12 { bits += 1 }
        }
        emit(clear + 1, bits)
        if filled > 0 { out.append(UInt8(buffer & 255)) }
        for start in stride(from: 0, to: out.count, by: 255) {
            let block = out[start..<min(start + 255, out.count)]
            data.append(UInt8(block.count)); data.append(contentsOf: block)
        }
        data.append(0)
    }
    /// The stamp has twenty bits. Long before they run out the table is cleared.
    private mutating func restart() {
        generation += 1
        if generation > 900_000 { table = [UInt32](repeating: 0, count: 4096 << 8); generation = 1 }
    }
}
