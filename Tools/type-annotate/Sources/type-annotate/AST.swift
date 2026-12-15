import Foundation

/// A closure the compiler typed: where its `{` is, its type and its parameters' types (mangled).
struct ClosureNode {
  var start: Int
  var type: String?
  var params: [(name: String, type: String?, isInout: Bool)]
}

/// `let name = value` / `var name = value`: where the declaration starts and the type the compiler gave the name.
struct BindingNode {
  var start: Int
  var name: String
  var type: String?
}

/// Reads the closures and simple bindings out of a `-dump-ast-format json` dump. Offsets are byte offsets in the
/// buffer the node is from: nodes from macro expansions carry offsets into their own buffers, so a node is only taken
/// once the source text at its offset is what it says (see Edits).
func readAST(_ data: Data) throws -> (closures: [ClosureNode], bindings: [BindingNode]) {
  let root = try JSONSerialization.jsonObject(with: data)
  var closures: [Int: ClosureNode] = [:]
  var bindings: [Int: BindingNode] = [:]
  // iterative: SwiftUI modifier chains nest deep, deeper than a thread's stack likes
  var stack: [Any] = [root]
  while let node = stack.popLast() {
    if let list = node as? [Any] {
      stack.append(contentsOf: list)
      continue
    }
    guard let dict = node as? [String: Any] else { continue }
    switch dict["_kind"] as? String {
    case "closure_expr":
      if let start = startOffset(dict), closures[start] == nil {
        let list = (dict["params"] as? [String: Any])?["params"] as? [[String: Any]] ?? []
        let params = list.map { p in
          (name: declName(p["name"]) ?? "_", type: p["interface_type"] as? String, isInout: p["inout"] as? Bool ?? false)
        }
        closures[start] = ClosureNode(start: start, type: dict["type"] as? String, params: params)
      }
    case "pattern_binding_decl":
      if let start = startOffset(dict), bindings[start] == nil,
        let entries = dict["pattern_entries"] as? [[String: Any]], entries.count == 1,
        let pattern = entries[0]["pattern"] as? [String: Any], pattern["_kind"] as? String == "pattern_named",
        pattern["implicit"] as? Bool != true, entries[0]["original_init"] != nil,
        let name = declName(pattern["name"])
      {
        bindings[start] = BindingNode(start: start, name: name, type: pattern["type"] as? String)
      }
    default: break
    }
    for value in dict.values where value is [Any] || value is [String: Any] { stack.append(value) }
  }
  return (closures.values.sorted { $0.start < $1.start }, bindings.values.sorted { $0.start < $1.start })
}

private func startOffset(_ dict: [String: Any]) -> Int? {
  (dict["range"] as? [String: Any])?["start"] as? Int
}

private func declName(_ value: Any?) -> String? {
  if let s = value as? String { return s }
  guard let dict = value as? [String: Any] else { return nil }
  if let base = dict["base_name"] as? [String: Any] { return base["name"] as? String }
  return dict["base_name"] as? String
}
