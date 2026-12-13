-- baked_lines_test.lua - the line audit of our base-game fixes baked into stock files (RC 3 round 3, package P0). A
-- baked fix keeps every line number of the stock file (patches\smod_new\stonehearth\stonehearth_expanded\baked.lua
-- explains why), so for every patched stock Lua file in patches\smod (a "bake"; the legacy bakes below moved lines
-- before that rule and are left out):
--  A. the same line count as stock, and every function of stock at stock's lines: each (linedefined, lastlinedefined)
--     of the stock chunk, from string.dump (exactly what debug.getinfo reports in game), is in the patched chunk too.
--     New functions (on lines that were blank or a comment, or changed in place) are listed, not failed;
--  B. every pin in mods\ (same_span(fn, file, first, last [, first2, last2 ...]) and span_mismatch(name, fn, file, first,
--     last), file and lines literal or constants) whose file is a bake and whose lines are a stock function there:
--       SAME                the patched file has that function at the same lines with the same text
--       SAME-SPAN-NEW-BODY  same lines, other text: the pin still matches but now guards the baked body; listed for the
--                           owning package's test D (the pinned fix must still be right over the new body)
--       MOVED / CHANGED / GONE  the function moved, its last line changed, or it is not there: the pinned fix would stand
--                           down in game: FAILS
--     Pins on a bake whose file or lines are not literals or constants (table-driven) are listed as "?" for a check by
--     hand; pins on legacy bakes are counted, not checked;
--  C. the audit on fixtures: a good bake passes (a body changed in place, a new one-line function, a pin for each verdict),
--     a moved line, a removed function, a longer function and an extra line are each caught.
-- Usage: luarun.exe <lua dll> baked_lines_test.lua <stock stonehearth dir> <stock radiant dir> <patched dir (patches\smod)>
--        <root (holds mods\)> [mutation]
--   mutation = moved (a line of every bake moved below the first function after it) | fixture_moved (a line of the good
--              fixture moved the same way); each must FAIL
local STOCK_SH, STOCK_RAD, PATCHED, ROOT, MUTATION = arg[1], arg[2], arg[3], arg[4], arg[5]
assert(STOCK_SH and STOCK_RAD and PATCHED and ROOT, 'usage: baked_lines_test.lua <stock stonehearth dir> <stock radiant dir> <patched dir> <root> [mutation]')
assert(MUTATION == nil or MUTATION == 'moved' or MUTATION == 'fixture_moved', 'unknown mutation ' .. tostring(MUTATION))

-- Legacy bakes: they moved lines before the line-keeping rule (their pins were moved with them); not audited.
local LEGACY = {
   ['stonehearth/components/building2/client_building.lua'] = true,
   ['stonehearth/components/material/material.lua'] = true,
   ['stonehearth/services/client/building/building_client_service.lua'] = true,
   ['stonehearth/services/client/building_vision/building_vision_service.lua'] = true,
   ['stonehearth/services/client/catalog_client/catalog_client_service.lua'] = true,
   ['stonehearth/services/client/subterranean_view/subterranean_view_service.lua'] = true,
   ['stonehearth/services/server/catalog/catalog_service.lua'] = true,
   ['stonehearth/stonehearth_client.lua'] = true,
   ['stonehearth/stonehearth_server.lua'] = true,
}
-- Stock functions a bake may drop on purpose (an inner closure the fix removes), with the reason:
-- ['stonehearth/<file>.lua'] = { ['<first>-<last>'] = '<reason>' }. A pin on such a function still fails.
local SPAN_EXCEPTIONS = {
}

