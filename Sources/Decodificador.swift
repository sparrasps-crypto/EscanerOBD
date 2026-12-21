import Foundation

enum Decodificador {
    static func lineas(_ r: String) -> [String] {
        r.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: " ", with: "") }
            .filter { !$0.isEmpty }
    }

    static func bytes(_ s: Substring) -> [UInt8] {
        var out: [UInt8] = []
        var i = s.startIndex
        while let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex) {
            guard let b = UInt8(s[i..<j], radix: 16) else { break }
            out.append(b)
            i = j
        }
        return out
    }

    /// Datos de una respuesta de modo 01, ej. "410C1AF8" -> [0x1A, 0xF8]
    static func pid(_ r: String, _ pid: String) -> [UInt8]? {
        for l in lineas(r) where l.hasPrefix("41" + pid) {
            return bytes(l.dropFirst(4))
        }
        return nil
    }

    /// Codigos de falla. prefijo: "43" (guardados) o "47" (pendientes)
    static func codigos(_ r: String, prefijo: String, can: Bool) -> [String] {
        var mensajes: [String] = []
        var multi = ""
        for l in lineas(r) {
            if let dosPuntos = l.firstIndex(of: ":") {
                // Trama de una respuesta larga CAN: "0:4304..." , "1:..."
                if l.hasPrefix("0:") && !multi.isEmpty { mensajes.append(multi); multi = "" }
                multi += l[l.index(after: dosPuntos)...]
            } else {
                mensajes.append(l)
            }
        }
        if !multi.isEmpty { mensajes.append(multi) }

        var codigos: [String] = []
        for m in mensajes where m.hasPrefix(prefijo) {
            var b = bytes(m.dropFirst(2))
            if can {
                guard let n = b.first else { continue }
                b = Array(b.dropFirst().prefix(Int(n) * 2))
            }
            for i in stride(from: 0, to: b.count - 1, by: 2) {
                let a = b[i], c = b[i + 1]
                if a == 0 && c == 0 { continue }
                let letra = ["P", "C", "B", "U"][Int(a >> 6)]
                let codigo = String(format: "%@%d%X%02X", letra, Int((a >> 4) & 3), Int(a & 0x0F), Int(c))
                if !codigos.contains(codigo) { codigos.append(codigo) }
            }
        }
        return codigos
    }
}
