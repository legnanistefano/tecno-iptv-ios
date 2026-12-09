import Foundation

/// Decodifica "tollerante" per i server Xtream Codes.
///
/// I pannelli Xtream sono notoriamente incoerenti: lo stesso campo può arrivare
/// come numero o come stringa (`"stream_id": 123` oppure `"stream_id": "123"`),
/// i booleani come `1`/`"1"`/`true`, le date come epoch-stringa o `"null"`.
/// Questi helper evitano i crash da type-mismatch che affliggono i client ingenui.
extension KeyedDecodingContainer {

    /// Int da Int, String, Double o Bool. `nil` se mancante o non convertibile.
    func flexInt(_ key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return flexSafeInt(v) }
        if let v = try? decodeIfPresent(Bool.self, forKey: key) { return v ? 1 : 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.lowercased() == "null" { return nil }
            if let i = Int(t) { return i }
            if let d = Double(t) { return flexSafeInt(d) }
        }
        return nil
    }

    /// String da String, Int, Double o Bool. `nil` se mancante o `"null"`.
    func flexString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            if s.lowercased() == "null" { return nil }
            return s
        }
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return String(v) }
        if let v = try? decodeIfPresent(Double.self, forKey: key) {
            return (v.isFinite && abs(v) < 9.0e18 && v == v.rounded()) ? String(Int(v)) : String(v)
        }
        if let v = try? decodeIfPresent(Bool.self, forKey: key) { return v ? "1" : "0" }
        return nil
    }

    /// Bool da Bool, Int (`1`/`0`) o String (`"1"`, `"true"`, `"yes"`).
    func flexBool(_ key: Key, default def: Bool = false) -> Bool {
        if let v = try? decodeIfPresent(Bool.self, forKey: key) { return v }
        if let v = flexInt(key) { return v != 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            let t = s.lowercased()
            return t == "1" || t == "true" || t == "yes"
        }
        return def
    }

    /// Date da epoch Unix (secondi) presente come Int o String. `"null"`/0 → `nil`.
    func flexEpochDate(_ key: Key) -> Date? {
        guard let secs = flexInt(key), secs > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(secs))
    }
}

/// Int(Double) va in crash con "nan", "inf" o numeri oltre Int.max: qui diventano `nil`.
private func flexSafeInt(_ d: Double) -> Int? {
    guard d.isFinite, abs(d) < 9.0e18 else { return nil }
    return Int(d)
}

/// Decodifica Base64 → stringa UTF-8 (titoli/descrizioni EPG di Xtream).
public func xtreamDecodeBase64(_ s: String?) -> String {
    guard let s = s, !s.isEmpty else { return "" }
    if let data = Data(base64Encoded: s, options: [.ignoreUnknownCharacters]),
       let text = String(data: data, encoding: .utf8) {
        return text
    }
    return s // non era Base64: restituisci com'è
}
