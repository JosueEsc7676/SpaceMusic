// Motor de voz Supertonic (on-device) para la voz de Nova en el iPhone.
// Adaptado del ejemplo oficial de Supertone (texto y troceado); la parte de ONNX usa la API en C de ONNX Runtime 1.20 (github.com/supertone-oss-archive/supertonic, carpeta swift/Sources/Helper.swift),
// licencia MIT © Supertone Inc. Los nombres llevan el prefijo ST para no chocar con los de la app.
// Los modelos (OpenRAIL-M) no van dentro de la app: se descargan desde el servidor de SpaceMusic la primera vez.

import Foundation
import Accelerate

// MARK: - Available Languages

let STAVAILABLE_LANGS = ["en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi", "hr", "hu", "id", "it", "lt", "lv", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "tr", "uk", "vi", "na"]

func STIsValidLang(_ lang: String) -> Bool {
    return STAVAILABLE_LANGS.contains(lang)
}

// MARK: - Configuration Structures

struct STConfig: Codable {
    struct AEConfig: Codable {
        let sample_rate: Int
        let base_chunk_size: Int
    }
    
    struct TTLConfig: Codable {
        let chunk_compress_factor: Int
        let latent_dim: Int
    }
    
    let ae: AEConfig
    let ttl: TTLConfig
}

// MARK: - Voice STStyle Data Structure

struct STVoiceStyleData: Codable {
    struct StyleComponent: Codable {
        let data: [[[Float]]]
        let dims: [Int]
        let type: String
    }
    
    let style_ttl: StyleComponent
    let style_dp: StyleComponent
}

// MARK: - Unicode Text Processor

class STUnicodeProcessor {
    let indexer: [Int64]
    
    init(unicodeIndexerPath: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: unicodeIndexerPath))
        self.indexer = try JSONDecoder().decode([Int64].self, from: data)
    }
    
    func call(_ textList: [String], _ langList: [String]) -> (textIds: [[Int64]], textMask: [[[Float]]]) {
        var processedTexts = [String]()
        for (i, text) in textList.enumerated() {
            processedTexts.append(STPreprocessText(text, lang: langList[i]))
        }
        
        // Use unicodeScalars.count for correct length after NFKD decomposition
        var textIdsLengths = [Int]()
        for text in processedTexts {
            textIdsLengths.append(text.unicodeScalars.count)
        }
        
        let maxLen = textIdsLengths.max() ?? 0
        
        var textIds = [[Int64]]()
        for text in processedTexts {
            var row = Array(repeating: Int64(0), count: maxLen)
            let unicodeValues = Array(text.unicodeScalars.map { Int($0.value) })
            for (j, val) in unicodeValues.enumerated() {
                if val < indexer.count {
                    row[j] = indexer[val]
                } else {
                    row[j] = -1
                }
            }
            textIds.append(row)
        }
        
        let textMask = STGetTextMask(textIdsLengths)
        return (textIds, textMask)
    }
}

