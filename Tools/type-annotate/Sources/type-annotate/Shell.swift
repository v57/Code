import Foundation

/// Splits a command line as a POSIX shell would: backslash escapes, single and double quotes.
func shellWords(_ line: Substring) -> [String] {
  var words: [String] = []
  var word = ""
  var inWord = false
  var quote: Character?
  var escaped = false
  for c in line {
    if escaped {
      word.append(c)
      escaped = false
      inWord = true
      continue
    }
    if let q = quote {
      if c == q {
        quote = nil
      } else if c == "\\" && q == "\"" {
        escaped = true
      } else {
        word.append(c)
      }
      continue
    }
    switch c {
    case "\\":
      escaped = true
    case "'", "\"":
      quote = c
      inWord = true
    case " ", "\t", "\n", "\r":
      if inWord {
        words.append(word)
        word = ""
        inWord = false
      }
    default:
      word.append(c)
      inWord = true
    }
  }
  if inWord { words.append(word) }
  return words
}

struct ProcessResult {
  var status: Int32
  var stdout: Data
  var stderr: Data
  var stderrText: String { String(decoding: stderr, as: UTF8.self) }
  var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
}

/// Runs a program to its end. Output goes through files, not pipes, so a large AST dump can't fill a pipe and stall.
func run(_ executable: String, _ arguments: [String], in directory: String? = nil, input: String? = nil)
  throws -> ProcessResult
{
  let temp = FileManager.default.temporaryDirectory.appendingPathComponent("type-annotate-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: temp) }
  let out = temp.appendingPathComponent("out")
  let err = temp.appendingPathComponent("err")
  FileManager.default.createFile(atPath: out.path, contents: nil)
  FileManager.default.createFile(atPath: err.path, contents: nil)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
  let outHandle = try FileHandle(forWritingTo: out)
  let errHandle = try FileHandle(forWritingTo: err)
  process.standardOutput = outHandle
  process.standardError = errHandle
  if let input {
    let inFile = temp.appendingPathComponent("in")
    try input.write(to: inFile, atomically: true, encoding: .utf8)
    process.standardInput = try FileHandle(forReadingFrom: inFile)
  } else {
    process.standardInput = FileHandle.nullDevice
  }
  try process.run()
  process.waitUntilExit()
  try outHandle.close()
  try errHandle.close()
  return ProcessResult(
    status: process.terminationStatus, stdout: try Data(contentsOf: out), stderr: try Data(contentsOf: err))
}

/// The path of a developer tool, as `xcrun --find` gives it.
func tool(_ name: String) throws -> String {
  let result = try run("/usr/bin/xcrun", ["--find", name])
  let path = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
  guard result.status == 0, !path.isEmpty else { throw Failure("xcrun can't find \(name)") }
  return path
}

struct Failure: Error, CustomStringConvertible {
  var description: String
  init(_ description: String) { self.description = description }
}
