# Changelog

## 26.35

### Fixed

- `try`, `catch` and `finally` are highlighted like the `end` that closes them. They were a different colour from their own `end` in most themes.
- `..`, `...` and `..=` are highlighted as operators. Each dot was painted as punctuation.
- A float such as `1.5` is one number. It was an integer, a dot and another integer.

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