func STPreprocessText(_ text: String, lang: String) -> String {
    // Use NFKD (decomposed) for proper Hangul Jamo decomposition
    var text = text.decomposedStringWithCompatibilityMapping

    // Remove emojis (wide Unicode range)
    // Swift NSRegularExpression doesn't support Unicode escapes above \uFFFF
    // Use character filtering instead
    text = text.unicodeScalars.filter { scalar in
        let value = scalar.value
        return !((value >= 0x1F600 && value <= 0x1F64F) ||
                 (value >= 0x1F300 && value <= 0x1F5FF) ||
                 (value >= 0x1F680 && value <= 0x1F6FF) ||
                 (value >= 0x1F700 && value <= 0x1F77F) ||
                 (value >= 0x1F780 && value <= 0x1F7FF) ||
                 (value >= 0x1F800 && value <= 0x1F8FF) ||
                 (value >= 0x1F900 && value <= 0x1F9FF) ||
                 (value >= 0x1FA00 && value <= 0x1FA6F) ||
                 (value >= 0x1FA70 && value <= 0x1FAFF) ||
                 (value >= 0x2600 && value <= 0x26FF) ||
                 (value >= 0x2700 && value <= 0x27BF) ||
                 (value >= 0x1F1E6 && value <= 0x1F1FF))
    }.map { String($0) }.joined()

    // Replace various dashes and symbols
    let replacements: [String: String] = [
        "–": "-",      // en dash
        "‑": "-",      // non-breaking hyphen
        "—": "-",      // em dash
        "_": " ",      // underscore
        "\u{201C}": "\"",     // left double quote
        "\u{201D}": "\"",     // right double quote
        "\u{2018}": "'",      // left single quote
        "\u{2019}": "'",      // right single quote
        "´": "'",      // acute accent
        "`": "'",      // grave accent
        "[": " ",      // left bracket
        "]": " ",      // right bracket
        "|": " ",      // vertical bar
        "/": " ",      // slash
        "#": " ",      // hash
        "→": " ",      // right arrow
        "←": " ",      // left arrow
    ]

    for (old, new) in replacements {
        text = text.replacingOccurrences(of: old, with: new)
    }

    // Remove special symbols
    let specialSymbols = ["♥", "☆", "♡", "©", "\\"]
    for symbol in specialSymbols {
        text = text.replacingOccurrences(of: symbol, with: "")
    }

    // Replace known expressions
    let exprReplacements: [String: String] = [
        "@": " at ",
        "e.g.,": "for example, ",
        "i.e.,": "that is, ",
    ]

    for (old, new) in exprReplacements {
        text = text.replacingOccurrences(of: old, with: new)
    }

    // Fix spacing around punctuation
    text = text.replacingOccurrences(of: " ,", with: ",")
    text = text.replacingOccurrences(of: " .", with: ".")
    text = text.replacingOccurrences(of: " !", with: "!")
    text = text.replacingOccurrences(of: " ?", with: "?")
    text = text.replacingOccurrences(of: " ;", with: ";")
    text = text.replacingOccurrences(of: " :", with: ":")
    text = text.replacingOccurrences(of: " '", with: "'")

    // Remove duplicate quotes
    while text.contains("\"\"") {
        text = text.replacingOccurrences(of: "\"\"", with: "\"")
    }
    while text.contains("''") {
        text = text.replacingOccurrences(of: "''", with: "'")
    }
    while text.contains("``") {
        text = text.replacingOccurrences(of: "``", with: "`")
    }

    // Remove extra spaces
    let whitespacePattern = try! NSRegularExpression(pattern: "\\s+")
    let whitespaceRange = NSRange(text.startIndex..., in: text)
    text = whitespacePattern.stringByReplacingMatches(in: text, range: whitespaceRange, withTemplate: " ")
    text = text.trimmingCharacters(in: .whitespacesAndNewlines)

    // If text doesn't end with punctuation, quotes, or closing brackets, add a period
    if !text.isEmpty {
        let punctPattern = try! NSRegularExpression(pattern: "[.!?;:,'\"\\u201C\\u201D\\u2018\\u2019)\\]}…。」』】〉》›»]$")
        let punctRange = NSRange(text.startIndex..., in: text)
        if punctPattern.firstMatch(in: text, range: punctRange) == nil {
            text += "."
        }
    }

    // Validate language
    guard STIsValidLang(lang) else {
        fatalError("Invalid language: \(lang). Available: \(STAVAILABLE_LANGS.joined(separator: ", "))")
    }

    // Wrap text with language tags
    text = "<\(lang)>\(text)</\(lang)>"

    return text
}

func STLengthToMask(_ lengths: [Int], maxLen: Int? = nil) -> [[[Float]]] {
    let actualMaxLen = maxLen ?? (lengths.max() ?? 0)
    
    var mask = [[[Float]]]()
    for len in lengths {
        var row = Array(repeating: Float(0.0), count: actualMaxLen)
        for j in 0..<min(len, actualMaxLen) {
            row[j] = 1.0
        }
        mask.append([row])
    }
    return mask
}

func STGetTextMask(_ textIdsLengths: [Int]) -> [[[Float]]] {
    let maxLen = textIdsLengths.max() ?? 0
    return STLengthToMask(textIdsLengths, maxLen: maxLen)
}

