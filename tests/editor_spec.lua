-- What the plugin does in a real Neovim, with the real language server.
--
-- The other specs check the plugin's own Lua. This one checks the whole
-- path a person relies on: the `.sau` file is detected, `lsp/saule.lua`
-- starts `saule-lsp` through `vim.lsp.enable`, and diagnostics, hover, go to
-- definition, references, completion, signature help, symbols, inlay hints
-- and formatting all answer through Neovim's own client. Then every request
-- is asked at every position, and again while the file is typed out, and
-- none of them may fail.
--
-- It needs a `saule-lsp`. Name one with `SAULE_LSP_PATH`, or the plugin's
-- usual search is used (`$PATH`, `~/.saule/bin`). Without one it says so and
-- passes, so the suite still runs where no toolchain is installed. From the
-- repository root:
--
--   SAULE_LSP_PATH=/path/to/saule-lsp nvim --headless -u NONE -l tests/editor_spec.lua

package.path = "lua/?.lua;lua/?/init.lua;" .. package.path
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.cmd("filetype plugin indent on")
vim.cmd("syntax on")

local toolchain = require("saule.toolchain")
local located = toolchain.locate("saule-lsp", { env = "SAULE_LSP_PATH" })
if not located.found then
  io.stdout:write("skipped: no saule-lsp found; set SAULE_LSP_PATH to run the editor checks\n")
  os.exit(0)
end
print("saule-lsp: " .. located.command)

local passed, failed = 0, 0

local function check(name, ok, detail)
  if ok then
    passed = passed + 1
    print("  ok  " .. name)
  else
    failed = failed + 1
    print("  FAIL " .. name .. (detail and (": " .. vim.inspect(detail)) or ""))
  end
end

--- Wait until `probe` answers something truthy, and return it (or nil).
local function wait(probe, timeout)
  local value
  vim.wait(timeout or 20000, function()
    value = probe()
    return value ~= nil and value ~= false
  end, 50)
  return value or nil
end

-- ── the project ─────────────────────────────────────────────────────────────

local SHAPES = {
  "export class Shape",
  "  size: integer",
  "",
  "  fn init(size: integer)",
  "    self.size = size",
  "  end",
  "end",
}

local MAIN = {
  'from "shapes" import Shape',
  "",
  "const LIMIT: integer = 3",
  "",
  "class Box",
  "  side: integer",
  "",
  "  fn init(side: integer)",
  "    self.side = side",
  "  end",
  "",
  "  fn grow(by: integer) -> Box",
  "    return Box(self.side + by)",
  "  end",
  "end",
  "",
  "fn measure(b: Box) -> integer",
  "  local total = 0",
  "  for i = 1, LIMIT do",
  "    total += b.grow(i).side",
  "  end",
  "  return total + Shape(LIMIT).size",
  "end",
  "",
  "println(measure(Box(2)))",
}

local root = vim.fn.resolve(vim.fn.tempname())
vim.fn.mkdir(root, "p")
vim.fn.writefile({ 'name: "editor"', 'version: "0.1.0"', 'src_dirs: ["."]' }, root .. "/saule.config")
vim.fn.writefile(SHAPES, root .. "/shapes.sau")
vim.fn.writefile(MAIN, root .. "/main.sau")

vim.lsp.enable("saule")
vim.cmd.edit(root .. "/main.sau")
local buf = vim.api.nvim_get_current_buf()

check("a .sau file is Saule", vim.bo[buf].filetype == "saule", vim.bo[buf].filetype)

local client = wait(function()
  local c = vim.lsp.get_clients({ bufnr = buf, name = "saule" })[1]
  return c and c.initialized and c
end)
check("the server starts and attaches", client ~= nil)
if not client then
  print(string.format("\n%d checks, %d failure(s)", passed + failed, failed + 1))
  os.exit(1)
end

-- ── helpers over the buffer ─────────────────────────────────────────────────

local function lines()
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function set_lines(new)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, new)
end

--- The position one character into the `nth` whole-word `word`.
local function at(word, nth)
  local seen = 0
  for l, text in ipairs(lines()) do
    local from = 1
    while true do
      local s, e = text:find("%f[%w_]" .. word .. "%f[^%w_]", from)
      if not s then
        break
      end
      seen = seen + 1
      if seen == (nth or 1) then
        return { line = l - 1, character = s }
      end
      from = e + 1
    end
  end
  error(("no occurrence %d of %s"):format(nth or 1, word))
end

local function doc()
  return { uri = vim.uri_from_bufnr(buf) }
end

--- Ask the server, and return its result and error.
local function ask(method, params)
  local responses, err = vim.lsp.buf_request_sync(buf, method, params, 15000)
  if not responses then
    return nil, err or "no answer"
  end
  local r = responses[client.id]
  if not r then
    return nil, "no answer from saule"
  end
  return r.result, r.err or r.error
end

local function at_position(method, pos, extra)
  return ask(method, vim.tbl_extend("force", { textDocument = doc(), position = pos }, extra or {}))
end

local function messages()
  return vim.tbl_map(function(d)
    return d.message
  end, vim.diagnostic.get(buf))
end

-- ── what a person sees ──────────────────────────────────────────────────────

