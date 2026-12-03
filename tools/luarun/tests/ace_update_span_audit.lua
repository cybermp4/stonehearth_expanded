-- ace_update_span_audit.lua - after an ACE update: every same_span pin in our mod files, checked against the old and the
-- new ACE (2026-11-26, ACE 0.9.6.21b -> 0.9.6.22). Function spans come from the compiled chunk (string.dump: each
-- function's linedefined / lastlinedefined, exactly as debug.getinfo reports them in game), never from guessing at the
-- text. "Layout only" = the same text once comments, whitespace and a comma before a closing bracket are left out (ACE
-- 0.9.6.22 re-indented and re-wrapped whole files). Per pin:
--   MATCH         the new ACE file has a function at the same lines with the same text (or layout only): the fix still
--                 applies as tested
--   SAME-SPAN-NEW-BODY  same lines, different text: the guard still matches but the body changed (DANGER: the fix would
--                 replace ACE's new code) - must be re-checked by hand
--   MOVED c-d     the same text (or layout only) now at lines c-d: the guard stands down; re-anchor = new numbers (and
--                 re-run the tests)
--   BOTH-VERSIONS the pin already lists the new ACE's lines (a fix that knows both versions), and the function's text
--                 differs between them: the fix must handle both (checked when the second pair was added)
--   CHANGED c-d   a function with the same first line at c-d but other text: stands down; the fix needs a new look
--   GONE          no function with that first line in the new file (renamed / removed): stands down; new look
--   FILE-GONE     the file is not in the new ACE
--   stock         the pinned function is in the stock game (not in ACE): not touched by the update, unless the new
--                 ACE overrides that file (then it is reported as ACE-OVERRIDES-NOW)
--   ?             the pin's arguments are not literals / known constants, or no file has a function there: by hand
-- Pins are tagged with their fix (the last "local function fix_<name>(" before them) and its PATCH number from the
-- file's header index ("--   <name>   PATCH <n>"). Table-driven pins (arguments that are not literals or local / table
-- constants) are listed as "?" and must be checked by hand.
-- Usage: luarun.exe <lua dll> ace_update_span_audit.lua <old ACE stonehearth_ace dir> <new ACE dir> <stock stonehearth
--        dir> <stock radiant dir> <mod file> [<mod file> ...]
-- Output: one line per pin, then counts. Exit status is not used (a report, not a test).
local OLD, NEW, STOCK, RAD = arg[1], arg[2], arg[3], arg[4]
local MODS = {}
for i = 5, #arg do MODS[#MODS + 1] = arg[i] end
assert(#MODS > 0, 'usage: <old ACE dir> <new ACE dir> <stock stonehearth dir> <stock radiant dir> <mod file> ...')

local function read(p) local f = io.open(p, 'rb'); if not f then return nil end; local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function lines_of(s) local t = {}; for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end; return t end
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

-- ---- Lua 5.1 bytecode: every function's (linedefined, lastlinedefined) ----------------------------------------------
local function dump_spans(src, name)
   local fn, err = loadstring(src, '@' .. name)
   if not fn then return nil, err end
   local b = string.dump(fn)
   local pos = 1
   local function byte() local v = b:byte(pos); pos = pos + 1; return v end
   assert(b:sub(1, 4) == '\27Lua' and b:byte(5) == 0x51, 'not Lua 5.1 bytecode')
   local little, sz_int, sz_size, sz_ins, sz_num = b:byte(7), b:byte(8), b:byte(9), b:byte(10), b:byte(11)
   assert(little == 1, 'big-endian bytecode')
   pos = 13
   local function int_n(n) local v, m = 0, 1; for i = 0, n - 1 do v = v + b:byte(pos + i) * m; m = m * 256 end; pos = pos + n; return v end
   local function int() return int_n(sz_int) end
   local function size() return int_n(sz_size) end
   local function str() local n = size(); local s = n > 0 and b:sub(pos, pos + n - 2) or nil; pos = pos + n; return s end
   local spans = {}
   local function func(top)
      str()
      local first, last = int(), int()
      pos = pos + 4                                   -- nups, numparams, is_vararg, maxstacksize
      local ncode = int(); pos = pos + ncode * sz_ins
      local nk = int()
      for _ = 1, nk do
         local t = byte()
         if t == 1 then pos = pos + 1 elseif t == 3 then pos = pos + sz_num elseif t == 4 then str() end
      end
      local np = int()
      for _ = 1, np do func(false) end
      local nline = int(); pos = pos + nline * sz_int
      local nloc = int(); for _ = 1, nloc do str(); int(); int() end
      local nup = int(); for _ = 1, nup do str() end
      if not top then spans[#spans + 1] = { first, last } end
   end
   func(true)
   return spans
end

local file_cache = {}
local function file_info(path)
   if file_cache[path] ~= nil then return file_cache[path] or nil end
   local src = read(path)
   if not src then file_cache[path] = false; return nil end
   local spans, err = dump_spans(src, path)
   local info = { src = src, lines = lines_of(src), spans = spans or {}, err = err, at = {} }
   for _, s in ipairs(info.spans) do info.at[s[1] .. '-' .. s[2]] = true end
   file_cache[path] = info
   return info
end
local function body(info, a, b) return table.concat(info.lines, '\n', a, math.min(b, #info.lines)) end
-- the text without layout: comments, whitespace and a comma before a closing bracket do not count (ACE 0.9.6.22
-- re-indented and re-wrapped whole files)
local function bare(s)
   s = s:gsub('%-%-%[%[.-%]%]', ''):gsub('%-%-[^\n]*', ''):gsub('%s+', ''):gsub(',([}%)])', '%1')
   return s
end

-- ---- every file of a tree (for bare-name pins) ----------------------------------------------------------------------
local function list_files(dir)
   local t = {}
   local p = io.popen('cmd /c dir /s /b /a-d "' .. dir:gsub('/', '\\') .. '\\*.lua" 2>nul')
   for l in p:lines() do t[#t + 1] = (l:gsub('\\', '/')) end
   p:close()
   return t
end
local function norm(d) return (d:gsub('\\', '/'):gsub('/$', '')) end
OLD, NEW, STOCK, RAD = norm(OLD), norm(NEW), norm(STOCK), norm(RAD)
local old_files, stock_files, rad_files = list_files(OLD), list_files(STOCK), list_files(RAD)
local function rel(path, root) return path:sub(#root + 2) end

-- ACE manifest overrides (stock path -> ACE file), old and new
local function overrides(dir)
   local t = {}
   local m = read(dir .. '/manifest.json') or ''
   local block = m:match('"overrides"%s*:%s*(%b{})') or ''
   for k, v in block:gmatch('"([^"]+)"%s*:%s*"([^"]+)"') do t[k] = v end
   return t
end
local OV_OLD, OV_NEW = overrides(OLD), overrides(NEW)

-- candidates for a pin's file argument: { kind = 'ace' | 'stock', rel = path inside the tree }
local function candidates(frag)
   local c = {}
   local function ends(path) return path == frag or path:sub(-(#frag + 1)) == '/' .. frag end
   -- an ACE file whose path ends with the fragment (ACE also carries radiant/... and stonehearth/... overrides)
   for _, f in ipairs(old_files) do local r = rel(f, OLD); if ends(r) or ends('stonehearth_ace/' .. r) then c[#c + 1] = { kind = 'ace', rel = r } end end
   if frag:sub(1, 16) == 'stonehearth_ace/' then if #c == 0 then c[#c + 1] = { kind = 'ace', rel = frag:sub(17) } end; return c end
   if frag:sub(1, 12) == 'stonehearth/' then c[#c + 1] = { kind = 'stock', rel = frag:sub(13) }; return c end
   if frag:sub(1, 8) == 'radiant/' then c[#c + 1] = { kind = 'radiant', rel = frag:sub(9) }; return c end
   for _, f in ipairs(stock_files) do local r = rel(f, STOCK); if ends(r) then c[#c + 1] = { kind = 'stock', rel = r } end end
   for _, f in ipairs(rad_files) do local r = rel(f, RAD); if ends(r) then c[#c + 1] = { kind = 'radiant', rel = r } end end
   return c
end

-- ---- the pins: same_span(<fn expr>, <file>, <first>, <last>) in our mod files ---------------------------------------
local function split_args(s)   -- top-level commas of an argument list (parens, braces, strings)
   local args, depth, cur, i, q = {}, 0, {}, 1, nil
   while i <= #s do
      local ch = s:sub(i, i)
      if q then
         cur[#cur + 1] = ch
         if ch == '\\' then cur[#cur + 1] = s:sub(i + 1, i + 1); i = i + 1 elseif ch == q then q = nil end
      elseif ch == "'" or ch == '"' then q = ch; cur[#cur + 1] = ch
      elseif ch == '(' or ch == '{' or ch == '[' then depth = depth + 1; cur[#cur + 1] = ch
      elseif ch == ')' or ch == '}' or ch == ']' then
         if depth == 0 then args[#args + 1] = trim(table.concat(cur)); return args, i end
         depth = depth - 1; cur[#cur + 1] = ch
      elseif ch == ',' and depth == 0 then args[#args + 1] = trim(table.concat(cur)); cur = {}
      else cur[#cur + 1] = ch end
      i = i + 1
   end
   return nil
end

local results, counts = {}, {}
local function add(tag, verdict, detail)
   counts[verdict] = (counts[verdict] or 0) + 1
   results[#results + 1] = string.format('%-20s %s%s', verdict, tag, detail and ('  ' .. detail) or '')
end

for _, mod_path in ipairs(MODS) do
   local text = assert(read(mod_path), 'cannot read ' .. mod_path)
   local name = mod_path:match('([^/\\]+)$')
   -- constants: the nearest definition before the pin (a name can be defined in several fixes); table fields
   -- (AD.GML_FILE = ...) by their last name
   local defs = {}
   local function def(key, value, at) local t = defs[key] or {}; defs[key] = t; t[#t + 1] = { at = at, v = value } end
   for at, k, v in text:gmatch("()local%s+([%w_]+)%s*=%s*'([^']*)'") do def(k, v, at) end
   for at, k, v in text:gmatch('()local%s+([%w_]+)%s*=%s*"([^"]*)"') do def(k, v, at) end
   for at, k, v in text:gmatch('()local%s+([%w_]+)%s*=%s*(%d+)%s') do def(k, tonumber(v), at) end
   for at, k, v in text:gmatch("[%s,{]()([%w_]+)%s*=%s*'([^']*)'") do def('.' .. k, v, at) end
   local pin_at = 0
   local consts = setmetatable({}, { __index = function(_, key)
      local best
      for _, d in ipairs(defs[key] or {}) do if d.at < pin_at and (not best or d.at > best.at) then best = d end end
      return best and best.v
   end })
   local mlines = lines_of(text)
   local line_at, n = {}, 0
   for i, l in ipairs(mlines) do line_at[n + 1] = i; n = n + #l + 1 end
   local function line_of(pos) local best = 1; for start, ln in pairs(line_at) do if start <= pos and ln > best then best = ln end end; return best end
   -- the fix each line belongs to
   -- the fix each line belongs to (the last "local function fix_<name>(" before it), with its PATCH number from the
   -- file's header index ("--   <name>   PATCH <n>")
   local patch_of = {}
   for i = 1, math.min(#mlines, 400) do
      local nm, p = mlines[i]:match('^%-%-%s+([%w_]+)%s+PATCH (%d+)')
      if nm and not patch_of[nm] then patch_of[nm] = p end
   end
   local fix_at, current = {}, '?'
   for i, l in ipairs(mlines) do
      local f = l:match('^%s*local function fix_([%w_]+)%(') or l:match('^function [%w_]+%.([%w_]+)%(%)$')
            or l:match('^local function ([%w_]+)%(')   -- a top-level helper: its pins are tagged with its name
      if f then current = (patch_of[f] and ('PATCH ' .. patch_of[f] .. ' ') or '') .. f end
      fix_at[i] = current
   end
   local from = 1
   while true do
      local s, e = text:find('same_span%(', from)
      if not s then break end
      pin_at = s
      from = e + 1
      local ln = line_of(s)
      local mline = mlines[ln] or ''
      if not (mline:match('^%s*local%s+function%s+same_span') or mline:match('^%s*%-%-')) then (function ()
         local args = split_args(text:sub(e + 1))
         local tag = string.format('%s:%d [%s]', name, ln, fix_at[ln])
         -- same_span(fn, file, first, last [, first2, last2, ...]): one line pair per ACE version the fix knows
         if not args or #args < 4 or #args % 2 ~= 0 then add(tag, '?', 'arguments not parsed') return end
         local fexpr, farg = args[1], args[2]
         local frag = farg:match("^'([^']+)'$") or farg:match('^"([^"]+)"$') or consts[farg] or consts[farg:match('(%.[%w_]+)$') or '']
         local pairs_ = {}
         for i = 3, #args - 1, 2 do
            pairs_[#pairs_ + 1] = { tonumber(args[i]) or consts[args[i]], tonumber(args[i + 1]) or consts[args[i + 1]] }
         end
         local a, b = pairs_[1][1], pairs_[1][2]
         local listed = {}
         for _, p in ipairs(pairs_) do listed[#listed + 1] = tostring(p[1]) .. '-' .. tostring(p[2]) end
         tag = tag .. ' ' .. fexpr:gsub('%s+', ' ') .. ' @ ' .. tostring(frag or farg) .. ':' .. table.concat(listed, ' / ')
         for _, p in ipairs(pairs_) do
            if type(p[1]) ~= 'number' or type(p[2]) ~= 'number' then a = nil end
         end
         if type(frag) ~= 'string' or type(a) ~= 'number' or type(b) ~= 'number' then add(tag, '?', 'file / lines not literal') return end
         -- which file defines a function at one of the listed line pairs in the old tree (that pair is the old pin)
         local hit
         for _, c in ipairs(candidates(frag)) do
            local root = c.kind == 'ace' and OLD or c.kind == 'radiant' and RAD or STOCK
            local info = file_info(root .. '/' .. c.rel)
            for _, p in ipairs(pairs_) do
               if info and info.at[p[1] .. '-' .. p[2]] then hit = c; a, b = p[1], p[2]; break end
            end
            if hit then break end
         end
         -- a pin that already lists the new ACE's lines: report it as such when one of its pairs is a function there
         -- with the old pair's text (the fix knows both versions)
         local new_pair
         if hit and hit.kind == 'ace' and #pairs_ > 1 then
            local newinfo = file_info(NEW .. '/' .. hit.rel)
            local oldinfo = file_info(OLD .. '/' .. hit.rel)
            for _, p in ipairs(pairs_) do
               if newinfo and newinfo.at[p[1] .. '-' .. p[2]] then new_pair = p; break end
            end
            if new_pair and oldinfo and newinfo and (new_pair[1] ~= a or new_pair[2] ~= b) then
               local same = bare(body(newinfo, new_pair[1], new_pair[2])) == bare(body(oldinfo, a, b))
               add(tag, same and 'MATCH' or 'BOTH-VERSIONS', hit.rel .. string.format(' (the pin lists the new lines %d-%d%s)',
                     new_pair[1], new_pair[2], same and '' or '; the new text differs from the old pair\'s, so the fix must handle both'))
               return
            end
         end
         if not hit then
            -- a pin for a function only the new ACE has (a fix variant written for the new version)
            for _, c in ipairs(candidates(frag)) do
               local info = c.kind == 'ace' and file_info(NEW .. '/' .. c.rel)
               for _, p in ipairs(pairs_) do
                  if info and info.at[p[1] .. '-' .. p[2]] then
                     add(tag, 'MATCH', c.rel .. ' (a function only the new ACE has: a variant for it)')
                     return
                  end
               end
            end
            add(tag, '?', 'no function at these lines in the old ACE or the stock file')
            return
         end
         if hit.kind ~= 'ace' then
            local full = (hit.kind == 'radiant' and 'radiant/' or 'stonehearth/') .. hit.rel
            local ov_new, ov_old = OV_NEW[full], OV_OLD[full]
            if ov_new and ov_new ~= ov_old then add(tag, 'ACE-OVERRIDES-NOW', 'new ACE overrides ' .. full .. ' with ' .. ov_new)
            else add(tag, 'stock', full .. (ov_old and (' (ACE overrides it in both: ' .. ov_old .. ')') or '')) end
            return
         end
         local old = file_info(OLD .. '/' .. hit.rel)
         local new = file_info(NEW .. '/' .. hit.rel)
         if not new then add(tag, 'FILE-GONE', hit.rel) return end
         if new.err then add(tag, '?', 'new file does not compile: ' .. tostring(new.err)) return end
         local old_body = body(old, a, b)
         if new.at[a .. '-' .. b] then
            if body(new, a, b) == old_body then add(tag, 'MATCH', hit.rel)
            elseif bare(body(new, a, b)) == bare(old_body) then add(tag, 'MATCH', hit.rel .. ' (layout only)')
            else add(tag, 'SAME-SPAN-NEW-BODY', hit.rel) end
            return
         end
         local head = trim(old.lines[a] or '')
         local same, other = nil, {}
         for _, sp in ipairs(new.spans) do
            if trim(new.lines[sp[1]] or '') == head then
               if body(new, sp[1], sp[2]) == old_body then same = sp else other[#other + 1] = sp end
            end
         end
         if same then add(tag, 'MOVED', string.format('%s now %d-%d (%+d)', hit.rel, same[1], same[2], same[1] - a))
         elseif #other == 1 and bare(body(new, other[1][1], other[1][2])) == bare(old_body) then
            add(tag, 'MOVED', string.format('%s now %d-%d (%+d), layout only', hit.rel, other[1][1], other[1][2], other[1][1] - a))
         elseif #other == 1 then add(tag, 'CHANGED', string.format('%s now %d-%d (was %d lines, now %d)', hit.rel, other[1][1], other[1][2], b - a + 1, other[1][2] - other[1][1] + 1))
         elseif #other > 1 then
            local l = {}; for _, sp in ipairs(other) do l[#l + 1] = sp[1] .. '-' .. sp[2] end
            add(tag, 'CHANGED', hit.rel .. ' first line found at ' .. table.concat(l, ', ') .. ' (ambiguous)')
         else add(tag, 'GONE', hit.rel .. ': "' .. head:sub(1, 80) .. '"') end
      end)() end
   end
end
for _, l in ipairs(results) do print(l) end
local order = { 'MATCH', 'BOTH-VERSIONS', 'MOVED', 'CHANGED', 'SAME-SPAN-NEW-BODY', 'GONE', 'FILE-GONE', 'ACE-OVERRIDES-NOW', 'stock', '?' }
local parts = {}
for _, k in ipairs(order) do if counts[k] then parts[#parts + 1] = k .. ' ' .. counts[k] end end
print('COUNTS: ' .. table.concat(parts, ', ') .. ' (of ' .. #results .. ' pins)')
