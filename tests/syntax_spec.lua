-- The syntax file, run the way the editor runs it. From the repository root:
--
--   nvim --headless -u NONE -l tests/syntax_spec.lua
--
-- `syntax/saule.vim` is a list of patterns, and the only way to know what a
-- token is painted as is to load a buffer and ask. This needs Neovim: the
-- other specs are plain Lua, this one is not.
--
-- The first test is the one that matters most. `tests/fixtures/tokens.sau`
-- holds every kind of token the language has, and `tokens.txt` is what the
-- real lexer (`crates/saule-lexer` in the `saule` repository) makes of it. The
-- syntax file has to agree, token by token: a keyword it does not know, or a
-- number it paints in two halves, fails here and not in someone's editor.
-- Both files are copies; the originals are in `grammar/conformance/` there.

local failures, checks = 0, 0

local function fail(message)
  failures = failures + 1
  io.write("  FAIL: " .. message .. "\n")
end

local function test(name, body)
  io.write("• " .. name .. "\n")
  local before = failures
  body()
  if failures == before then
    io.write("  ok\n")
  end
end

local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("*a"):gsub("\r\n", "\n")
  file:close()
  return text
end

vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd("syntax on")

--- Put `text` in the buffer and paint it.
local function load(text)
  local lines = vim.split(text, "\n", { plain = true })
  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.cmd("syntax clear")
  vim.b.current_syntax = nil
  vim.cmd("runtime syntax/saule.vim")
  vim.cmd("syntax sync fromstart")
end

--- The syntax group painting the byte at 1-based `line`, `col`.
local function group_at(line, col)
  return vim.fn.synIDattr(vim.fn.synID(line, col, 1), "name")
end

--- What the lexer would call something painted as `group`.
local KINDS = {
  sauleLineComment = "comment",
  sauleBlockComment = "comment",
  sauleString = "string",
  sauleEscape = "string",
  sauleInterpDelim = "interp",
  sauleFormat = "format",
  sauleNumber = "integer",
  sauleFloat = "float",
  sauleBoolean = "constant",
  sauleNil = "constant",
  sauleConditional = "keyword",
  sauleRepeat = "keyword",
  sauleStructural = "keyword",
  sauleReturn = "keyword",
  sauleStatement = "keyword",
  sauleException = "keyword",
  sauleMatch = "keyword",
  sauleDeclaration = "keyword",
  sauleOperatorKW = "keyword",
  sauleSelf = "keyword",
  sauleVariable = "name",
  sauleMember = "name",
  sauleMethodCall = "name",
  sauleType = "name",
  sauleTypeName = "name",
  sauleFunction = "name",
  sauleFuncCall = "name",
  sauleOperator = "op",
  sauleNullable = "op",
  sauleBracket = "op",
  sauleDelimiter = "op",
  sauleCompare = "op",
  sauleArrow = "op",
  sauleBitwise = "op",
  sauleGeneric = "op",
}

local function unescape(text)
  return (text:gsub("\\(.)", function(c)
    return c == "n" and "\n" or c == "t" and "\t" or c == "r" and "\r" or c
  end))
end