func STSampleNoisyLatent(duration: [Float], sampleRate: Int, baseChunkSize: Int, chunkCompress: Int, latentDim: Int) -> (noisyLatent: [[[Float]]], latentMask: [[[Float]]]) {
    let bsz = duration.count
    let maxDur = duration.max() ?? 0.0
    
    let wavLenMax = Int(maxDur * Float(sampleRate))
    var wavLengths = [Int]()
    for d in duration {
        wavLengths.append(Int(d * Float(sampleRate)))
    }
    
    let chunkSize = baseChunkSize * chunkCompress
    let latentLen = (wavLenMax + chunkSize - 1) / chunkSize
    let latentDimVal = latentDim * chunkCompress
    
    var noisyLatent = [[[Float]]]()
    for _ in 0..<bsz {
        var batch = [[Float]]()
        for _ in 0..<latentDimVal {
            var row = [Float]()
            for _ in 0..<latentLen {
                // Box-Muller transform
                let u1 = Float.random(in: 0.0001...1.0)
                let u2 = Float.random(in: 0.0...1.0)
                let val = sqrt(-2.0 * log(u1)) * cos(2.0 * Float.pi * u2)
                row.append(val)
            }
            batch.append(row)
        }
        noisyLatent.append(batch)
    }
    
    var latentLengths = [Int]()
    for len in wavLengths {
        latentLengths.append((len + chunkSize - 1) / chunkSize)
    }
    
    let latentMask = STLengthToMask(latentLengths, maxLen: latentLen)
    
    // Apply mask
    for b in 0..<bsz {
        for d in 0..<latentDimVal {
            for t in 0..<latentLen {
                noisyLatent[b][d][t] *= latentMask[b][0][t]
            }
        }
    }
    
    return (noisyLatent, latentMask)
}

func STGetLatentMask(_ wavLengths: [Int64], _ cfgs: STConfig) -> [[[Float]]] {
    let baseChunkSize = cfgs.ae.base_chunk_size
    let chunkCompressFactor = cfgs.ttl.chunk_compress_factor
    let latentSize = baseChunkSize * chunkCompressFactor
    
    var latentLengths = [Int]()
    for len in wavLengths {
        latentLengths.append((Int(len) + latentSize - 1) / latentSize)
    }
    
    let maxLen = latentLengths.max() ?? 0
    return STLengthToMask(latentLengths, maxLen: maxLen)
}

// MARK: - WAV File I/O

func STWriteWavFile(_ filename: String, _ audioData: [Float], _ sampleRate: Int) throws {
    let url = URL(fileURLWithPath: filename)
    
    // Convert float to int16
    let int16Data = audioData.map { sample -> Int16 in
        let clamped = max(-1.0, min(1.0, sample))
        return Int16(clamped * 32767.0)
    }
    
    // Create WAV header
    let numChannels: UInt16 = 1
    let bitsPerSample: UInt16 = 16
    let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample) / 8
    let blockAlign = numChannels * bitsPerSample / 8
    let dataSize = UInt32(int16Data.count * 2)
    
    var data = Data()
    
    // RIFF chunk
    data.append("RIFF".data(using: .ascii)!)
    withUnsafeBytes(of: UInt32(36 + dataSize).littleEndian) { data.append(contentsOf: $0) }
    data.append("WAVE".data(using: .ascii)!)
    
    // fmt chunk
    data.append("fmt ".data(using: .ascii)!)
    withUnsafeBytes(of: UInt32(16).littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt16(1).littleEndian) { data.append(contentsOf: $0) } // PCM
    withUnsafeBytes(of: numChannels.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: byteRate.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: blockAlign.littleEndian) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: bitsPerSample.littleEndian) { data.append(contentsOf: $0) }
    
    // data chunk
    data.append("data".data(using: .ascii)!)
    withUnsafeBytes(of: dataSize.littleEndian) { data.append(contentsOf: $0) }
    
    // audio data
    int16Data.withUnsafeBytes { data.append(contentsOf: $0) }
    
    try data.write(to: url)
}

// MARK: - Text Chunking

let ST_MAX_CHUNK_LENGTH = 300
let ST_ABBREVIATIONS = [
    "Dr.", "Mr.", "Mrs.", "Ms.", "Prof.", "Sr.", "Jr.",
    "St.", "Ave.", "Rd.", "Blvd.", "Dept.", "Inc.", "Ltd.",
    "Co.", "Corp.", "etc.", "vs.", "i.e.", "e.g.", "Ph.D."
]

