# type-annotate

Rewrites Swift code so the type checker has less to solve, and keeps a rewrite only where it measurably helped.

```
swift build -c release --scratch-path <build folder>
type-annotate --log <xcodebuild output> --module Vijo [--dry-run] [--kinds onChange,closure,binding] [files…]
```

`--log` is xcodebuild's normal output (not `-quiet`) of a build of the module: the tool takes the module's
`swiftc` command from it and asks the driver (`-###`) for the frontend job that type-checks one file. The build
folder must still be there, its modules are imported. Types come from the compiler's own typed AST
(`-dump-ast -dump-ast-format json`, mangled types demangled with `swift-demangle`), not from a guess.

## How a change is judged

Each file is type-checked before and after with `-debug-time-expression-type-checking`, and the tool counts how
many times the file's expressions were checked. That count is the same on an idle and a busy machine, unlike the
times (the same body took 6.8 s idle and 19 s during a build). A file is kept only if the count went down; edits on
lines that stop compiling are dropped.

## What helped and what didn't (Vijo, December 2026)

- **onChange** (default): `.onChange(of: x) { … }` → `{ _, _ in … }`. SwiftUI has the action with no parameters and
  with old and new value; a closure without a parameter list fits both, and in a long modifier chain the solver tries
  every combination, checking each closure body again each time. MediaSendScreen.body: 48,655 → 5,671 expression
  checks, 15.0 s → 1.4 s in a clean build. `{ () in … }` does not help: the two-parameter overload is the cheap one.
- **closure** / **binding** (opt-in): the inferred types written into closure parameters and `let`/`var`. In the
  slow body they changed nothing, and typing one `onChange` closure's parameters (`(_: CGSize?, size: CGSize?)`)
  made its line checked 120,960 times instead of 96.
- By hand, not in the tool yet: a ternary inside a modifier (`.foregroundStyle(isOn ? Color.black : .primary)`,
  `.opacity(a || b ? 0 : 1)`) is solved again in every attempt at the chain around it. The same ternary as a typed
  `let` before the chain is solved once: NewPoll's `chip` 1.25 s → 0.03 s. Spelling the implicit member out instead
  (`Color.secondaryForeground`) made it 4.2 s.

Splitting a body into properties moves its time rather than removing it; reusing typed values is what removes it.
