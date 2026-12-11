-- Works out the indentation of any line of Saule source.
--
-- `saule-lsp` owns *formatting*, but it is not in the loop while you type, so
-- the editor needs its own answer to "how far in does this line start?" for
-- pressing Enter, for `=`, and for the auto-dedent of `end`.
--
-- This is a port of the IntelliJ plugin's `SauleIndentModel` (see
-- `saule-intellij`, `src/main/kotlin/com/saule/lang/format/SauleIndentModel.kt`)
-- and of the VS Code extension's `src/indent.ts` (`saule-vscode`), kept
-- deliberately comparable with both so the three editors indent identically.
-- All are in turn derived from the printer in `crates/saule-fmt/src/lib.rs` in
-- the `saule` repository; keep them in step or the editors and `saule fmt`
-- will disagree.
--
-- The model half of this file is pure Lua — no `vim.*` — so it can be tested
-- with a plain `lua` interpreter. Only `M.indentexpr` touches the editor.

local M = {}

-- A block that is currently open.
--
-- `INTERFACE` is tracked separately because an interface body holds bare
-- method *signatures* — `fn foo()` with no `end` — so `fn` must not open a
-- block there.
--
-- `CASE` is a `match` arm: `case … then` followed by a newline indents its
-- statements, and the arm is closed by the next `case` or by the `match`'s
-- `end` rather than by one of its own.
--
-- `LOOP_HEADER` is a `for` / `while` whose header has not reached its `do`
-- yet, and `IF_HEADER` an `if` / `elseif` that has not reached its `then`.
-- Neither is a level until then: a condition broken inside a call's brackets
-- is one level in from the keyword, where `saule fmt` puts it, and the body
-- that follows the `do` or the `then` is one level in as well.
--
-- The rest are what keep this in step with `saule fmt`:
--
-- `FN_HEADER` is a `fn` whose parameter list has not closed. Its body has not
-- started, so it is no level yet.
--
-- `INLINE_CASE` is `case … then value`. An arm on one line steps nothing in.
--
-- `BRACKET` is open with nothing decided. `SETTLED_BRACKET` was followed by a
-- line break, so its contents are one level in. `HUGGED_BRACKET` holds a block
-- on the line it opened on (`f(fn()`) and stays no level at all.
local BLOCK, LOOP_HEADER, INTERFACE, CASE, BRACKET = 1, 2, 3, 4, 5
local FN_HEADER, INLINE_CASE, SETTLED_BRACKET, HUGGED_BRACKET = 6, 7, 8, 9
local IF_HEADER = 10

local function set(list)
  local out = {}
  for _, item in ipairs(list) do
    out[item] = true
  end
  return out
end

--- Keywords that open a block closed by `end` (or, for `repeat`, `until`).
local BLOCK_OPENERS = set({ "class", "enum", "repeat", "try", "match" })

--- Loop keywords, whose header runs up to a `do`.
---
--- Kept apart from `BLOCK_OPENERS` only so that `do` can tell the two uses of
--- itself apart: it terminates a loop header (which has already opened a
--- block), and anywhere else it opens a *trailing block* — `Canvas() do … end`,
--- the sugar for a call whose last argument is a block-bodied lambda
--- (`saule_fmt::trailing_block_arg`). Both bodies are one level in.
local LOOP_OPENERS = set({ "while", "for" })

--- Keywords that continue the enclosing block: written one level out.
local CONTINUATIONS = set({ "else", "elseif", "catch", "finally" })

--- Keywords that close the enclosing block: also written one level out.
local CLOSERS = set({ "end", "until" })

--- Every keyword that sits one level out from the body above it.
---
--- `case` is in here because a `match` arm with a block body is closed by the
--- next `case`, not by an `end`. Typing any of these as the whole of a line is
--- what triggers the editor's auto-dedent.
M.DEDENT_KEYWORDS = set({ "end", "until", "else", "elseif", "catch", "finally", "case" })