func STChunkText(_ text: String, maxLen: Int = 0) -> [String] {
    let actualMaxLen = maxLen > 0 ? maxLen : ST_MAX_CHUNK_LENGTH
    let trimmedText = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
    
    if trimmedText.isEmpty {
        return [""]
    }
    
    // Split by paragraphs using regex
    let paraPattern = try! NSRegularExpression(pattern: "\\n\\s*\\n")
    let paraRange = NSRange(trimmedText.startIndex..., in: trimmedText)
    var paragraphs = [String]()
    var lastEnd = trimmedText.startIndex
    
    paraPattern.enumerateMatches(in: trimmedText, range: paraRange) { match, _, _ in
        if let match = match, let range = Range(match.range, in: trimmedText) {
            paragraphs.append(String(trimmedText[lastEnd..<range.lowerBound]))
            lastEnd = range.upperBound
        }
    }
    if lastEnd < trimmedText.endIndex {
        paragraphs.append(String(trimmedText[lastEnd...]))
    }
    if paragraphs.isEmpty {
        paragraphs = [trimmedText]
    }
    
    var chunks = [String]()
    
    for para in paragraphs {
        let trimmedPara = para.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        if trimmedPara.isEmpty {
            continue
        }
        
        if trimmedPara.count <= actualMaxLen {
            chunks.append(trimmedPara)
            continue
        }
        
        // Split by sentences
        let sentences = STSplitSentences(trimmedPara)
        var current = ""
        var currentLen = 0
        
        for sentence in sentences {
            let trimmedSentence = sentence.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            if trimmedSentence.isEmpty {
                continue
            }
            
            let sentenceLen = trimmedSentence.count
            if sentenceLen > actualMaxLen {
                // If sentence is longer than maxLen, split by comma or space
                if !current.isEmpty {
                    chunks.append(current.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines))
                    current = ""
                    currentLen = 0
                }
                
                // Try splitting by comma
                let parts = trimmedSentence.components(separatedBy: ",")
                for part in parts {
                    let trimmedPart = part.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
                    if trimmedPart.isEmpty {
                        continue
                    }
                    
                    let partLen = trimmedPart.count
                    if partLen > actualMaxLen {
                        // Split by space as last resort
                        let words = trimmedPart.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }
                        var wordChunk = ""
                        var wordChunkLen = 0
                        
                        for word in words {
                            let wordLen = word.count
                            if wordChunkLen + wordLen + 1 > actualMaxLen && !wordChunk.isEmpty {
                                chunks.append(wordChunk.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines))
                                wordChunk = ""
                                wordChunkLen = 0
                            }
                            
                            if !wordChunk.isEmpty {
                                wordChunk += " "
                                wordChunkLen += 1
                            }
                            wordChunk += word
                            wordChunkLen += wordLen
                        }
                        
                        if !wordChunk.isEmpty {
                            chunks.append(wordChunk.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines))
                        }
                    } else {
                        if currentLen + partLen + 1 > actualMaxLen && !current.isEmpty {
                            chunks.append(current.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines))
                            current = ""
                            currentLen = 0
                        }
                        
                        if !current.isEmpty {
                            current += ", "
                            currentLen += 2
                        }
                        current += trimmedPart
                        currentLen += partLen
                    }
                }
                continue
            }
            
            if currentLen + sentenceLen + 1 > actualMaxLen && !current.isEmpty {
                chunks.append(current.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines))
                current = ""
                currentLen = 0
            }
            
            if !current.isEmpty {
                current += " "
                currentLen += 1
            }
            current += trimmedSentence
            currentLen += sentenceLen
        }
        
        if !current.isEmpty {
            chunks.append(current.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines))
        }
    }
    
    return chunks.isEmpty ? [""] : chunks
}

func STSplitSentences(_ text: String) -> [String] {
    // Swift's regex doesn't support lookbehind reliably, so we use a simpler approach
    // Split on sentence boundaries and then check if they're abbreviations
    let regex = try! NSRegularExpression(pattern: "([.!?])\\s+")
    let range = NSRange(text.startIndex..., in: text)
    
    // Find all matches
    let matches = regex.matches(in: text, range: range)
    if matches.isEmpty {
        return [text]
    }
    
    var sentences = [String]()
    var lastEnd = text.startIndex
    
    for match in matches {
        guard let matchRange = Range(match.range, in: text) else { continue }
        
        // Get the text before the punctuation
        let beforePunc = String(text[lastEnd..<matchRange.lowerBound])
        
        // Get the punctuation character
        let puncRange = Range(NSRange(location: match.range.location, length: 1), in: text)!
        let punc = String(text[puncRange])
        
        // Check if this ends with an abbreviation
        var isAbbrev = false
        let combined = beforePunc.trimmingCharacters(in: CharacterSet.whitespaces) + punc
        for abbrev in ST_ABBREVIATIONS {
            if combined.hasSuffix(abbrev) {
                isAbbrev = true
                break
            }
        }
        
        if !isAbbrev {
            // This is a real sentence boundary
            sentences.append(String(text[lastEnd..<matchRange.upperBound]))
            lastEnd = matchRange.upperBound
        }
    }
    
    // Add the remaining text
    if lastEnd < text.endIndex {
        sentences.append(String(text[lastEnd...]))
    }
    
    return sentences.isEmpty ? [text] : sentences
}

