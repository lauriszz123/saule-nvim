" Vim syntax file for Saule
" Language: Saule
" Maintainer: saule
" Filenames: *.sau

if exists("b:current_syntax")
  finish
endif

syntax case match

" ── Catch-all variable (low priority — defined first so later rules win) ─
syntax match  sauleVariable    "\<[a-z_][A-Za-z0-9_]*\>"

" ── Operators / punctuation ─────────────────────────────────────────────
" Order matters: longer / more specific patterns are defined *after* the
" shorter ones so they win the tie-break at the same start column.
syntax match  sauleOperator   "\.\.\.\|\.\.\|[+\-*/%^=#]"
syntax match  sauleNullable   "??\|?\.\|[!?]"
syntax match  sauleBracket    "[(){}\[\]]"
" A lone `.` only: `..` and `...` are operators, and a later rule wins a tie
" at the same column, so this must not match the first dot of either.
syntax match  sauleDelimiter  "[,;:]\|\.\@1<!\.\.\@!"
" Comparison operators (`==`, `!=`, `<=`, `>=`, `<`, `>`).
syntax match  sauleCompare    "==\|!=\|<=\|>=\|[<>]"
" Arrows are their own thing so they can be coloured distinctly from
" comparisons (return-type `->` and lambda `=>`).
syntax match  sauleArrow      "->\|=>"
" Bitwise operators (`&`, `|`, `~`, `<<`, `>>`). Defined after `sauleCompare`
" so `<<` and `>>` win over the single `<` / `>` at the same start column;
" `<=` and `>=` are unaffected because neither matches here.
syntax match  sauleBitwise    "<<\|>>\|[&|~]"
" Compound assignment (`+=`, `-=`, `*=`, `/=`, `%=`, `^=`, `..=`, `&=`, `|=`,
" `<<=`, `>>=`). Defined last so it wins the tie-break against `sauleOperator`
" and `sauleBitwise` at the same start column — otherwise `..=` would
" highlight as `..` followed by a stray `=`, and `<<=` as `<<` plus one.
syntax match  sauleOperator   "<<=\|>>=\|\.\.=\|[+\-*/%^&|]="

" ── Numbers ─────────────────────────────────────────────────────────────
" Mirrors `Lexer::number` in crates/saule-lexer: hex and binary prefixes take
" `_` separators, the fractional part needs a digit on both sides of the dot
" (so `1..2` stays concatenation), the integer part may be omitted, and an
" `f`/`F` suffix forces a float. An exponent (`1e9`, `1.5e-3`, `6E+23`) makes
" a float too, and needs a digit after the `e` and its optional sign.
" The plain integer comes first: a later rule wins a tie at the same column,
" and `1.5` has to be one float, not the integer `1`, a dot and a `5`.
syntax match  sauleNumber      "\<\d\+\>"
syntax match  sauleNumber      "\<0[xX][0-9a-fA-F_]\+\>"
syntax match  sauleNumber      "\<0[bB][01_]\+\>"
syntax match  sauleFloat       "\<\d\+\.\d\+[fF]\=\>"
syntax match  sauleFloat       "\%([[:alnum:]_.]\)\@<!\.\d\+[fF]\=\>"
syntax match  sauleFloat       "\<\d\+[fF]\>"
syntax match  sauleFloat       "\<\d\+\%(\.\d\+\)\=[eE][+-]\=\d\+[fF]\=\>"
syntax match  sauleFloat       "\%([[:alnum:]_.]\)\@<!\.\d\+[eE][+-]\=\d\+[fF]\=\>"

" ── Strings ─────────────────────────────────────────────────────────────
" Both quote styles, as in Lua: only the delimiter that opened the literal
" closes it, so the other quote needs no escaping inside.
syntax region sauleString      start=+"+ skip=+\\.+ end=+"+ contains=sauleEscape,sauleInterp
syntax region sauleString      start=+'+ skip=+\\.+ end=+'+ contains=sauleEscape,sauleInterp
syntax match  sauleEscape      "\\." contained
" `${…}` in a quoted string is code, strings inside it included. `\${` is an
" escape and text. The `}` of a table inside the value is not its end: a
" `{` opens a region of its own, which takes the next `}`. A `:spec` with
" no bracket open, just before the `}`, is the value's format. All three
" are defined after `sauleBracket` and `sauleDelimiter`, so they win a tie at
" the same column. `ALLBUT` and not `TOP`: `contains=TOP,a` means every
" top-level group *but* `a`, and these two are contained.
syntax region sauleInterp      matchgroup=sauleInterpDelim start=+\${+ end=+}+ oneline contained
                              \ contains=ALLBUT,sauleEscape,sauleInterp