-- A clean file has nothing underlined, once the server has looked at it.
vim.wait(1500)
check("a clean file shows no errors", #messages() == 0, messages())

set_lines(vim.list_extend(vim.deepcopy(MAIN), { "LIMIT = 9" }))
local shown = wait(function()
  for _, m in ipairs(messages()) do
    if m:find("cannot assign to constant `LIMIT`", 1, true) then
      return m
    end
  end
end)
check("writing to a constant is underlined as it is typed", shown ~= nil, messages())
set_lines(MAIN)
check(
  "and cleared when it is taken back",
  wait(function()
    return #messages() == 0
  end) ~= nil,
  messages()
)

local hover = at_position("textDocument/hover", at("LIMIT", 2))
local card = hover and hover.contents and (hover.contents.value or hover.contents) or ""
check("hover on a constant read in a function says what it is", tostring(card):find("(const) LIMIT: integer", 1, true) ~= nil, card)

local def = at_position("textDocument/definition", at("Shape", 2))
local target = def and (def.uri or def.targetUri or (def[1] and (def[1].uri or def[1].targetUri))) or ""
check("go to definition crosses into the imported file", tostring(target):find("shapes%.sau$") ~= nil, def)

local def_line = def and (def.range or (def[1] and (def[1].range or def[1].targetSelectionRange)))
check("and lands on the class's name", def_line and def_line.start.line == 0, def)

local refs = at_position("textDocument/references", at("LIMIT", 1), { context = { includeDeclaration = true } })
check("find references lists every use of the constant", refs and #refs == 3, refs)

local highlights = at_position("textDocument/documentHighlight", at("side", 3))
check("a field's uses are highlighted together", highlights and #highlights == 4, highlights)

-- Completion after a dot, on a parameter whose type is a class of this file.
local typed = vim.deepcopy(MAIN)
table.insert(typed, 21, "    b.")
set_lines(typed)
local completion = at_position("textDocument/completion", { line = 20, character = 6 })
local items = completion and (completion.items or completion) or {}
local labels = vim.tbl_map(function(i)
  return i.label
end, items)
check(
  "completion after a dot offers the class's members",
  vim.tbl_contains(labels, "grow") and vim.tbl_contains(labels, "side"),
  labels
)
set_lines(MAIN)

local help = at_position("textDocument/signatureHelp", { line = 24, character = 16 })
local signature = help and help.signatures and help.signatures[1] and help.signatures[1].label or ""
check("signature help names the call being written", signature:find("measure", 1, true) ~= nil, help)

local symbols = ask("textDocument/documentSymbol", { textDocument = doc() }) or {}
local names = vim.tbl_map(function(s)
  return s.name
end, symbols)
check("the outline lists the file's declarations", vim.tbl_contains(names, "Box") and vim.tbl_contains(names, "measure"), names)

check("inlay hints are on once the server attaches", vim.lsp.inlay_hint.is_enabled({ bufnr = buf }))

local messy = vim.deepcopy(MAIN)
messy[3] = "const   LIMIT :integer=3"
set_lines(messy)
vim.lsp.buf.format({ bufnr = buf, async = false, timeout_ms = 10000 })
check("format document lays the file out as saule fmt does", vim.deep_equal(lines(), MAIN), lines())

-- ── nothing fails, wherever and whenever it is asked ────────────────────────

local POSITIONAL = {
  "textDocument/hover",
  "textDocument/definition",
  "textDocument/references",
  "textDocument/documentHighlight",
  "textDocument/completion",
  "textDocument/signatureHelp",
}

local function ask_everything(pos, problems)
  for _, method in ipairs(POSITIONAL) do
    local extra = method == "textDocument/references" and { context = { includeDeclaration = true } } or nil
    local _, err = at_position(method, pos, extra)
    if err then
      problems[#problems + 1] = ("%s at %d:%d: %s"):format(method, pos.line, pos.character, vim.inspect(err))
    end
  end
end

set_lines(MAIN)
local problems = {}
for l, text in ipairs(MAIN) do
  for c = 0, #text do
    ask_everything({ line = l - 1, character = c }, problems)
  end
end
check("every request answers at every position", #problems == 0, problems)

-- Typed out a line and a half at a time, with the cursor at the end.
problems = {}
for l = 1, #MAIN do
  local prefix = vim.list_slice(MAIN, 1, l)
  local next_line = MAIN[l + 1]
  if next_line then
    prefix[#prefix + 1] = next_line:sub(1, math.floor(#next_line / 2))
  end
  set_lines(prefix)
  ask_everything({ line = #prefix - 1, character = #prefix[#prefix] }, problems)
  local _, err = ask("textDocument/documentSymbol", { textDocument = doc() })
  if err then
    problems[#problems + 1] = "documentSymbol: " .. vim.inspect(err)
  end
end
check("every request answers while the file is typed out", #problems == 0, problems)
check("the server is still running", not client:is_stopped())

set_lines(MAIN)
check(
  "and the finished file is clean again",
  wait(function()
    return #messages() == 0 and true or nil
  end, 10000) ~= nil,
  messages()
)

client:stop(true)
print(string.format("\n%d checks, %d failure(s)", passed + failed, failed))
os.exit(failed == 0 and 0 or 1)