// MARK: - Utility Functions

func STTimer<T>(_ name: String, _ f: () throws -> T) rethrows -> T {
    let start = Date()
    print("\(name)...")
    let result = try f()
    let elapsed = Date().timeIntervalSince(start)
    print(String(format: "  -> %@ completed in %.2f sec", name, elapsed))
    return result
}

func STSanitizeFilename(_ text: String, maxLen: Int) -> String {
    let truncated = text.count > maxLen ? String(text.prefix(maxLen)) : text
    return truncated.map { char in
        if char.isLetter || char.isNumber {
            return char
        } else {
            return Character("_")
        }
    }.map(String.init).joined()
}

func STLoadCfgs(_ onnxDir: String) throws -> STConfig {
    let cfgPath = "\(onnxDir)/tts.json"
    let data = try Data(contentsOf: URL(fileURLWithPath: cfgPath))
    let config = try JSONDecoder().decode(STConfig.self, from: data)
    return config
}

// MARK: - ONNX Runtime (API en C)

/// Envoltura mínima de la API en C de ONNX Runtime (el binario oficial para iOS es una librería en C).
final class STOrt {
    let api: UnsafePointer<OrtApi>
    private(set) var env: OpaquePointer?
    private(set) var memoria: OpaquePointer?

    init() throws {
        guard let a = OrtGetApiBase().pointee.GetApi!(UInt32(ORT_API_VERSION)) else { throw STError("ONNX Runtime no está disponible") }
        api = a
        try comprobar(api.pointee.CreateEnv!(ORT_LOGGING_LEVEL_WARNING, "spacemusic", &env))
        try comprobar(api.pointee.CreateCpuMemoryInfo!(OrtArenaAllocator, OrtMemTypeDefault, &memoria))
    }

    deinit {
        if let m = memoria { api.pointee.ReleaseMemoryInfo!(m) }
        if let e = env { api.pointee.ReleaseEnv!(e) }
    }

    func comprobar(_ estado: OpaquePointer?) throws {
        guard let estado else { return }
        let msg = String(cString: api.pointee.GetErrorMessage!(estado)!)
        api.pointee.ReleaseStatus!(estado)
        throw STError(msg)
    }

    func sesion(_ ruta: String, hilos: Int32 = 2) throws -> STSesion {
        var opciones: OpaquePointer?
        try comprobar(api.pointee.CreateSessionOptions!(&opciones))
        defer { if let o = opciones { api.pointee.ReleaseSessionOptions!(o) } }
        try comprobar(api.pointee.SetIntraOpNumThreads!(opciones, hilos))
        try comprobar(api.pointee.SetSessionGraphOptimizationLevel!(opciones, ORT_ENABLE_ALL))
        var s: OpaquePointer?
        try comprobar(api.pointee.CreateSession!(env, ruta, opciones, &s))
        return STSesion(ort: self, puntero: s!)
    }

    /// Tensor de flotantes (copia los datos; el tensor es dueño de su memoria).
    func tensor(_ datos: [Float], _ forma: [Int]) throws -> STTensor {
        try tensorCrudo(datos.withUnsafeBytes { Data($0) }, forma, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT)
    }

    func tensor(_ datos: [Int64], _ forma: [Int]) throws -> STTensor {
        try tensorCrudo(datos.withUnsafeBytes { Data($0) }, forma, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64)
    }

