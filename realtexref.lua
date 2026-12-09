-- realtexref.lua
-- Slim Pandoc Lua filter consuming the structured sidecar file (`.realtexref`)
-- emitted by `realtexref.tex`. Zero LaTeX `.aux` parsing required.
--
-- Usage:
--   1) Compile with zero edits to paper.tex:
--      pdflatex -jobname=paper '\input{realtexref.tex}\input{paper.tex}'
--   2) Convert with Pandoc:
--      pandoc -f latex -L realtexref.lua -M realtexref=paper.realtexref paper.tex -t html
--
-- Optional metadata:
--   -M realtexref-tag-equations=true|false   (inject \tag{num} on DisplayMath; default: true)
--   -M realtexref-strict=true|false          (error on unresolved \ref keys; default: false)

local labels = {}        -- key -> { num, kind, title }
local sections = {}      -- ordered list of { level, num, kind, title }
local theorems = {}      -- ordered list of { env, num, head, note }
local equations = {}     -- ordered list of { env, num, label }
local theorem_envs = {}  -- env -> true

local sec_idx = 1
local thm_idx = 1
local eq_idx = 1

local tag_equations = true
local strict_mode = false

local KIND_NAMES = {
  theorem       = { s = "theorem",     p = "theorems",     S = "Theorem",     P = "Theorems" },
  lemma         = { s = "lemma",       p = "lemmas",       S = "Lemma",       P = "Lemmas" },
  proposition   = { s = "proposition", p = "propositions", S = "Proposition", P = "Propositions" },
  corollary     = { s = "corollary",   p = "corollaries",  S = "Corollary",   P = "Corollaries" },
  definition    = { s = "definition",  p = "definitions",  S = "Definition",  P = "Definitions" },
  conjecture    = { s = "conjecture",  p = "conjectures",  S = "Conjecture",  P = "Conjectures" },
  remark        = { s = "remark",      p = "remarks",      S = "Remark",      P = "Remarks" },
  example       = { s = "example",     p = "examples",     S = "Example",     P = "Examples" },
  claim         = { s = "claim",       p = "claims",       S = "Claim",       P = "Claims" },
  fact          = { s = "fact",        p = "facts",        S = "Fact",        P = "Facts" },
  note          = { s = "note",        p = "notes",        S = "Note",        P = "Notes" },
  problem       = { s = "problem",     p = "problems",     S = "Problem",     P = "Problems" },
  exercise      = { s = "exercise",    p = "exercises",    S = "Exercise",    P = "Exercises" },
  section       = { s = "section",     p = "sections",     S = "Section",     P = "Sections" },
  subsection    = { s = "section",     p = "sections",     S = "Section",     P = "Sections" },
  subsubsection = { s = "section",     p = "sections",     S = "Section",     P = "Sections" },
  chapter       = { s = "chapter",     p = "chapters",     S = "Chapter",     P = "Chapters" },
  appendix      = { s = "appendix",    p = "appendices",   S = "Appendix",    P = "Appendices" },
  equation      = { s = "equation",    p = "equations",    S = "Equation",    P = "Equations", parens = true },
  figure        = { s = "figure",      p = "figures",      S = "Figure",      P = "Figures" },
  table         = { s = "table",       p = "tables",       S = "Table",       P = "Tables" },
  enumi         = { s = "item",        p = "items",        S = "Item",        P = "Items" },
  enumii        = { s = "item",        p = "items",        S = "Item",        P = "Items" },
}

-- ============================================================================
-- Sidecar `.realtexref` loader (zero TeX parsing)
-- ============================================================================

local function trim(s)
  return (s or ""):match("^%s*(.-)%s*$")
end

local function clean_num(s)
  s = trim(s)
  s = s:gsub("\\protect%s*", "")
  -- Strip a single outer balanced `{...}` (e.g. amsmath \tag{$\star$} -> {$\star $})
  if s:sub(1, 1) == "{" and s:sub(-1) == "}" then
    local depth, ok = 0, true
    for i = 1, #s do
      local c = s:sub(i, i)
      if c == "{" then depth = depth + 1
      elseif c == "}" then
        depth = depth - 1
        if depth == 0 and i < #s then ok = false; break end
      end
    end
    if ok and depth == 0 then
      s = trim(s:sub(2, -2))
    end
  end
  return s
end