local OPEN_BRACKETS = set({ "(", "[", "{" })
local CLOSE_BRACKETS = set({ ")", "]", "}" })

--- Tokens after which an `fn` starts a *type* rather than a definition.
---
--- `fn(T) -> U` written as a parameter's type, a local's annotation or a
--- return type has no body and no `end`. Treating its `fn` as a block opener
--- leaves a frame on the stack that nothing ever closes, and the damage
--- compounds: with a stray block on top, the `)` closing the enclosing
--- parameter list no longer matches a bracket frame, so that stays open too.
---
--- Only these contexts qualify, and each admits nothing but a type: `:`
--- ascribes one, `->` introduces a return type, `<` opens a generic argument
--- list, `as` casts to one and `is` tests against one. (The right-hand side
--- of a `type Name = …` declaration is a type as well, but nothing about the
--- token before a `fn` there says so: the scans track that line by line.) Notably absent are `,` and `(` — an anonymous
--- function passed as an argument (`map(xs, fn(x) … end)`) follows those, and
--- it really is a block.
local TYPE_POSITION = set({ ":", "->", "<", "as", "is" })

local THREE_CHAR_OPS = set({ "...", "..=", "<<=", ">>=" })
-- `<<` and `>>` have to be here, not just for tidiness: `<` is a
-- TYPE_POSITION token, so a shift tokenized as two `<`s would read as an
-- open generic argument list and indent the next line as a type.
local TWO_CHAR_OPS = set({
  "..", "+=", "-=", "*=", "/=", "%=", "^=", "&=", "|=",
  "<<", ">>",
  "?.", "??", "==", "!=", "<=", ">=", "->", "=>",
})

-- ── tokenizer ───────────────────────────────────────────────────────────────

local function is_space(c)
  return c == " " or c == "\t" or c == "\n" or c == "\r" or c == "\f" or c == "\v"
end

--- The number of `=` in a long bracket opening at `at`: `[[` is 0, `[==[` is
--- 2. `nil` when the `[` there opens none, as `Lexer::long_open` says.
local function long_level(text, at)
  local eq = text:match("^%[(=*)%[", at)
  return eq and #eq or nil
end