    private func tensorCrudo(_ bytes: Data, _ forma: [Int], _ tipo: ONNXTensorElementDataType) throws -> STTensor {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(1, bytes.count), alignment: 16)
        bytes.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        let dims = forma.map { Int64($0) }
        var valor: OpaquePointer?
        let estado = dims.withUnsafeBufferPointer { d in
            api.pointee.CreateTensorWithDataAsOrtValue!(memoria, buffer, bytes.count, d.baseAddress, dims.count, tipo, &valor)
        }
        do { try comprobar(estado) } catch { buffer.deallocate(); throw error }
        return STTensor(ort: self, valor: valor!, buffer: buffer)
    }
}

struct STError: LocalizedError {
    let mensaje: String
    init(_ m: String) { mensaje = m }
    var errorDescription: String? { mensaje }
}

/// Un valor de ONNX Runtime (entrada o salida). Libera el valor y su memoria propia al soltarse.
final class STTensor {
    let ort: STOrt
    let valor: OpaquePointer
    private let buffer: UnsafeMutableRawPointer?

    init(ort: STOrt, valor: OpaquePointer, buffer: UnsafeMutableRawPointer?) {
        self.ort = ort; self.valor = valor; self.buffer = buffer
    }
    deinit {
        ort.api.pointee.ReleaseValue!(valor)
        buffer?.deallocate()
    }

    func forma() throws -> [Int] {
        var info: OpaquePointer?
        try ort.comprobar(ort.api.pointee.GetTensorTypeAndShape!(valor, &info))
        defer { ort.api.pointee.ReleaseTensorTypeAndShapeInfo!(info) }
        var n = 0
        try ort.comprobar(ort.api.pointee.GetDimensionsCount!(info, &n))
        var dims = [Int64](repeating: 0, count: n)
        try dims.withUnsafeMutableBufferPointer { b in try ort.comprobar(ort.api.pointee.GetDimensions!(info, b.baseAddress, n)) }
        return dims.map { Int($0) }
    }

    func flotantes() throws -> [Float] {
        let cuenta = try forma().reduce(1, *)
        var p: UnsafeMutableRawPointer?
        try ort.comprobar(ort.api.pointee.GetTensorMutableData!(valor, &p))
        guard let p else { return [] }
        return Array(UnsafeBufferPointer(start: p.assumingMemoryBound(to: Float.self), count: cuenta))
    }
}

final class STSesion {
    let ort: STOrt
    let puntero: OpaquePointer
    init(ort: STOrt, puntero: OpaquePointer) { self.ort = ort; self.puntero = puntero }
    deinit { ort.api.pointee.ReleaseSession!(puntero) }

    /// Ejecuta el modelo con entradas por nombre y devuelve las salidas pedidas.
    func run(_ entradas: [String: STTensor], _ salidas: [String]) throws -> [String: STTensor] {
        let nombresE = Array(entradas.keys)
        let valoresE: [OpaquePointer?] = nombresE.map { entradas[$0]!.valor }
        var valoresS = [OpaquePointer?](repeating: nil, count: salidas.count)
        let cE = nombresE.map { strdup($0) }, cS = salidas.map { strdup($0) }
        defer { cE.forEach { free($0) }; cS.forEach { free($0) } }
        let estado: OpaquePointer? = cE.map { $0.map { UnsafePointer<CChar>($0) } }.withUnsafeBufferPointer { ne in
            valoresE.withUnsafeBufferPointer { ve in
                cS.map { $0.map { UnsafePointer<CChar>($0) } }.withUnsafeBufferPointer { ns in
                    valoresS.withUnsafeMutableBufferPointer { vs in
                        ort.api.pointee.Run!(puntero, nil, ne.baseAddress, ve.baseAddress, nombresE.count, ns.baseAddress, salidas.count, vs.baseAddress)
                    }
                }
            }
        }
        try ort.comprobar(estado)
        var r: [String: STTensor] = [:]
        for (i, n) in salidas.enumerated() { if let v = valoresS[i] { r[n] = STTensor(ort: ort, valor: v, buffer: nil) } }
        return r
    }
}

struct STStyle {
    let ttl: [Float]; let ttlForma: [Int]
    let dp: [Float]; let dpForma: [Int]
}

final class STTextToSpeech {
    let cfgs: STConfig
    let textProcessor: STUnicodeProcessor
    let ort: STOrt
    let dp: STSesion, textEnc: STSesion, vectorEst: STSesion, vocoder: STSesion
    let sampleRate: Int