-- Split `line` on literal `<|>` into at most `max_fields` parts (tail kept intact).
local function split_fields(line, max_fields)
  local out, start = {}, 1
  for _ = 1, max_fields - 1 do
    local i, j = line:find("<|>", start, true)
    if not i then break end
    out[#out + 1] = line:sub(start, i - 1)
    start = j + 1
  end
  out[#out + 1] = line:sub(start)
  return out
end

local function load_sidecar(path)
  local fh, err = io.open(path, "r")
  if not fh then
    error("realtexref: cannot open '" .. tostring(path) .. "': " .. tostring(err))
  end
  for line in fh:lines() do
    line = line:gsub("\r$", "")
    if line ~= "" then
      local tag = line:sub(1, 1)
      if tag == "S" then
        local f = split_fields(line, 5)
        sections[#sections + 1] = {
          level = tonumber(f[2]) or 1,
          num   = clean_num(f[3]),
          kind  = trim(f[4]),
          title = trim(f[5]),
        }
      elseif tag == "T" then
        local f = split_fields(line, 5)
        local env = trim(f[2])
        theorem_envs[env] = true
        theorems[#theorems + 1] = {
          env  = env,
          num  = clean_num(f[3]),
          head = trim(f[4]),
          note = trim(f[5]),
        }
      elseif tag == "E" then
        local f = split_fields(line, 4)
        equations[#equations + 1] = {
          env   = trim(f[2]),
          num   = clean_num(f[3]),
          label = trim(f[4]),
        }
      elseif tag == "L" then
        local f = split_fields(line, 5)
        local key = trim(f[2])
        if key ~= "" then
          labels[key] = {
            num   = clean_num(f[3]),
            kind  = trim(f[4]),
            title = trim(f[5]),
          }
        end
      end
    end
  end
  fh:close()
  -- In book/report classes TeX emits level 0 for \chapter, while Pandoc uses level 1
  -- (shifting \section to 2, \subsection to 3, ...). Normalize when chapters exist.
  local has_chapter = false
  for _, s in ipairs(sections) do
    if s.level == 0 then has_chapter = true; break end
  end
  if has_chapter then
    for _, s in ipairs(sections) do
      s.level = s.level + 1
    end
  end
end

-- ============================================================================
-- Metadata, inline math, and cross-reference formatting helpers
-- ============================================================================

local function meta_bool(val, default)
  if val == nil then return default end
  if type(val) == "boolean" then return val end
  local s = pandoc.utils.stringify(val):lower()
  if s == "false" or s == "0" or s == "no" then return false end
  if s == "true" or s == "1" or s == "yes" then return true end
  return default
end

local function kind_info(kind)
  local k = (kind or ""):lower()
  if KIND_NAMES[k] then return KIND_NAMES[k] end
  if k == "" then return nil end
  local cap = k:sub(1, 1):upper() .. k:sub(2)
  return { s = k, p = k .. "s", S = cap, P = cap .. "s" }
end

-- Convert a string that may contain inline math `$...$` (e.g. from \tag{$\star$}) into Pandoc Inlines.
local function str_with_math(s)
  if not s:find("$", 1, true) then
    return { pandoc.Str(s) }
  end
  local out, i, n = {}, 1, #s
  while i <= n do
    local j = s:find("$", i, true)
    if not j then
      out[#out + 1] = pandoc.Str(s:sub(i))
      break
    end
    local k = s:find("$", j + 1, true)
    if not k then
      out[#out + 1] = pandoc.Str(s:sub(i))
      break
    end
    if j > i then out[#out + 1] = pandoc.Str(s:sub(i, j - 1)) end
    out[#out + 1] = pandoc.Math("InlineMath", trim(s:sub(j + 1, k - 1)))
    i = k + 1
  end
  return out
end

local function make_ref_link(key, text, ref_type)
  local attr = pandoc.Attr("", {}, {
    ["reference-type"] = ref_type or "ref",
    ["reference"] = key,
  })
  return pandoc.Link(str_with_math(text), "#" .. key, "", attr)
end

local function format_num(entry, ref_type)
  if ref_type == "eqref" then return "(" .. entry.num .. ")" end
  if ref_type == "nameref" then return entry.title ~= "" and entry.title or entry.num end
  return entry.num
end

local function resolve_ref(keys, ref_type)
  local resolved = {}
  for _, k in ipairs(keys) do
    local entry = labels[k]
    if not entry then
      if strict_mode then
        error("realtexref: unresolved label '" .. k .. "'")
      end
      return nil
    end
    resolved[#resolved + 1] = { key = k, entry = entry }
  end
  if #resolved == 0 then return nil end

  local capitalize = (ref_type == "ref+Label")
  local with_label = (ref_type == "ref+label" or ref_type == "ref+Label")

  if #resolved == 1 then
    local r = resolved[1]
    local num = format_num(r.entry, ref_type)
    if with_label then
      local info = kind_info(r.entry.kind)
      if info then
        local prefix = capitalize and info.S or info.s
        local body = info.parens and ("(" .. r.entry.num .. ")") or r.entry.num
        return { make_ref_link(r.key, prefix .. "\u{00a0}" .. body, ref_type) }
      end
    end
    return { make_ref_link(r.key, num, ref_type) }
  end

  -- Multi-key references (e.g. \cref{thm:a,thm:b} or \cref{thm:a,lem:b})
  local same_kind = true
  local k0 = resolved[1].entry.kind
  for i = 2, #resolved do
    if resolved[i].entry.kind ~= k0 then same_kind = false; break end
  end

  local out = {}
  local info0 = same_kind and with_label and kind_info(k0) or nil
  if info0 then
    out[#out + 1] = pandoc.Str(capitalize and info0.P or info0.p)
    out[#out + 1] = pandoc.Space()
  end

  for i, r in ipairs(resolved) do
    if i > 1 then
      if i == #resolved then
        out[#out + 1] = pandoc.Str(#resolved == 2 and " and " or ", and ")
      else
        out[#out + 1] = pandoc.Str(", ")
      end
    end
    local text
    if info0 then
      text = info0.parens and ("(" .. r.entry.num .. ")") or r.entry.num
    elseif with_label then
      local info = kind_info(r.entry.kind)
      local prefix = info and (capitalize and info.S or info.s) or nil
      local body = (info and info.parens) and ("(" .. r.entry.num .. ")") or r.entry.num
      text = prefix and (prefix .. "\u{00a0}" .. body) or body
    else
      text = format_num(r.entry, ref_type)
    end
    out[#out + 1] = make_ref_link(r.key, text, ref_type)
  end
  return out
end

-- ============================================================================
-- Pass 1: Synchronize Headers, Theorem Divs, and DisplayMath
-- ============================================================================

local function next_section(level, label_num)
  for i = sec_idx, #sections do
    local s = sections[i]
    if (label_num and s.num == label_num) or (not label_num and s.level == level) then
      sec_idx = i + 1
      return s
    end
  end
  if sec_idx <= #sections then
    local s = sections[sec_idx]
    sec_idx = sec_idx + 1
    return s
  end
  return nil
end

local function next_theorem(env)
  for i = thm_idx, #theorems do
    if theorems[i].env == env then
      thm_idx = i + 1
      return theorems[i]
    end
  end
  return nil
end

local function consume_equation_by_label(key)
  for i = eq_idx, #equations do
    if equations[i].label == key then
      eq_idx = i + 1
      return equations[i]
    end
  end
  return nil
end

local function consume_next_unlabeled_equation()
  for i = eq_idx, #equations do
    if equations[i].label == "" then
      eq_idx = i + 1
      return equations[i]
    end
  end
  return nil
end

-- Hoist first inner label Span / RawInline `\label{...}` onto Div if needed.
local function hoist_div_label(div)
  if div.identifier ~= "" then return div.identifier end
  local found = nil
  div.content = div.content:walk({
    Span = function(sp)
      if not found and sp.identifier ~= "" and #sp.content == 0 and sp.attributes.label then
        found = sp.identifier
        return {}
      end
    end,
    RawInline = function(raw)
      if not found and raw.format:match("tex") then
        local k = raw.text:match("^%s*\\label%s*{([^}]+)}%s*$")
        if k then
          found = trim(k)
          return {}
        end
      end
    end,
  })
  if found then div.identifier = found end
  return found
end

-- Rewrite theorem heading prefix (`Strong` or `Emph` at start of first Para),
-- or synthesize one if Pandoc did not recognize the theorem declaration (e.g. thmtools \declaretheorem).
local function rewrite_theorem_header(div, head_name, num, note)
  if #div.content == 0 or div.content[1].t ~= "Para" then return end
  local inlines = div.content[1].content
  if #inlines == 0 then return end
  local first = inlines[1]

  local new_inlines = { pandoc.Str(head_name) }
  if num ~= "" then
    new_inlines[#new_inlines + 1] = pandoc.Space()
    new_inlines[#new_inlines + 1] = pandoc.Str(num)
  end

  if (first.t == "Strong" or first.t == "Emph") then
    local txt = trim(pandoc.utils.stringify(first))
    if txt == head_name or txt:sub(1, #head_name + 1) == head_name .. " " then
      first.content = new_inlines
      return
    end
  end

  -- Pandoc did not emit a theorem header (e.g. \declaretheorem from thmtools): prepend one.
  local prefix = { pandoc.Strong(new_inlines) }
  if note and note ~= "" then
    prefix[#prefix + 1] = pandoc.Space()
    prefix[#prefix + 1] = pandoc.Str("(" .. note .. ")")
  end
  prefix[#prefix + 1] = pandoc.Str(".")
  prefix[#prefix + 1] = pandoc.Space()
  for i = #prefix, 1, -1 do
    table.insert(inlines, 1, prefix[i])
  end
end

-- Split multi-row math environment body on top-level `\\` (ignoring inner matrix/cases/split).
local function split_top_level_rows(body)
  local rows, cur, depth, i, n = {}, {}, 0, 1, #body
  while i <= n do
    if body:sub(i, i + 6) == "\\begin{" then
      local j = body:find("}", i + 7, true)
      if j then
        depth = depth + 1
        cur[#cur + 1] = body:sub(i, j)
        i = j + 1
      else
        cur[#cur + 1] = body:sub(i, i); i = i + 1
      end
    elseif body:sub(i, i + 4) == "\\end{" then
      local j = body:find("}", i + 5, true)
      if j then
        depth = math.max(0, depth - 1)
        cur[#cur + 1] = body:sub(i, j)
        i = j + 1
      else
        cur[#cur + 1] = body:sub(i, i); i = i + 1
      end
    elseif depth == 0 and body:sub(i, i + 1) == "\\\\" then
      local k = i + 2
      if body:sub(k, k) == "*" then k = k + 1 end
      local opt_end = body:match("^%s*%b[]()", k)
      if opt_end then k = opt_end end
      rows[#rows + 1] = { text = table.concat(cur), sep = body:sub(i, k - 1) }
      cur = {}
      i = k
    else
      cur[#cur + 1] = body:sub(i, i)
      i = i + 1
    end
  end
  rows[#rows + 1] = { text = table.concat(cur), sep = "" }
  return rows
end

local function resolve_equation_num(key)
  if key then
    local e = consume_equation_by_label(key)
    return (e and e.num) or (labels[key] and labels[key].num)
  end
  local e = consume_next_unlabeled_equation()
  return e and e.num
end

local NUMBERED_SINGLE_ENVS = { equation = true, multline = true }
local NUMBERED_MULTI_ENVS  = { align = true, gather = true, flalign = true, alignat = true, eqnarray = true }
local INNER_MATH_ENVS      = { split = true, aligned = true, gathered = true }

local function process_display_math(math_el)
  local text = math_el.text
  local anchors = {}
  local leading_labels = {}

  -- Handle outer subequations wrapper + any leading \label{...} before \begin{...}
  -- (Pandoc strips \begin{subequations}, and Pandoc < 3.8 also strips \begin{equation}.)
  local sub_prefix, sub_inner, sub_suffix =
    text:match("^(%s*\\begin{subequations})(.*)(\\end{subequations}%s*)$")
  local work = sub_inner or text
  while true do
    local k, rest = work:match("^%s*\\label%s*{([^}]+)}(.*)$")
    if not k then break end
    k = trim(k)
    leading_labels[#leading_labels + 1] = k
    anchors[#anchors + 1] = pandoc.Span({}, pandoc.Attr(k))
    work = rest
  end

  local pre, env, body, post =
    work:match("^(%s*\\begin{([%a%*]+)})(.*)(\\end{[%a%*]+}%s*)$")
  if not env or INNER_MATH_ENVS[env] then
    -- Bare display math (`\[...\]`, `$$...$$`, or Pandoc < 3.8 stripped `\begin{equation}`):
    -- resolve via inline or leading `\label{...}` if present.
    local inner_key = work:match("\\label%s*{([^}]+)}")
    local key = (inner_key and trim(inner_key)) or leading_labels[1]
    if not key then return math_el end
    if inner_key then
      inner_key = trim(inner_key)
      anchors[#anchors + 1] = pandoc.Span({}, pandoc.Attr(inner_key))
      work = work:gsub("\\label%s*{[^}]+}", "", 1)
    end
    local num = resolve_equation_num(key)
    if tag_equations and num and num ~= "" and not work:find("\\tag", 1, true) then
      work = trim(work) .. " \\tag{" .. num .. "}"
    end
    math_el.text = work
    anchors[#anchors + 1] = math_el
    return anchors
  end

  local has_explicit_tag = body:find("\\tag", 1, true) ~= nil

  if NUMBERED_MULTI_ENVS[env] then
    local rows = split_top_level_rows(body)
    local rebuilt = {}
    for idx, row in ipairs(rows) do
      local rtext = row.text
      local is_trailing_empty = (idx == #rows and trim(rtext) == "")
      local suppressed = rtext:find("\\nonumber", 1, true) or rtext:find("\\notag", 1, true)
      local row_has_tag = rtext:find("\\tag", 1, true) ~= nil

      local key = rtext:match("\\label%s*{([^}]+)}")
      if key then
        key = trim(key)
        anchors[#anchors + 1] = pandoc.Span({}, pandoc.Attr(key))
        rtext = rtext:gsub("\\label%s*{[^}]+}", "", 1)
      end

      if not is_trailing_empty and (not suppressed or row_has_tag) then
        local num = resolve_equation_num(key)
        if tag_equations and num and num ~= "" and not row_has_tag then
          rtext = rtext:gsub("%s*$", "") .. " \\tag{" .. num .. "} "
        end
      end
      rebuilt[#rebuilt + 1] = rtext .. row.sep
    end
    work = pre .. table.concat(rebuilt) .. post
  elseif NUMBERED_SINGLE_ENVS[env] or has_explicit_tag then
    local suppressed = body:find("\\nonumber", 1, true) or body:find("\\notag", 1, true)
    local key = body:match("\\label%s*{([^}]+)}")
    if key then
      key = trim(key)
      anchors[#anchors + 1] = pandoc.Span({}, pandoc.Attr(key))
      body = body:gsub("\\label%s*{[^}]+}", "", 1)
    end
    if not suppressed or has_explicit_tag then
      local num = resolve_equation_num(key)
      if tag_equations and num and num ~= "" and not has_explicit_tag then
        body = "\n\\tag{" .. num .. "}" .. body
      end
    end
    work = pre .. body .. post
  else
    -- Starred environment without \tag: nothing to number
    return math_el
  end

  math_el.text = sub_inner and (sub_prefix .. work .. sub_suffix) or work
  if #anchors == 0 then return math_el end
  anchors[#anchors + 1] = math_el
  return anchors
end

-- ============================================================================
-- Pass 2: Cross-References (Link + RawInline under +raw_tex)
-- ============================================================================

local function parse_keys(csv)
  local keys = {}
  for k in (csv or ""):gmatch("[^,]+") do
    k = trim(k)
    if k ~= "" then keys[#keys + 1] = k end
  end
  return keys
end

local function rewrite_link(link)
  local ref_type = link.attributes["reference-type"]
  local ref_attr = link.attributes["reference"]
  if not ref_type or not ref_attr then return nil end
  local out = resolve_ref(parse_keys(ref_attr), ref_type)
  if not out then return nil end
  return #out == 1 and out[1] or out
end

local RAW_REF_MAP = {
  ref     = "ref",
  eqref   = "eqref",
  nameref = "nameref",
  autoref = "ref+label",
  cref    = "ref+label",
  Cref    = "ref+Label",
}

local function rewrite_raw_inline(raw)
  if not raw.format:match("tex") then return nil end
  local cmd, arg = raw.text:match("^%s*\\([%a]+)%*?%s*{([^}]+)}%s*$")
  local ref_type = cmd and RAW_REF_MAP[cmd]
  if not ref_type then return nil end
  local out = resolve_ref(parse_keys(arg), ref_type)
  if not out then return nil end
  return #out == 1 and out[1] or out
end

-- ============================================================================
-- Filter Pipeline
-- ============================================================================

return {
  {
    Meta = function(meta)
      local p = meta.realtexref
      if not p then
        error("realtexref: missing required metadata `-M realtexref=<file.realtexref>`")
      end
      tag_equations = meta_bool(meta["realtexref-tag-equations"], true)
      strict_mode   = meta_bool(meta["realtexref-strict"], false)
      load_sidecar(pandoc.utils.stringify(p))
    end,
  },
  {
    Header = function(h)
      local label_entry = (h.identifier ~= "") and labels[h.identifier] or nil
      local sec = next_section(h.level, label_entry and label_entry.num or nil)
      local num = (label_entry and label_entry.num) or (sec and sec.num) or ""
      if num ~= "" then
        h.attributes.number = num
      else
        h.attributes.number = nil
      end
      return h
    end,

    Div = function(div)
      local matched_env = nil
      for _, cls in ipairs(div.classes) do
        if theorem_envs[cls] then matched_env = cls; break end
      end
      if not matched_env then return nil end
      hoist_div_label(div)
      local entry = next_theorem(matched_env)
      if not entry then return nil end
      local num = (div.identifier ~= "" and labels[div.identifier] and labels[div.identifier].num)
                  or entry.num
      rewrite_theorem_header(div, entry.head, num, entry.note)
      return div
    end,

    Math = function(m)
      if m.mathtype == "DisplayMath" then
        return process_display_math(m)
      end
    end,
  },
  {
    Link = rewrite_link,
    RawInline = rewrite_raw_inline,
  },
}