local checks, fails = 0, 0
local function expect(c, m) checks = checks + 1; if not c then fails = fails + 1; print('FAIL: ' .. m) end end
local function read(p) local f = io.open(p, 'rb'); if not f then return nil end; local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local function lines_of(s)
   local t = {}
   for l in (s .. '\n'):gmatch('([^\n]*)\n') do t[#t + 1] = l end
   if t[#t] == '' then t[#t] = nil end                    -- the file's last newline ends a line, it does not start one
   return t
end
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end
local function norm(d) return (d:gsub('\\', '/'):gsub('/$', '')) end
local function ranges(list)
   local out, i = {}, 1
   while i <= #list do
      local j = i
      while j < #list and list[j + 1] == list[j] + 1 do j = j + 1 end
      out[#out + 1] = (i == j) and tostring(list[i]) or (list[i] .. '-' .. list[j])
      i = j + 1
   end
   return table.concat(out, ',')
end

-- ---- Lua 5.1 bytecode: every function's (linedefined, lastlinedefined), as debug.getinfo reports them ---------------
local function dump_spans(src, name)
   local fn, err = loadstring(src, '@' .. name)
   if not fn then return nil, err end
   local b = string.dump(fn)
   assert(b:sub(1, 4) == '\27Lua' and b:byte(5) == 0x51, 'not Lua 5.1 bytecode')
   local little, sz_int, sz_size, sz_ins, sz_num = b:byte(7), b:byte(8), b:byte(9), b:byte(10), b:byte(11)
   assert(little == 1, 'big-endian bytecode')
   local pos = 13
   local function byte() local v = b:byte(pos); pos = pos + 1; return v end
   local function int_n(n) local v, m = 0, 1; for i = 0, n - 1 do v = v + b:byte(pos + i) * m; m = m * 256 end; pos = pos + n; return v end
   local function int() return int_n(sz_int) end
   local function size() return int_n(sz_size) end
   local function str() local n = size(); local s = n > 0 and b:sub(pos, pos + n - 2) or nil; pos = pos + n; return s end
   local spans = {}
   local function func(top)
      str()
      local first, last = int(), int()
      pos = pos + 4                                         -- nups, numparams, is_vararg, maxstacksize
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
   assert(pos == #b + 1, 'bytecode not read to its end (' .. name .. ')')
   table.sort(spans, function(x, y) if x[1] ~= y[1] then return x[1] < y[1] end return x[2] > y[2] end)
   return spans
end

-- a file's text, lines and function spans; at['a-b'] = how many functions span a-b
local function file_info(src, name)
   local spans, err = dump_spans(src, name)
   local info = { src = src, lines = lines_of(src), spans = spans or {}, err = err, at = {} }
   for _, s in ipairs(info.spans) do local k = s[1] .. '-' .. s[2]; info.at[k] = (info.at[k] or 0) + 1 end
   return info
end
local function body(info, a, b) return table.concat(info.lines, '\n', a, math.min(b, #info.lines)) end

-- ---- A: the shape of one bake ------------------------------------------------------------------------------------------
-- returns problems (each fails) and notes
local function shape(rel, stock, patched, exceptions)
   local problems, notes = {}, {}
   if stock.err then problems[#problems + 1] = 'the stock file does not compile: ' .. tostring(stock.err) return problems, notes end
   if patched.err then problems[#problems + 1] = 'does not compile: ' .. tostring(patched.err) return problems, notes end
   if #stock.lines ~= #patched.lines then
      problems[#problems + 1] = string.format('%d lines, stock has %d', #patched.lines, #stock.lines)
   end
   local left = {}
   for k, n in pairs(patched.at) do left[k] = n end
   for _, s in ipairs(stock.spans) do
      local k = s[1] .. '-' .. s[2]
      if (left[k] or 0) > 0 then
         left[k] = left[k] - 1
      elseif exceptions and exceptions[k] then
         notes[#notes + 1] = 'stock function ' .. k .. ' dropped (allowed: ' .. exceptions[k] .. ')'
      else
         local head = trim(stock.lines[s[1]] or '')
         local now
         for _, p in ipairs(patched.spans) do
            if not stock.at[p[1] .. '-' .. p[2]] and trim(patched.lines[p[1]] or '') == head then now = p break end
         end
         problems[#problems + 1] = string.format('the stock function at %s ("%s") is %s', k, head:sub(1, 60),
               now and ('at ' .. now[1] .. '-' .. now[2] .. ' now') or 'not there any more')
      end
   end
   local new = {}
   for _, p in ipairs(patched.spans) do
      local k = p[1] .. '-' .. p[2]
      if (left[k] or 0) > 0 then left[k] = left[k] - 1; new[#new + 1] = k end
   end
   local changed = {}
   for i = 1, math.max(#stock.lines, #patched.lines) do
      if stock.lines[i] ~= patched.lines[i] then changed[#changed + 1] = i end
   end
   notes[#notes + 1] = 'changed lines ' .. (#changed > 0 and ranges(changed) or 'none')
   if #new > 0 then notes[#notes + 1] = 'new functions at ' .. table.concat(new, ', ') end
   return problems, notes
end

-- ---- B: the pins in a mod file -----------------------------------------------------------------------------------------
local function split_args(s)   -- the top-level arguments of a call (parens, braces, brackets, strings)
   local args, depth, cur, i, q = {}, 0, {}, 1, nil
   while i <= #s do
      local ch = s:sub(i, i)
      if q then
         cur[#cur + 1] = ch
         if ch == '\\' then cur[#cur + 1] = s:sub(i + 1, i + 1); i = i + 1 elseif ch == q then q = nil end
      elseif ch == "'" or ch == '"' then q = ch; cur[#cur + 1] = ch
      elseif ch == '(' or ch == '{' or ch == '[' then depth = depth + 1; cur[#cur + 1] = ch
      elseif ch == ')' or ch == '}' or ch == ']' then
         if depth == 0 then args[#args + 1] = trim(table.concat(cur)); return args end
         depth = depth - 1; cur[#cur + 1] = ch
      elseif ch == ',' and depth == 0 then args[#args + 1] = trim(table.concat(cur)); cur = {}
      else cur[#cur + 1] = ch end
      i = i + 1
   end
   return nil
end

-- every same_span / span_mismatch call of a mod file: { where, fexpr, frag (nil: not literal), pairs (nil: not literal) }
local function pins_of(text, modname)
   -- constants: the nearest definition before the pin (a name can be defined in several fixes); only a whole value
   -- counts (local X = 'a' .. y is not a constant); table fields (AD.FILE = ..., { file = ... }) by their last name
   local defs = {}
   local function def(key, value, at, after)
      local follow = text:match('^[ \t]*(.?.?)', after)
      if not (follow == '' or follow:match('^[\n;,}]') or follow == '--' or follow:match('^\r')) then return end
      local t = defs[key] or {}; defs[key] = t; t[#t + 1] = { at = at, v = value }
   end
   for at, k, v, after in text:gmatch("()local%s+([%w_]+)%s*=%s*'([^'\n]*)'()") do def(k, v, at, after) end
   for at, k, v, after in text:gmatch('()local%s+([%w_]+)%s*=%s*"([^"\n]*)"()') do def(k, v, at, after) end
   for at, k, v, after in text:gmatch('()local%s+([%w_]+)%s*=%s*(%d+)()') do def(k, tonumber(v), at, after) end
   for at, k, v, after in text:gmatch("[%s,{%.]()([%w_]+)%s*=%s*'([^'\n]*)'()") do def('.' .. k, v, at, after) end
   local function const(name, at)
      local best
      for _, d in ipairs(defs[name] or {}) do if d.at < at and (not best or d.at > best.at) then best = d end end
      return best and best.v
   end
   local lines = lines_of(text)
   local starts, n = {}, 0
   for i, l in ipairs(lines) do starts[i] = n + 1; n = n + #l + 1 end
   local function line_of(pos)
      local lo, hi = 1, #starts
      while lo < hi do local mid = math.floor((lo + hi + 1) / 2); if starts[mid] <= pos then lo = mid else hi = mid - 1 end end
      return lo
   end
   local pins = {}
   for _, call in ipairs({ { pat = 'same_span%(', skip = 0 }, { pat = 'span_mismatch%(', skip = 1 } }) do
      local from = 1
      while true do
         local s, e = text:find(call.pat, from)
         if not s then break end
         from = e + 1
         local ln = line_of(s)
         local line = lines[ln] or ''
         local before = s > 1 and text:sub(s - 1, s - 1) or ''
         local col = s - starts[ln] + 1
         local comment = line:find('%-%-')
         if not before:match('[%w_]') and not line:match('^%s*local%s+function%s') and not line:match('^%s*function%s')
               and not (comment and comment < col) then
            local args = split_args(text:sub(e + 1))
            local pin = { where = modname .. ':' .. ln }
            local a = args and { unpack(args, call.skip + 1) }
            if not a or #a < 4 or #a % 2 ~= 0 then
               pin.fexpr = '(arguments not parsed)'
            else
               pin.fexpr = a[1]:gsub('%s+', ' ')
               local farg = a[2]
               pin.frag = farg:match("^'([^']+)'$") or farg:match('^"([^"]+)"$') or const(farg, s)
                     or const(farg:match('(%.[%w_]+)$') or '', s)
               if type(pin.frag) ~= 'string' then pin.frag = nil; pin.farg = farg end
               local ps = {}
               for i = 3, #a - 1, 2 do
                  local x, y = tonumber(a[i]) or const(a[i], s), tonumber(a[i + 1]) or const(a[i + 1], s)
                  if type(x) ~= 'number' or type(y) ~= 'number' then ps = nil break end
                  ps[#ps + 1] = { x, y }
               end
               pin.pairs = ps
               pin.largs = table.concat(a, ', ', 3)
            end
            pins[#pins + 1] = pin
         end
      end
   end
   table.sort(pins, function(x, y)
      local xm, xl = x.where:match('^(.*):(%d+)$'); local ym, yl = y.where:match('^(.*):(%d+)$')
      if xm ~= ym then return xm < ym end
      return tonumber(xl) < tonumber(yl)
   end)
   return pins
end

-- one pin against the bakes: a list of { verdict, text } (empty: the pin is not on a bake)
local FAILING = { MOVED = true, CHANGED = true, GONE = true }
local function check_pin(pin, bakes, order)
   local out = {}
   local tag = pin.where .. ' ' .. pin.fexpr .. ' @ ' .. tostring(pin.frag or pin.farg) .. ':' .. tostring(pin.largs)
   if not pin.frag then
      return { { '?', tag .. '  (file not literal: check by hand)' } }, true
   end
   for _, rel in ipairs(order) do
      local bake = bakes[rel]
      if rel:find(pin.frag, 1, true) then
         if not pin.pairs then
            out[#out + 1] = { '?', tag .. '  (' .. rel .. ', lines not literal: check by hand)' }
         else
            local hit
            for _, p in ipairs(pin.pairs) do
               if bake.stock.at[p[1] .. '-' .. p[2]] then hit = p break end
            end
            if not hit then
               local baked
               for _, p in ipairs(pin.pairs) do if bake.patched.at[p[1] .. '-' .. p[2]] then baked = p end end
               if baked then out[#out + 1] = { 'BAKED-LINES', tag .. '  (' .. rel .. ': the pin names the patched lines)' } end
               -- else: no stock function at these lines: the pin is on another file of that name (ACE's, another mod's)
            elseif bake.legacy then
               out[#out + 1] = { 'LEGACY', tag .. '  (' .. rel .. ', a legacy bake: not checked)' }
            else
               local a, b = hit[1], hit[2]
               if bake.patched.at[a .. '-' .. b] then
                  out[#out + 1] = { body(bake.patched, a, b) == body(bake.stock, a, b) and 'SAME' or 'SAME-SPAN-NEW-BODY', tag .. '  (' .. rel .. ')' }
               else
                  local head = trim(bake.stock.lines[a] or '')
                  local same, other
                  for _, sp in ipairs(bake.patched.spans) do
                     if trim(bake.patched.lines[sp[1]] or '') == head then
                        if body(bake.patched, sp[1], sp[2]) == body(bake.stock, a, b) then same = same or sp else other = other or sp end
                     end
                  end
                  if same then out[#out + 1] = { 'MOVED', tag .. string.format('  (%s: now at %d-%d)', rel, same[1], same[2]) }
                  elseif other then out[#out + 1] = { 'CHANGED', tag .. string.format('  (%s: its first line is at %d-%d now)', rel, other[1], other[2]) }
                  else out[#out + 1] = { 'GONE', tag .. '  (' .. rel .. ': "' .. head:sub(1, 60) .. '" not found)' } end
               end
            end
         end
      end
   end
   return out, false
end

-- the whole audit: bakes = { [rel] = { stock = info, patched = info, legacy = bool } }, mods = { { name, text } }
-- returns { problems = n, verdicts = { [verdict] = n }, lines = report lines, by = { [pin where] = verdict } }
local function audit(bakes, mods, exceptions)
   local R = { problems = 0, verdicts = {}, lines = {}, by = {}, unknown = 0 }
   local order = {}
   for rel in pairs(bakes) do order[#order + 1] = rel end
   table.sort(order)
   for _, rel in ipairs(order) do
      local bake = bakes[rel]
      if bake.legacy then
         R.lines[#R.lines + 1] = 'LEGACY  ' .. rel .. ' (moved lines before the rule: not audited)'
      elseif not bake.stock then
         R.problems = R.problems + 1
         R.lines[#R.lines + 1] = 'BAKE    ' .. rel .. ': PROBLEM: no stock file'
      else
         local problems, notes = shape(rel, bake.stock, bake.patched, exceptions and exceptions[rel])
         R.problems = R.problems + #problems
         R.lines[#R.lines + 1] = string.format('BAKE    %s: %d lines; %s%s', rel, #bake.patched.lines, table.concat(notes, '; '),
               #problems == 0 and '; OK' or '')
         for _, p in ipairs(problems) do R.lines[#R.lines + 1] = '  PROBLEM: ' .. p end
      end
   end
   local live = {}
   for _, rel in ipairs(order) do if bakes[rel].stock then live[#live + 1] = rel end end
   for _, m in ipairs(mods) do
      for _, pin in ipairs(pins_of(m.text, m.name)) do
         R.total = (R.total or 0) + 1
         local out, unknown = check_pin(pin, bakes, live)
         if unknown then
            R.unknown = R.unknown + 1
            R.unknown_lines = R.unknown_lines or {}
            R.unknown_lines[#R.unknown_lines + 1] = out[1][2]
         else
            for _, o in ipairs(out) do
               R.verdicts[o[1]] = (R.verdicts[o[1]] or 0) + 1
               R.by[pin.where] = o[1]
               if FAILING[o[1]] then R.problems = R.problems + 1 end
               if o[1] ~= 'LEGACY' then R.lines[#R.lines + 1] = string.format('%-19s %s', o[1], o[2]) end
            end
         end
      end
   end
   return R
end

-- a line moved: the line above the first function that starts after line 1 goes below that function's last line (same
-- line count; that function and everything inside it one line up)
local function move_line(src, name, first)   -- first: the function starting at that line (default: the first after line 1)
   local info = file_info(src, name)
   local L = {}
   for i, l in ipairs(info.lines) do L[i] = l end
   for _, s in ipairs(info.spans) do
      if s[1] > 1 and (first == nil or s[1] == first) then
         local moved = table.remove(L, s[1] - 1)
         table.insert(L, s[2], moved)
         return table.concat(L, '\n') .. '\n'
      end
   end
   error('move_line: no function to move in ' .. name)
end

-- ---- C: the audit on fixtures --------------------------------------------------------------------------------------------
local FX = 'stonehearth/fixture/fx_service.lua'
local FX_STOCK = table.concat({
   'local FxService = class()',            --  1
   '',                                     --  2
   'function FxService:alpha(x)',          --  3
   '   return x + 1',                      --  4
   'end',                                  --  5
   '',                                     --  6
   'function FxService:beta(t)',           --  7
   '   local f = function(v) return v * 2 end',
   '   return f(t)',                       --  9
   'end',                                  -- 10
   '',                                     -- 11
   'function FxService:gamma()',           -- 12
   '   return \'g\'',                      -- 13
   'end',                                  -- 14
   '',                                     -- 15
   'return FxService',                     -- 16
}, '\n') .. '\n'
local function edit(src, changes)   -- changes = { [line] = text, ... }; append = extra lines at the end
   local L = lines_of(src)
   for i, t in pairs(changes) do if type(i) == 'number' then L[i] = t end end
   for _, t in ipairs(changes.append or {}) do L[#L + 1] = t end
   return table.concat(L, '\n') .. '\n'
end
local FX_GOOD = edit(FX_STOCK, {
   [2] = "local stonehearth_expanded_baked_ok, stonehearth_expanded_baked = pcall(require, 'stonehearth.stonehearth_expanded.baked')",
   [4] = '   return x + 2',                  -- alpha's body changed in place
   [6] = "if stonehearth_expanded_baked_ok then stonehearth_expanded_baked.own('fx', FxService, 'alpha', FxService.alpha, {}) end",
   [11] = "function FxService:_delta() return 'd' end",   -- a new one-line function on a blank line
})
local FX_CHECKED = MUTATION == 'fixture_moved' and move_line(FX_GOOD, FX) or FX_GOOD   -- (the bad fixtures below start from FX_GOOD)
local FX_MODS = { { name = 'fixture_mod.lua', text = table.concat({
   "local FX_FILE = 'stonehearth/fixture/fx_service.lua'",
   'local GAMMA_FIRST = 12',
   'local GAMMA_LAST = 14',
   'local function fix_alpha()',
   '   if not same_span(FxService.alpha, FX_FILE, 3, 5) then return \'not stock\' end',            -- 5
   'end',
   'local function fix_beta()',
   '   if not same_span(FxService.beta, "fixture/fx_service.lua", 7, 10) then return \'x\' end',    -- 8
   'end',
   'local function fix_gamma()',
   '   if span_mismatch(\'gamma\', FxService.gamma, FX_FILE, GAMMA_FIRST, GAMMA_LAST) then return \'x\' end',   -- 11
   'end',
   'local function fix_two()',
   '   if not same_span(FxService.beta, FX_FILE, 30, 40, 7, 10) then return \'x\' end',            -- 14
   'end',
   'local function fix_rows()',
   '   for _, r in ipairs(ROWS) do if not same_span(r.fn, r.file, r.first, r.last) then return r.file end end',   -- 17
   'end',
   'local function fix_other()',
   '   if not same_span(Other.fn, \'stonehearth/other/other.lua\', 1, 9) then return \'x\' end',   -- 20
   '   if not same_span(AceFx.alpha, \'stonehearth_ace/fixture/fx_service.lua\', 3, 5) then return \'x\' end',
   '   if not same_span(FxService.alpha, FX_FILE, 50, 60) then return \'x\' end',                  -- 22: another file's lines
   'end',
   '-- same_span(FxService.alpha, FX_FILE, 99, 100) in a comment is not a pin',
   'local x = 1   -- nor same_span(FxService.alpha, FX_FILE, 98, 100) after code',
}, '\n') .. '\n' } }
local function fixture_bakes(patched_src, legacy)
   return { [FX] = { stock = file_info(FX_STOCK, FX), patched = file_info(patched_src, FX), legacy = legacy } }
end
do
   local R = audit(fixture_bakes(FX_CHECKED), FX_MODS)
   expect(R.problems == 0, 'C: the good fixture passes (' .. R.problems .. ' problems)')
   if R.problems > 0 then for _, l in ipairs(R.lines) do print('   ' .. l) end end
   expect(R.lines[1] and R.lines[1]:find('changed lines 2,4,6,11; new functions at 11-11; OK', 1, true) ~= nil,
          'C: the good fixture\'s changed lines and new function listed (' .. tostring(R.lines[1]) .. ')')
   expect(R.by['fixture_mod.lua:5'] == 'SAME-SPAN-NEW-BODY' and R.by['fixture_mod.lua:8'] == 'SAME'
          and R.by['fixture_mod.lua:11'] == 'SAME' and R.by['fixture_mod.lua:14'] == 'SAME',
          'C: pin verdicts on the good fixture (alpha ' .. tostring(R.by['fixture_mod.lua:5']) .. ', beta ' .. tostring(R.by['fixture_mod.lua:8'])
          .. ', gamma ' .. tostring(R.by['fixture_mod.lua:11']) .. ', two versions ' .. tostring(R.by['fixture_mod.lua:14']) .. ')')
   expect(R.unknown == 1 and R.by['fixture_mod.lua:17'] == nil and R.by['fixture_mod.lua:20'] == nil and R.by['fixture_mod.lua:21'] == nil
          and R.by['fixture_mod.lua:22'] == nil and (R.verdicts.SAME or 0) + (R.verdicts['SAME-SPAN-NEW-BODY'] or 0) == 4,
          'C: a table-driven pin is "?", pins on other files and comments are not counted (' .. R.unknown .. ' ?)')
end
do
   local moved = move_line(FX_GOOD, FX, 7)                               -- beta (same text as stock) one line up
   local R = audit(fixture_bakes(moved), FX_MODS)
   expect(R.problems >= 2 and R.by['fixture_mod.lua:8'] == 'MOVED' and R.by['fixture_mod.lua:5'] == 'SAME-SPAN-NEW-BODY',
          'C: a moved line is caught (' .. R.problems .. ' problems, beta ' .. tostring(R.by['fixture_mod.lua:8']) .. ')')
   R = audit(fixture_bakes(move_line(FX_GOOD, FX, 3)), FX_MODS)          -- alpha (a changed body) one line up
   expect(R.problems >= 2 and R.by['fixture_mod.lua:5'] == 'CHANGED', 'C: a moved line above a changed body is caught (alpha ' .. tostring(R.by['fixture_mod.lua:5']) .. ')')
   local gone = edit(FX_GOOD, { [12] = '-- gamma', [13] = '-- was', [14] = '-- here' })
   R = audit(fixture_bakes(gone), FX_MODS)
   expect(R.problems >= 2 and R.by['fixture_mod.lua:11'] == 'GONE', 'C: a removed function is caught (' .. R.problems .. ' problems, gamma ' .. tostring(R.by['fixture_mod.lua:11']) .. ')')
   local longer = edit(FX_GOOD, { [14] = '   -- one more line', [15] = 'end' })
   R = audit(fixture_bakes(longer), FX_MODS)
   expect(R.problems >= 2 and R.by['fixture_mod.lua:11'] == 'CHANGED', 'C: a function that ends on another line is caught (gamma ' .. tostring(R.by['fixture_mod.lua:11']) .. ')')
   local extra = edit(FX_GOOD, { append = { '-- one line more' } })
   R = audit(fixture_bakes(extra), FX_MODS)
   expect(R.problems == 1 and (R.lines[2] or ''):find('17 lines, stock has 16', 1, true) ~= nil, 'C: an extra line is caught (' .. tostring(R.lines[2]) .. ')')
   R = audit(fixture_bakes(moved, true), FX_MODS)
   expect(R.problems == 0 and R.verdicts.LEGACY == 4, 'C: a legacy bake is not audited, its pins counted (' .. tostring(R.verdicts.LEGACY) .. ')')
   R = audit(fixture_bakes(edit(FX_GOOD, { [8] = '   return t * 2', [9] = '' })), FX_MODS, { [FX] = { ['8-8'] = 'the fixture drops its closure' } })
   expect(R.problems == 0 and R.by['fixture_mod.lua:8'] == 'SAME-SPAN-NEW-BODY', 'C: an allowed dropped closure is a note')
   R = audit(fixture_bakes(edit(FX_GOOD, { [8] = '   return t * 2', [9] = '' })), FX_MODS)
   expect(R.problems == 1, 'C: a dropped closure not allowed is caught (' .. R.problems .. ')')
end

-- ---- A + B: the real bakes and the real pins ----------------------------------------------------------------------------
-- every .lua file under dir, as paths relative to dir (dir /s /b prints full paths)
local function list_files(dir)
   local p = io.popen('cd /d "' .. dir:gsub('/', '\\') .. '" && cd')       -- (popen runs it in cmd: one shell)
   local full = norm(assert(p:read('*l'), 'no folder ' .. dir))
   p:close()
   local t = {}
   p = io.popen('cmd /c dir /s /b /a-d "' .. full:gsub('/', '\\') .. '\\*.lua" 2>nul')
   for l in p:lines() do
      l = l:gsub('\\', '/')
      assert(l:sub(1, #full):lower() == full:lower(), 'not under ' .. full .. ': ' .. l)
      t[#t + 1] = l:sub(#full + 2)
   end
   p:close()
   table.sort(t)
   return t
end
STOCK_SH, STOCK_RAD, PATCHED, ROOT = norm(STOCK_SH), norm(STOCK_RAD), norm(PATCHED), norm(ROOT)
local mods = {}
for _, rel in ipairs(list_files(ROOT .. '/mods')) do
   mods[#mods + 1] = { name = 'mods/' .. rel, text = assert(read(ROOT .. '/mods/' .. rel)) }
end
-- (mutation moved) the first line of the first stock function of a bake that a pin names, else nil
local function first_pinned(rel, stock)
   local best
   for _, m in ipairs(mods) do
      m.pins = m.pins or pins_of(m.text, m.name)
      for _, pin in ipairs(m.pins) do
         if pin.frag and pin.pairs and rel:find(pin.frag, 1, true) then
            for _, p in ipairs(pin.pairs) do
               if stock.at[p[1] .. '-' .. p[2]] and p[1] > 1 and (not best or p[1] < best) then best = p[1] end
            end
         end
      end
   end
   return best
end
local bakes, n_bakes, n_legacy = {}, 0, 0
for _, rel in ipairs(list_files(PATCHED)) do
   local path = PATCHED .. '/' .. rel
   local stock_path = rel:sub(1, 12) == 'stonehearth/' and (STOCK_SH .. '/' .. rel:sub(13))
         or rel:sub(1, 8) == 'radiant/' and (STOCK_RAD .. '/' .. rel:sub(9)) or nil
   local stock_src = stock_path and read(stock_path)
   local patched_src = assert(read(path))
   local stock = stock_src and file_info(stock_src, rel)
   if MUTATION == 'moved' and not LEGACY[rel] then
      patched_src = move_line(patched_src, rel, stock and first_pinned(rel, stock))   -- the first pinned function, else the first
   end
   bakes[rel] = { stock = stock, patched = file_info(patched_src, rel), legacy = LEGACY[rel] }
   if LEGACY[rel] then n_legacy = n_legacy + 1 else n_bakes = n_bakes + 1 end
end
expect(n_bakes >= 1 and #mods >= 5, string.format('the bakes and mods were found (%d bakes, %d legacy, %d mod files)', n_bakes, n_legacy, #mods))
local R = audit(bakes, mods, SPAN_EXCEPTIONS)
for _, l in ipairs(R.lines) do print(l) end
for _, l in ipairs(R.unknown_lines or {}) do print('?                   ' .. l) end
local vparts = {}
for _, k in ipairs({ 'SAME', 'SAME-SPAN-NEW-BODY', 'BAKED-LINES', 'MOVED', 'CHANGED', 'GONE', 'LEGACY', '?' }) do
   if R.verdicts[k] then vparts[#vparts + 1] = k .. ' ' .. R.verdicts[k] end
end
print(string.format('%d bakes audited (%d legacy left out); %d pins in mods\\; on bakes: %s; %d with a file that is not a literal or '
      .. 'constant ("?": table-driven, by hand in each package\'s test D)', n_bakes, n_legacy, R.total or 0,
      #vparts > 0 and table.concat(vparts, ', ') or 'none', R.unknown))
expect(R.problems == 0, 'A/B: every bake keeps stock\'s lines and every pin on a bake finds its function (' .. R.problems .. ' problems)')

print(string.format('%d passed, %d failed', checks - fails, fails))
if fails > 0 then print('FAIL: ' .. fails .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or '')) os.exit(1) end
print('PASS' .. (MUTATION and (' (mutation ' .. MUTATION .. ')') or ''))