    init(dir: String) throws {
        ort = try STOrt()
        cfgs = try STLoadCfgs(dir)
        textProcessor = try STUnicodeProcessor(unicodeIndexerPath: dir + "/unicode_indexer.json")
        dp = try ort.sesion(dir + "/duration_predictor.onnx")
        textEnc = try ort.sesion(dir + "/text_encoder.onnx")
        vectorEst = try ort.sesion(dir + "/vector_estimator.onnx")
        vocoder = try ort.sesion(dir + "/vocoder.onnx")
        sampleRate = cfgs.ae.sample_rate
    }

    private func infer(_ texto: String, _ lang: String, _ style: STStyle, _ totalStep: Int, speed: Float) throws -> (wav: [Float], duration: Float) {
        let (textIds, textMask) = textProcessor.call([texto], [lang])
        let ids = try ort.tensor(textIds.flatMap { $0 }, [1, textIds[0].count])
        let mask = try ort.tensor(textMask.flatMap { $0.flatMap { $0 } }, [1, 1, textMask[0][0].count])
        let styleTtl = try ort.tensor(style.ttl, style.ttlForma)
        let styleDp = try ort.tensor(style.dp, style.dpForma)

        var duration = try dp.run(["text_ids": ids, "style_dp": styleDp, "text_mask": mask], ["duration"])["duration"]!.flotantes()
        for i in 0..<duration.count { duration[i] /= speed }
        guard let textEmb = try textEnc.run(["text_ids": ids, "style_ttl": styleTtl, "text_mask": mask], ["text_emb"])["text_emb"] else { throw STError("Sin text_emb") }

        var (xt, latentMask) = STSampleNoisyLatent(duration: duration, sampleRate: sampleRate, baseChunkSize: cfgs.ae.base_chunk_size,
                                                   chunkCompress: cfgs.ttl.chunk_compress_factor, latentDim: cfgs.ttl.latent_dim)
        let dimLat = xt[0].count, largo = xt[0][0].count
        let maskLat = try ort.tensor(latentMask.flatMap { $0.flatMap { $0 } }, [1, 1, latentMask[0][0].count])
        let total = try ort.tensor([Float(totalStep)], [1])
        var plano = xt.flatMap { $0.flatMap { $0 } }
        for paso in 0..<totalStep {
            let actual = try ort.tensor([Float(paso)], [1])
            let x = try ort.tensor(plano, [1, dimLat, largo])
            plano = try vectorEst.run(["noisy_latent": x, "text_emb": textEmb, "style_ttl": styleTtl, "latent_mask": maskLat,
                                       "text_mask": mask, "current_step": actual, "total_step": total], ["denoised_latent"])["denoised_latent"]!.flotantes()
        }
        xt = []
        let fin = try ort.tensor(plano, [1, dimLat, largo])
        let wav = try vocoder.run(["latent": fin], ["wav_tts"])["wav_tts"]!.flotantes()
        return (wav, duration[0])
    }

    func call(_ text: String, _ lang: String, _ style: STStyle, _ totalStep: Int, speed: Float = 1.05, silenceDuration: Float = 0.3) throws -> (wav: [Float], duration: Float) {
        let chunks = STChunkText(text, maxLen: 300)
        var wavCat = [Float](), durCat: Float = 0
        for (i, chunk) in chunks.enumerated() {
            let r = try infer(chunk, lang, style, totalStep, speed: speed)
            let trozo = Array(r.wav.prefix(Int(Float(sampleRate) * r.duration)))
            if i > 0 { wavCat.append(contentsOf: [Float](repeating: 0, count: Int(silenceDuration * Float(sampleRate)))); durCat += silenceDuration }
            wavCat.append(contentsOf: trozo); durCat += r.duration
        }
        return (wavCat, durCat)
    }
}

/// Estilo de voz (F1…F5) desde su JSON.
func STLoadVoiceStyle(_ ruta: String) throws -> STStyle {
    let d = try JSONDecoder().decode(STVoiceStyleData.self, from: Data(contentsOf: URL(fileURLWithPath: ruta)))
    let ttl = d.style_ttl.data.flatMap { $0.flatMap { $0 } }
    let dp = d.style_dp.data.flatMap { $0.flatMap { $0 } }
    return STStyle(ttl: ttl, ttlForma: [1, d.style_ttl.dims[1], d.style_ttl.dims[2]], dp: dp, dpForma: [1, d.style_dp.dims[1], d.style_dp.dims[2]])
}