--- Where scanning goes on after a long bracket opening at `at` with `level`
--- `=`: past the `]` with as many `=` and a `]`, or past the end of the text
--- when it is never closed.
local function long_end(text, at, level)
  local close = "]" .. string.rep("=", level) .. "]"
  local found = text:find(close, at + level + 2, true)
  return found and (found + #close) or (#text + 1)
end

local function is_digit(c)
  return c >= "0" and c <= "9"
end

local function is_ident_start(c)
  return c == "_" or c:match("%a") ~= nil
end

local function is_ident_part(c)
  return c == "_" or c:match("%w") ~= nil
end

--- The significant tokens of `text[1..limit]`, as a list of `{word, start}`
--- with `start` a 1-based byte index.
---
--- Whitespace and comments carry no block structure and are skipped; strings
--- are skipped whole, so `"end end end"` contributes nothing. Multi-character
--- operators are matched longest-first, or `->` would arrive as `-` then `>`
--- and stop marking a return type.
---
--- A word written straight after a `.` or a `?.` is a member's name, whatever
--- it spells: `String.match(s, p)` calls a function and opens no `match`, and
--- `range.end` closes nothing. The parser reads it the same way
--- (`Parser::member_name`), and only when nothing stands between the dot and
--- the word. Such a word is handed on with its dot, so that it is no keyword
--- to anything that asks.
local function tokens(text, limit)
  local out = {}
  local n = math.min(limit, #text)
  local i = 1
  while i <= n do
    local c = text:sub(i, i)

    if is_space(c) then
      i = i + 1
    elseif c == "-" and text:sub(i + 1, i + 1) == "-" then
      -- Comments: `--[[ … ]]` or `--[==[ … ]==]` block, `--` line. Before
      -- the `-` operator.
      local level = long_level(text, i + 2)
      if level then
        i = long_end(text, i + 2, level)
      else
        local nl = text:find("\n", i + 2, true)
        i = nl or (#text + 1)
      end
    elseif c == "[" and long_level(text, i) then
      -- A `[[ … ]]` string is skipped whole, as a quoted one is: an `end` in
      -- it closes nothing.
      i = long_end(text, i, long_level(text, i))
    elseif c == '"' or c == "'" then
      -- Both quote styles, as in Lua; the opening quote is the only one that
      -- closes the literal, and an unterminated one stops at the newline.
      local j = i + 1
      while j <= #text do
        local ch = text:sub(j, j)
        if ch == "\\" then
          j = j + 2
        elseif ch == c then
          j = j + 1
          break
        elseif ch == "\n" then
          break
        else
          j = j + 1
        end
      end
      i = j
    elseif is_ident_start(c) then
      local j = i + 1
      while j <= #text and is_ident_part(text:sub(j, j)) do
        j = j + 1
      end
      local last = out[#out]
      local member = last ~= nil
        and (last.word == "." or last.word == "?.")
        and last.start + #last.word == i
      out[#out + 1] = { word = (member and "." or "") .. text:sub(i, j - 1), start = i }
      i = j
    elseif is_digit(c) then
      local j = i + 1
      while j <= #text do
        local ch = text:sub(j, j)
        if is_ident_part(ch) or ch == "." then
          j = j + 1
        else
          break
        end
      end
      out[#out + 1] = { word = text:sub(i, j - 1), start = i }
      i = j
    else
      local three = text:sub(i, i + 2)
      local two = text:sub(i, i + 1)
      if THREE_CHAR_OPS[three] then
        out[#out + 1] = { word = three, start = i }
        i = i + 3
      elseif TWO_CHAR_OPS[two] then
        out[#out + 1] = { word = two, start = i }
        i = i + 2
      else
        out[#out + 1] = { word = c, start = i }
        i = i + 1
      end
    end
  end
  return out
end

-- ── the stack machine ───────────────────────────────────────────────────────

local function is_bracket(frame)
  return frame == BRACKET or frame == SETTLED_BRACKET or frame == HUGGED_BRACKET
end

--- Turn the undecided brackets on top of the stack into `to`.
local function decide_brackets(stack, to)
  local i = #stack
  while i > 0 and stack[i] == BRACKET do
    stack[i] = to
    i = i - 1
  end
end

--- A line has ended with brackets still undecided: their contents start on
--- the next line.
---
--- However many opened on that line, the contents are one level in, not one
--- per bracket: `HStack(children: {` steps what follows in once, and the `})`
--- that closes both sits back where the line began. So the innermost bracket
--- carries the level and the ones it opened inside carry none.
local function settle_brackets(stack)
  local i = #stack
  local innermost = true
  while i > 0 and stack[i] == BRACKET do
    stack[i] = innermost and SETTLED_BRACKET or HUGGED_BRACKET
    innermost = false
    i = i - 1
  end
end

--- Push a frame that opens a block, which hugs any bracket still undecided.
local function push_block(stack, frame)
  decide_brackets(stack, HUGGED_BRACKET)
  stack[#stack + 1] = frame
end

--- Whether a line break lies between two token starts.
local function line_break_between(text, from, to)
  return text:sub(from, to - 1):find("\n", 1, true) ~= nil
end

local function apply(word, previous, before_previous, stack, new_line, in_alias)
  if previous == "then" and not new_line and stack[#stack] == CASE then
    stack[#stack] = INLINE_CASE
  end
  local top = stack[#stack]
  if word == "interface" then
    stack[#stack + 1] = INTERFACE
  elseif word == "fn" then
    -- Also covers lambdas — `fn(x) … end` is a block like any other. A `fn` in
    -- type position (`f: fn(T) -> U`) opens nothing: it is a type, it has no
    -- body, and no `end` will ever come for it.
    -- `name: fn(x) … end` in a call or a table is a value, not an annotation.
    -- Only a parameter list says `name: fn(T) -> U` and means a type.
    local below = stack[#stack - 1]
    local named_value = previous == ":" and is_bracket(top) and below ~= FN_HEADER and below ~= INTERFACE
    -- `(fn() -> T)?` after a `:` is a type in brackets.
    local bracketed_type = previous == "(" and before_previous and TYPE_POSITION[before_previous]
    -- `v is not fn() -> nil`: the `not` belongs to the `is`.
    local negated_test = previous == "not" and before_previous == "is"
    if
      top ~= INTERFACE
      and not bracketed_type
      and not in_alias
      and not negated_test
      and (named_value or not (previous and TYPE_POSITION[previous]))
    then
      push_block(stack, FN_HEADER)
    end
  elseif word == "if" then
    push_block(stack, IF_HEADER)
  elseif word == "elseif" then
    -- The block it continues is a header again until this `then`.
    if top == BLOCK then
      stack[#stack] = IF_HEADER
    end
  elseif word == "then" then
    if top == IF_HEADER then
      stack[#stack] = BLOCK
    end
  elseif BLOCK_OPENERS[word] then
    push_block(stack, BLOCK)
  elseif LOOP_OPENERS[word] then
    push_block(stack, LOOP_HEADER)
  elseif word == "do" then
    -- Closing a loop header costs nothing — `for`/`while` opened the block
    -- already — but a `do` anywhere else is a trailing block, and that one is
    -- its own level.
    if top == LOOP_HEADER then
      stack[#stack] = BLOCK
    else
      push_block(stack, BLOCK)
    end
  elseif CLOSERS[word] then
    -- Pop one real block. Any `case` arms — and any brackets left open by
    -- half-typed code — are discarded with it, mirroring how `end` closes a
    -- `match` and all of its arms at once.
    while
      #stack > 0
      and stack[#stack] ~= BLOCK
      and stack[#stack] ~= FN_HEADER
      and stack[#stack] ~= LOOP_HEADER
      and stack[#stack] ~= IF_HEADER
      and stack[#stack] ~= INTERFACE
    do
      stack[#stack] = nil
    end
    if #stack > 0 then
      stack[#stack] = nil
    end
  elseif word == "case" then
    if top == CASE or top == INLINE_CASE then
      stack[#stack] = nil
    end
    stack[#stack + 1] = CASE
  elseif OPEN_BRACKETS[word] then
    -- `Dropdown(items) do (index: integer)`: a trailing block that takes
    -- parameters. Like a `fn`, its body starts once the list has closed.
    if word == "(" and previous == "do" and top == BLOCK then
      stack[#stack] = FN_HEADER
    end
    stack[#stack + 1] = BRACKET
  elseif CLOSE_BRACKETS[word] then
    if is_bracket(top) then
      stack[#stack] = nil
      if stack[#stack] == FN_HEADER then
        stack[#stack] = BLOCK
      end
    end
  end
end

--- `match` arms open above the block that `end` is about to close.
local function open_case_frames(stack)
  local n = 0
  for i = #stack, 1, -1 do
    if stack[i] == CASE then
      n = n + 1
    elseif stack[i] ~= BRACKET then
      -- A bracket is half-typed code; not a level of its own here.
      return n
    end
  end
  return n
end

--- The indent the line spanning `[line_start, line_end]` of `text` should
--- have, as `blocks, continuations`. Byte indices are 1-based and inclusive of
--- `line_start`, exclusive of `line_end`.
---
--- The line's own first token matters: `end`, `else` and friends sit one level
--- out from the body they close, so the caller gets the right answer for a
--- line that is already (partly) typed as well as for an empty one.
--- Whether the scan is inside `type Name = …` once it has read `word`.
---
--- Every `fn` there is a type and opens nothing. An alias is one line and
--- begins it — `type`, or `export type` — so the answer lasts until the next
--- line break.
local function starts_alias(word, previous, new_line, in_alias)
  if new_line or previous == nil then
    in_alias = false
  end
  if word == "type" and (new_line or previous == nil or previous == "export") then
    in_alias = true
  end
  return in_alias
end

--- Whether the bracket around the `fn` at `index` closes on the `fn`'s own
--- line, with no `end` before it does.
---
--- `name: fn(…)` inside brackets is written two ways. As an argument or a
--- table entry it is a function with a body, `onTap: fn() … end`, and the
--- body's `end` comes before the bracket closes, on that line or a later one.
--- As a parameter of an arrow function it is a type and has no body:
--- `(done: fn(string) -> nil) => nil`. Nothing before the `fn` tells the two
--- apart, so this reads on to the end of the line.
local function list_closes_on_line(text, all, index)
  local depth = 0
  for i = index + 1, #all do
    if line_break_between(text, all[i - 1].start, all[i].start) then
      return false
    end
    local word = all[i].word
    if word == "end" then
      return false
    elseif OPEN_BRACKETS[word] then
      depth = depth + 1
    elseif CLOSE_BRACKETS[word] then
      if depth == 0 then
        return true
      end
      depth = depth - 1
    end
  end
  return false
end

--- Run the stack machine over the tokens of `text[1..limit]`.
---
--- `stop_at`, when given, ends the walk at the first token that starts at or
--- after that byte, before it is applied; the walk then answers the stack and
--- that token's word. `applied(token, opened)`, when given, is called after
--- each token with whether it pushed a frame.
local function walk(text, limit, stop_at, applied)
  local stack = {}
  local previous, before_previous
  local previous_start = 1
  local in_alias = false
  -- One entry per bracket still open, true where it is the parameter list of
  -- a function *type*. Everything inside such a list is a type as well, so a
  -- `fn` there opens nothing either: `open: fn(string, fn(string) -> nil)`.
  local type_lists = {}
  local last_fn_was_type = false

  local all = tokens(text, limit)
  for index, token in ipairs(all) do
    local word = token.word
    local new_line = line_break_between(text, previous_start, token.start)
    if new_line then
      settle_brackets(stack)
    end
    if stop_at and token.start >= stop_at then
      return stack, word
    end
    in_alias = starts_alias(word, previous, new_line, in_alias)
    local in_type_list = type_lists[#type_lists] == true
    local depth = #stack
    local type_only = in_alias
      or in_type_list
      or (word == "fn" and previous == ":" and list_closes_on_line(text, all, index))
    apply(word, previous, before_previous, stack, new_line, type_only)
    if word == "fn" then
      -- A `fn` that opened nothing was read as a type.
      last_fn_was_type = #stack == depth
    elseif OPEN_BRACKETS[word] then
      type_lists[#type_lists + 1] = in_type_list or (previous == "fn" and last_fn_was_type)
    elseif CLOSE_BRACKETS[word] then
      type_lists[#type_lists] = nil
    end
    if applied then
      applied(token, #stack > depth)
    end
    before_previous = previous
    previous = word
    previous_start = token.start
  end
  -- A line with nothing on it yet, which is every line Enter has just made.
  -- No token of its own came by to say that the line before it had ended, so
  -- say it here: `f({` and Enter is one level in, as it is once a word is
  -- typed there, and not one level for each bracket.
  if stop_at and line_break_between(text, previous_start, stop_at) then
    settle_brackets(stack)
  end
  return stack, nil
end

function M.indent_for_line(text, line_start, line_end)
  local stack, first_on_line = walk(text, line_end - 1, line_start)

  local blocks, brackets = 0, 0
  for _, frame in ipairs(stack) do
    if frame == BRACKET or frame == SETTLED_BRACKET then
      brackets = brackets + 1
    elseif
      frame ~= HUGGED_BRACKET
      and frame ~= FN_HEADER
      and frame ~= LOOP_HEADER
      and frame ~= IF_HEADER
      and frame ~= INLINE_CASE
    then
      blocks = blocks + 1
    end
  end
  local top = stack[#stack]

  local block_dedent, bracket_dedent = 0, 0
  if first_on_line == nil then
    -- A blank line takes the enclosing block's indent.
  elseif CLOSERS[first_on_line] then
    block_dedent = 1 + open_case_frames(stack)
  elseif CONTINUATIONS[first_on_line] then
    block_dedent = 1
  elseif first_on_line == "case" then
    -- A `case` only steps out when a previous arm is still open; the first arm
    -- of a `match` already sits at the body level.
    if top == CASE then
      block_dedent = 1
    end
  elseif CLOSE_BRACKETS[first_on_line] then
    if top == BRACKET or top == SETTLED_BRACKET then
      bracket_dedent = 1
    end
  end

  return math.max(0, blocks - block_dedent), math.max(0, brackets - bracket_dedent)
end

--- Keywords that open a block only sometimes; see `M.false_openers`.
local AMBIGUOUS_OPENERS = set({ "fn", "do" })

--- The 1-based byte offsets of every keyword in `text` that *looks* like it
--- opens a block but does not, as a set: a `do` closing a `for` / `while`
--- header (the loop opened the block), an `fn` writing a type
--- (`f: fn(T) -> U`), and an interface's bare method signatures.
---
--- `%` needs this. `b:match_words` in `ftplugin/saule.vim` pairs the block
--- keywords with `end` by counting them, so it has to be shown the openers
--- that really are one — otherwise a trailing block's `end` pairs with the
--- enclosing `fn`, exactly the bug this model has for indenting.
---
--- Neovim-only: the other two ports match brackets rather than keywords, so
--- there is nothing to keep in step with here. The answer comes out of the
--- shared stack machine either way — a keyword opens a block if and only if
--- applying it pushes a frame.
function M.false_openers(text)
  local out = {}
  walk(text, #text, nil, function(token, opened)
    if not opened and AMBIGUOUS_OPENERS[token.word] then
      out[token.start] = true
    end
  end)
  return out
end

local MAX_KEYWORD_LENGTH = 7 -- `finally`

--- True when the word being typed just before `offset` is the whole of its
--- line and could change that line's indent — i.e. it is one of
--- `DEDENT_KEYWORDS`, or it *was* one until the character that has just
--- extended it (`end` → `endless`), which has to put the indent back.
function M.keyword_typed_at(text, offset)
  local line_start = offset
  while line_start > 1 and text:sub(line_start - 1, line_start - 1) ~= "\n" do
    line_start = line_start - 1
  end

  local word = text:sub(line_start, offset - 1):gsub("^%s+", ""):gsub("%s+$", "")
  if #word == 0 or #word > MAX_KEYWORD_LENGTH + 1 then
    return false
  end
  if word:match("^%a+$") == nil then
    return false
  end

  return M.DEDENT_KEYWORDS[word] == true
    or M.DEDENT_KEYWORDS[word:sub(1, -2)] == true
end

-- ── editor glue ─────────────────────────────────────────────────────────────

--- `indentexpr` for Saule buffers: the indent, in columns, of `v:lnum`.
---
--- One continuation is one indent, because that is what `saule fmt` prints:
--- every still-open bracket steps its contents in by a single level. Weighting
--- it double put the caret far to the right of where the formatter later
--- moved the line, inside any call or table literal.
function M.indentexpr()
  local lnum = vim.v.lnum
  local lines = vim.api.nvim_buf_get_lines(0, 0, lnum, false)
  local text = table.concat(lines, "\n")

  -- Byte offset of the target line inside `text`, 1-based.
  local line_start = 1
  for i = 1, lnum - 1 do
    line_start = line_start + #lines[i] + 1
  end

  local blocks, continuations =
    M.indent_for_line(text, line_start, line_start + #(lines[lnum] or ""))

  local sw = vim.fn.shiftwidth()
  return (blocks + continuations) * sw
end

return M