syntax region sauleInterpBraces matchgroup=sauleBracket start=+{+ end=+}+ oneline contained
                              \ contains=ALLBUT,sauleEscape,sauleInterp,sauleFormat
syntax match  sauleFormat      ":[-+ 0#]*\d*\%(\.\d*\)\=\a\ze}" contained
" `[[ … ]]` and `[==[ … ]==]`: a multi-line string, the text as written with
" no escapes, closed only by the bracket with as many `=`.
syntax region sauleString      start=+\[\z(=*\)\[+ end=+\]\z1\]+

" ── Types ───────────────────────────────────────────────────────────────
" No `function`: a function's type is its signature, written `fn(...) -> T`,
" and `fn` is already highlighted as a declaration keyword.
syntax keyword sauleType        integer float string boolean any byte bytes
                              \ table userdata thread
syntax match   sauleTypeName    "\<[A-Z][A-Za-z0-9_]*\>"

" ── Functions ───────────────────────────────────────────────────────────
" `fn name` (handles `fn name<T, U>` too — the `<...>` simply isn't captured).
syntax match   sauleFunction    "\<fn\>\s\+\zs[A-Za-z_][A-Za-z0-9_]*"
" Direct call: `ident(`. And generic call: `ident<T>(`, where the trailing
" `(` is what separates it from `a < b`. One level of nesting is allowed, so
" `filter<table<integer>>(xs)` counts; the same window the TextMate grammar
" uses in `#generics`.
syntax match   sauleFuncCall    "\<[a-z_][A-Za-z0-9_]*\>\ze\s*("
" A window with `and`, `or` or `not` in it is an expression and no list of
" types: `a < b and c > (d)` compares twice, as it does to the parser.
syntax match   sauleFuncCall    "\<[a-z_][A-Za-z0-9_]*\>\ze\s*<\%([^<>]*\<\%(and\|or\|not\)\>\)\@![^<>]*\%(<[^<>]*>[^<>]*\)*>\s*("

" A `table<...>` type is a bracketed list, not a run of comparisons, and the
" `>>` closing a nested one is two brackets rather than a right shift. The
" region nests via `contains=sauleGeneric`, so the inner list eats its own `>`
" and `table<table<string>>` stops highlighting as a shift. Anchored on
" `table` alone: it is the one generic head that cannot be a variable being
" compared, so `table <` is never a less-than.
syntax region  sauleGeneric matchgroup=sauleDelimiter
                              \ start="\%(\<table\>\s*\)\@<=<" end=">" oneline
                              \ contains=sauleGeneric,sauleType,sauleTypeName,sauleNullable,
                              \          sauleDelimiter,sauleBracket,sauleArrow,sauleDeclaration

" ── Members ─────────────────────────────────────────────────────────────
" A word written straight after a `.` or a `?.` is a member's name, whatever
" it spells: `String.match(s, p)` calls a function and starts no `match`, and
" `range.end` closes nothing. The parser reads it the same way
" (`Parser::member_name`), and only when nothing stands between the dot and
" the word.
"
" A keyword beats any match that starts where it does, so these start one
" character earlier, at the dot, and paint the dot through `contains`. The
" `\.\@1<!` keeps the second dot of `..` out. `super` is left alone:
" `self.super(...)` is the parent's constructor, not a field. A capitalised
" member (`Shape.Circle`) is left to `sauleTypeName`.
syntax match   sauleMember      "?\=\.\@1<!\.\%(super\>\)\@![a-z_][A-Za-z0-9_]*"
                              \ contains=sauleNullable,sauleDelimiter
