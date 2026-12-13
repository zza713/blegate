import Foundation

/// 十六进制字符串与 Data 之间的转换（与安卓版 Hex.kt 行为一致）。
enum Hex {

    /// 解析 "01 00" / "0100" / "01:00" / "01-00" 这类写法；格式不对返回 nil。
    static func parse(_ text: String) -> Data? {
        let clean = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard !clean.isEmpty, clean.count % 2 == 0 else { return nil }
        guard clean.allSatisfy({ $0.isHexDigit }) else { return nil }

        var data = Data(capacity: clean.count / 2)
        var index = clean.startIndex
        while index < clean.endIndex {
            guard let next = clean.index(index, offsetBy: 2, limitedBy: clean.endIndex),
                  let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    /// 带空格的十六进制，如 "01 00"（日志里用）。
    static func format(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// 不带空格的十六进制，如 "0100"（广播数据比对用）。
    static func compact(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    static func isValid(_ text: String) -> Bool { parse(text) != nil }

    /// 只去掉分隔符并转大写，用于前缀比对，不做奇偶校验。
    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
    }
}
