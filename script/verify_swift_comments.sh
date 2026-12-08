#!/bin/bash
set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
swift="$(xcrun --find swift)"
host="${swift%/bin/swift}/lib/swift/host"

# 使用当前工具链的语法解析器，正确区分注释、网址、原始字符串及嵌套注释。
exec "$swift" -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" - "${1:-$root/Sources/Shoubian}" <<'SWIFT'
import Foundation
import SwiftParser
import SwiftSyntax

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var failed = false
let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, errorHandler: { url, error in
    print("\(url.path)：\(error.localizedDescription)")
    failed = true
    return false
})
var count = 0
while let file = files?.nextObject() as? URL {
    guard file.pathExtension == "swift" else { continue }
    count += 1
    let tree = Parser.parse(source: try String(contentsOf: file, encoding: .utf8))
    let locations = SourceLocationConverter(fileName: file.path, tree: tree)
    func check(_ trivia: Trivia, at start: AbsolutePosition) {
        var position = start
        for piece in trivia {
            defer { position += piece.sourceLength }
            switch piece {
            case .lineComment(let text), .docLineComment(let text), .blockComment(let text), .docBlockComment(let text):
                if text.range(of: "[A-Za-z]", options: .regularExpression) != nil,
                   text.range(of: #"\p{Han}"#, options: .regularExpression) == nil {
                    print("\(file.path):\(locations.location(for: position).line) 纯英文注释")
                    failed = true
                }
            default: break
            }
        }
    }
    for token in tree.tokens(viewMode: .sourceAccurate) {
        check(token.leadingTrivia, at: token.position)
        check(token.trailingTrivia, at: token.endPositionBeforeTrailingTrivia)
    }
}
if count == 0 { print("未找到可检查的 Swift 源文件") }
if failed || count == 0 { exit(1) }
print("已检查 \(count) 个 Swift 源文件的注释")
SWIFT
