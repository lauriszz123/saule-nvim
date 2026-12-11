# Changelog

## 26.38

### Added

- Highlighting for string interpolation, which Saule 26.38 adds: `"${name} has ${hp} HP"`. The code inside `${…}` is coloured as code, strings and tables in it included, and a format such as `${price:.2f}` is marked. `\${` stays text, and `[[ … ]]` strings never interpolate.

## 26.37

### Added

- Highlighting for multi-line strings, which Saule 26.37 adds: `[[ … ]]`, and `[==[ … ]==]` that ends only at its own bracket. Block comments take the same levels, `--[==[ … ]==]`.
- Indentation skips a multi-line string whole, so an `end` written inside one closes nothing.

## 26.36

### Added

- Highlighting for `const`, which Saule 26.36 adds: `const LIMIT: integer = 8`, `export const NAME = "x"`, and `const` and `static const` fields.
- `tests/editor_spec.lua` runs the plugin in a real Neovim against `saule-lsp`. It checks that the file is detected and the server starts, then diagnostics, hover, go to definition across files, references, highlights, completion, signature help, the outline, inlay hints and formatting. It then asks every request at every position, and again while the file is typed out, and none may fail. Point `SAULE_LSP_PATH` at a build to run it; without a server it says it was skipped.

## 26.35

### Fixed

- `try`, `catch` and `finally` are highlighted like the `end` that closes them. They were a different colour from their own `end` in most themes.
- `..`, `...` and `..=` are highlighted as operators. Each dot was painted as punctuation.
- A float such as `1.5` is one number. It was an integer, a dot and another integer.
- A float with an exponent (`1e9`, `1.5e-3`, `6E+23`) is one number too.
- A keyword written after a dot is highlighted as the member it is: `String.match(s, p)` and `range.end` were coloured as a `match` and an `end`, and indented the lines after them as if a block had opened or closed.
- `a < b and c > (d)` is highlighted as two comparisons, not as a call with type arguments.
- A new line after two brackets opened on one line, `HStack(children: {`, steps in one level, where `saule fmt` puts it. It stepped in one level for each bracket.
- A condition or a loop header broken across lines inside a call's brackets is indented as `saule fmt` lays it out, and so is the body after its `then` or `do`.
- A `fn` type in a parameter list (`open: fn(string, fn(string) -> nil)`), in a table's type, or as an arrow function's parameter no longer indents the next line as if it opened a block.
- A trailing block that takes parameters, `Dropdown(items) do (index: integer)`, indents its body one level.

### Added

- `tests/syntax_spec.lua` holds the syntax file to the Saule lexer on every kind of token, and `tests/run.sh` runs every suite.

## 26.32

### Added

- Highlighting for `type` and `is`, which Saule 26.32 reserves: `type Name = T` declares an alias, and `v is T` tests a type.
- A `fn` type in an alias (`type Handler = fn() -> nil`) or after `is` no longer indents the next line as if it opened a block.

## 26.20

### Security

- A project's own `target/debug/saule-lsp` is no longer run just because the project was opened. The installed toolchain is used instead, and running a project's build is now an opt-in setting.
- Relative `PATH` entries are no longer searched.

### Added

- `~/.saule/bin` is searched after `PATH`, so an editor started from a launcher finds the toolchain without any setup.
- Highlighting and indentation for `finally`, and highlighting for `byte` and `bytes`.

### Changed

- To use a checkout's build, set `vim.g.saule_use_project_build = true`.