--- The recorded tokens: `{kind, text}` in order.
local function recorded()
  local out = {}
  for line in read("tests/fixtures/tokens.txt"):gmatch("[^\n]+") do
    local tab = line:find("\t", 1, true)
    out[#out + 1] = { kind = line:sub(1, tab - 1), text = unescape(line:sub(tab + 1)) }
  end
  return out
end

--- The kind of the token `text` in `source`, the first time it appears as a
--- whole word (or anywhere, for punctuation).
local function kind_of(source, text)
  load(source)
  local from = 1
  while true do
    local at = source:find(text, from, true)
    if not at then
      return nil, nil
    end
    local before = at > 1 and source:sub(at - 1, at - 1) or " "
    local after = source:sub(at + #text, at + #text)
    local word = text:match("^[%w_]+$") ~= nil
    if not word or (not before:match("[%w_]") and not after:match("[%w_]")) then
      local head = source:sub(1, at - 1)
      local line = select(2, head:gsub("\n", "")) + 1
      local col = at - (head:match(".*\n()") or 1) + 1
      local group = group_at(line, col)
      return KINDS[group] or ("?" .. group), group
    end
    from = at + 1
  end
end

local function assert_group(source, text, want)
  checks = checks + 1
  local _, group = kind_of(source, text)
  if group ~= want then
    fail(string.format("`%s` in `%s`: painted %s, want %s", text, source, tostring(group), want))
  end
end

local function assert_kind(source, text, want)
  checks = checks + 1
  local kind, group = kind_of(source, text)
  if kind ~= want then
    fail(string.format("`%s` in `%s`: %s (%s), want %s", text, source, tostring(kind), tostring(group), want))
  end
end

test("agrees with the real lexer on every kind of token", function()
  local source = read("tests/fixtures/tokens.sau")
  load(source)
  local line, col = 1, 1 -- where the search for the next token starts
  local lines = vim.split(source, "\n", { plain = true })
  local shown = 0
  for i, token in ipairs(recorded()) do
    -- Find the token's text from here on. Tokens are in order and only
    -- whitespace lies between them, so the first match is the token.
    local first = token.text:match("^[^\n]*")
    while line <= #lines do
      local at = lines[line]:find(first, col, true)
      if at then
        col = at
        break
      end
      line, col = line + 1, 1
    end
    checks = checks + 1
    -- Every byte of the token is the one kind. A token painted in two
    -- halves (`1` and `e9`) agrees on its first byte and not on its last.
    local width = #first
    for offset = 0, width - 1 do
      local group = group_at(line, col + offset)
      local kind = KINDS[group] or ("?" .. group)
      local byte = lines[line]:sub(col + offset, col + offset)
      -- Spaces inside a comment or a string have the token's group too.
      if kind ~= token.kind and not (byte == " " and group == "") then
        if shown < 12 then
          fail(string.format(
            "token %d `%s` at %d:%d: the lexer has %s, `%s` is painted %s (%s)",
            i, first, line, col, token.kind, byte, kind, group
          ))
        else
          failures = failures + 1
        end
        shown = shown + 1
        break
      end
    end
    -- Step over the token, across lines for a block comment.
    local newlines = select(2, token.text:gsub("\n", ""))
    if newlines > 0 then
      line = line + newlines
      col = #token.text:match("[^\n]*$") + 1
    else
      col = col + width
    end
  end
end)

test("try, catch and finally are painted like the end that closes them", function()
  local src = "try\n  f()\ncatch e: Error\n  g()\nfinally\n  h()\nend"
  local function link(text)
    local _, group = kind_of(src, text)
    return vim.fn.synIDattr(vim.fn.synIDtrans(vim.fn.hlID(group)), "name")
  end
  local closing = link("end")
  for _, word in ipairs({ "try", "catch", "finally" }) do
    checks = checks + 1
    if link(word) ~= closing then
      fail(word .. " is " .. link(word) .. ", and end is " .. closing)
    end
  end
end)

test("a word after a dot is a member's name, whatever it spells", function()
  -- `String.match` is in the standard library: it calls a function and
  -- starts no `match`.
  assert_group("local m = String.match(s, p)", "match", "sauleMethodCall")
  assert_group("return range.end", "end", "sauleMember")
  assert_group("local k = node?.type", "type", "sauleMember")
  assert_group("Shape.Circle(1.0)", "Circle", "sauleTypeName")
  -- The parent's constructor keeps its colour.
  assert_group("self.super(name)", "super", "sauleSelf")
  -- Not a member: the word after `..` is whatever it is.
  assert_group("local s = a ..not b", "not", "sauleOperatorKW")
  -- A keyword with a space after the dot is a keyword again, and the real
  -- `match` is untouched.
  assert_group("x. end", "end", "sauleConditional")
  assert_group("local a = match shape", "match", "sauleMatch")
  -- The dot itself is still punctuation, and so is `?.`.
  assert_group("return range.end", ".", "sauleDelimiter")
  assert_group("local k = node?.type", "?.", "sauleNullable")
  -- An ordinary method call is a call.
  assert_group("list.push(1)", "push", "sauleMethodCall")
  assert_group("println(x)", "println", "sauleFuncCall")
end)

test("two comparisons are not a call with type arguments", function()
  -- To the parser `a < b and c > (d)` compares twice: `b and c` is no type.
  assert_group("local ok = a < b and c > (d)", "a", "sauleVariable")
  assert_group("local xs = filter<integer>(nums)", "filter", "sauleFuncCall")
  assert_group("local xs = wrap<table<integer>>(nums)", "wrap", "sauleFuncCall")
  assert_group("local xs = list.filter<integer>(nums)", "filter", "sauleMethodCall")
end)

test("numbers of every form are one token each", function()
  for _, number in ipairs({ "42", "0xFF_ff", "0b1010_0101" }) do
    assert_kind("local n = " .. number, number, "integer")
  end
  for _, number in ipairs({ "3.14", ".5", "1e9", "1.5e-3", "6E+23", "2f", "1.5F" }) do
    assert_kind("local n = " .. number, number, "float")
    -- The last byte too: `1e9` is not `1` and then a name.
    load("local n = " .. number)
    checks = checks + 1
    local last = group_at(1, #("local n = " .. number))
    if last ~= "sauleFloat" then
      fail(number .. " ends in " .. last)
    end
  end
  -- `1..2` is two integers joined.
  load("local j = 1..2")
  checks = checks + 1
  local got = { group_at(1, 11), group_at(1, 12), group_at(1, 13), group_at(1, 14) }
  if table.concat(got, " ") ~= "sauleNumber sauleOperator sauleOperator sauleNumber" then
    fail("1..2 is " .. table.concat(got, " "))
  end
end)

test("operators take the longest spelling", function()
  local cases = {
    { "a ..= b", "..=", "sauleOperator" },
    { "a <<= 1", "<<=", "sauleOperator" },
    { "a >>= 1", ">>=", "sauleOperator" },
    { "a ?? b", "??", "sauleNullable" },
    { "f(...xs)", "...", "sauleOperator" },
    { "a .. b", "..", "sauleOperator" },
    { "a != b", "!=", "sauleCompare" },
    { "a << 2", "<<", "sauleBitwise" },
    { "fn() -> nil", "->", "sauleArrow" },
    { "(n) => n", "=>", "sauleArrow" },
  }
  for _, case in ipairs(cases) do
    local src, op, want = case[1], case[2], case[3]
    load(src)
    local at = src:find(op, 1, true)
    for offset = 0, #op - 1 do
      checks = checks + 1
      local group = group_at(1, at + offset)
      if group ~= want then
        fail(string.format("byte %d of `%s` in `%s` is %s, want %s", offset + 1, op, src, group, want))
      end
    end
  end
end)

test("strings and comments keep what is inside them", function()
  assert_group('local s = "an end -- here"', "end", "sauleString")
  assert_group("local s = 'a \"double\" end'", "end", "sauleString")
  assert_group("x = 1 -- an end fn", "end", "sauleLineComment")
  assert_group("--[[ a\nfn end\n]] local b = 2", "fn", "sauleBlockComment")
  assert_group("--[[ a\nfn end\n]] local b = 2", "local", "sauleDeclaration")
end)

test("a value in a string is code between its own braces", function()
  assert_kind('local s = "hi ${self.name}!"', "self", "keyword")
  assert_kind('local s = "hi ${self.name}!"', "${", "interp")
  assert_kind('local s = "hi ${self.name}!"', "!", "string")
  -- A table's `}` inside the value does not end it.
  assert_kind('local s = "a ${ {1}[1]! } b"', "! ", "op")
  assert_kind('local s = "a ${ {1}[1]! } b"', " b", "string")
  -- A `:` inside brackets is the call's; one outside them is the format.
  assert_kind('local s = "${f(a: x):.2f}"', ":.2f", "format")
  assert_kind('local s = "${f(a: x):.2f}"', ": x", "op")
  -- A string inside the value, and the outer string's text after it.
  assert_kind([[local s = "${String.upper("in ${q}")} end"]], "q", "name")
  assert_kind([[local s = "${String.upper("in ${q}")} end"]], " end", "string")
  -- `\${` is text, and so is a `$` alone; `[[ … ]]` never has a value.
  assert_kind([[local s = "\${end} $5"]], "end", "string")
  assert_kind("local s = [[a ${end}]]", "end", "string")
end)

io.write(string.format("\n%d checks, %d failure(s)\n", checks, failures))
vim.cmd(failures == 0 and "qa!" or "cq!")
