#!/usr/bin/env swift
// Builds LanLink/Security/SafetyCodeAlphabet.json from Unicode's Emoji 13.0
// emoji-test.txt (design item 5). The alphabet must never change after
// v2.0.0: changing it changes every safety code.
//
// Usage: swift scripts/make_alphabet.swift scripts/emoji-test-13.0.txt > LanLink/Security/SafetyCodeAlphabet.json
// Source: https://unicode.org/Public/emoji/13.0/emoji-test.txt
// (SHA-256 dbd8a566962e1d8b67f2c531ea0241b2ea791c736850a9fdb61fc8a0c62ae0ba)
//
// Rule:
// 1. fully-qualified entries only;
// 2. groups Animals & Nature, Food & Drink, Travel & Places, Activities, Objects;
// 3. drop anything that is more than one code point apart from a trailing
//    U+FE0F (this removes ZWJ sequences, skin-tone and gender modifiers,
//    flags and keycaps);
// 4. keep file order and take the first 256.
import Foundation

let keptGroups: Set<String> = ["Animals & Nature", "Food & Drink", "Travel & Places", "Activities", "Objects"]

guard CommandLine.arguments.count == 2,
      let text = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
    FileHandle.standardError.write(Data("usage: make_alphabet.swift <emoji-test.txt>\n".utf8))
    exit(1)
}

var group = ""
var alphabet: [String] = []
for rawLine in text.components(separatedBy: "\n") {
    let line = rawLine.trimmingCharacters(in: .whitespaces)
    if line.hasPrefix("# group: ") {
        group = String(line.dropFirst("# group: ".count))
        continue
    }
    guard !line.isEmpty, !line.hasPrefix("#"), keptGroups.contains(group) else { continue }
    let fields = line.components(separatedBy: ";")
    guard fields.count >= 2 else { continue }
    let status = fields[1].components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
    guard status == "fully-qualified" else { continue }
    let scalars = fields[0].split(separator: " ").compactMap { UInt32($0, radix: 16) }
    var core = scalars
    if core.last == 0xFE0F { core.removeLast() }
    guard core.count == 1 else { continue }
    var emoji = ""
    for value in scalars {
        guard let scalar = Unicode.Scalar(value) else { continue }
        emoji.unicodeScalars.append(scalar)
    }
    alphabet.append(emoji)
    if alphabet.count == 256 { break }
}

guard alphabet.count == 256, Set(alphabet).count == 256 else {
    FileHandle.standardError.write(Data("expected 256 unique emoji, got \(alphabet.count)\n".utf8))
    exit(1)
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.withoutEscapingSlashes]
let json = try encoder.encode(alphabet)
FileHandle.standardOutput.write(json)
FileHandle.standardOutput.write(Data("\n".utf8))