syntax match   sauleMethodCall  "?\=\.\@1<!\.\%(super\>\)\@![a-z_][A-Za-z0-9_]*\ze\s*("
                              \ contains=sauleNullable,sauleDelimiter
syntax match   sauleMethodCall  "?\=\.\@1<!\.\%(super\>\)\@![a-z_][A-Za-z0-9_]*\ze\s*<\%([^<>]*\<\%(and\|or\|not\)\>\)\@![^<>]*\%(<[^<>]*>[^<>]*\)*>\s*("
                              \ contains=sauleNullable,sauleDelimiter

" ── Keywords (defined late so they override the variable catch-all) ─────
syntax keyword sauleConditional if else elseif then end
" Pure loop intros stay `Repeat`; structural `do`/`in` get their own group
" so they don't pick up the loud loop colour many themes use for `Repeat`.
syntax keyword sauleRepeat      for while repeat until
syntax keyword sauleStructural  do in
syntax keyword sauleReturn      return
syntax keyword sauleStatement   break continue throw
" `try`, `catch` and `finally` open and divide a block that an `end` closes,
" the way `if` and `else` do. They take the group `end` is in, so the three
" lines of one statement are one colour: as `Statement` they were painted
" apart from their own `end` in most themes.
syntax keyword sauleException   try catch finally
syntax keyword sauleMatch       match case when
syntax keyword sauleDeclaration class interface enum type fn
                              \ local const static export import from as
                              \ extends implements
syntax keyword sauleOperatorKW  and or not is
syntax keyword sauleBoolean     true false
syntax keyword sauleNil         nil
syntax keyword sauleSelf        self super

" ── Comments (block defined last so `--[[` wins over `--` line comment) ─
syntax match  sauleLineComment  "--.*$" contains=@Spell
syntax region sauleBlockComment start=+--\[\z(=*\)\[+ end=+\]\z1\]+ contains=@Spell

" ── Highlight links ─────────────────────────────────────────────────────
highlight default link sauleBlockComment Comment
highlight default link sauleLineComment  Comment
highlight default link sauleString       String
highlight default link sauleEscape       SpecialChar
highlight default link sauleInterpDelim  Special
highlight default link sauleFormat       SpecialChar
highlight default link sauleFloat        Float
highlight default link sauleNumber       Number
highlight default link sauleConditional  Conditional
highlight default link sauleRepeat       Keyword
highlight default link sauleStructural   Keyword
highlight default link sauleReturn       @keyword.return
highlight default link sauleStatement    Statement
highlight default link sauleException    Conditional
highlight default link sauleMatch        Conditional
highlight default link sauleDeclaration  Keyword
highlight default link sauleOperatorKW   Operator
highlight default link sauleBoolean      Boolean
highlight default link sauleNil          Constant
if has('nvim')
  highlight default link sauleSelf       @variable.builtin
else
  highlight default link sauleSelf       Special
endif
highlight default link sauleType         Type
highlight default link sauleTypeName     Type
highlight default link sauleFunction     Function
highlight default link sauleFuncCall     Function
highlight default link sauleMethodCall   Function
highlight default link sauleMember       sauleVariable
highlight default link sauleBitwise      Operator
highlight default link sauleBracket      Delimiter
highlight default link sauleDelimiter    Delimiter

" ── Explicit fallback palette ───────────────────────────────────────────
" Direct `highlight` (not `highlight default link`) so these paint visibly
" even when the user's colourscheme doesn't give the linked group a strong
" colour. Variables, operators, nullables, comparisons, and arrows each get
" their own hue so they read at a glance. Tweak to taste.
highlight sauleVariable   ctermfg=15  guifg=#c0caf5
highlight sauleOperator   ctermfg=14  guifg=#89ddff
highlight sauleOperatorKW ctermfg=13  guifg=#bb9af7
highlight sauleNullable   ctermfg=13  guifg=#bb9af7
highlight sauleCompare    ctermfg=9   guifg=#f7768e
highlight sauleBitwise    ctermfg=14  guifg=#89ddff
highlight sauleArrow      ctermfg=13  guifg=#bb9af7

let b:current_syntax = "saule"
