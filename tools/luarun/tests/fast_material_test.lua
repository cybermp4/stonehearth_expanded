-- fast_material_test.lua - offline check of the stonehearth_expanded_fast_material patch (patches\smod\stonehearth\components\material\material.lua)
-- against the stock subset generator: same count, same keys, same key order (radiant.keys), for real ACE tag lists plus
-- random ones, then timing stock vs fast.
-- Usage: luarun.exe <lua-5.1.5.dll> fast_material_test.lua <material.lua> <tag list file> [random lists]
local material_path, tags_path, n_random = arg[1], arg[2], tonumber(arg[3] or '3000')

-- stock radiant.util functions (radiant/lib/util.lua, copied verbatim)
local util = {}
function util.power_set(s)
   local t = {{}}
   for i = 1, #s do
      for j = 1, #t do
         t[#t+1] = {s[i],unpack(t[j])}
      end
   end
   if #t > 0 then
      table.remove(t, 1)
   end
   return t
end
function util.hash_str(text)
  local counter = 1
  local len = string.len(text)
  for i = 1, len, 3 do
    counter = math.fmod(counter*8161, 4294967279) +  -- 2^32 - 17: Prime!
     (string.byte(text,i)*16776193) +
     ((string.byte(text,i+1) or (len-i+256))*8372226) +
     ((string.byte(text,i+2) or (len-i+256))*3932164)
  end
  return math.fmod(counter, 4294967291) -- 2^32 - 5: Prime (and different from the prime in the loop)
end
function util.is_string(s) return type(s) == 'string' end
function util.split_string(s) local r = {} for w in s:gmatch('%S+') do r[#r + 1] = w end return r end
local MODE = 0
function util.get_global_config(k, d) if k == 'mods.stonehearth.stonehearth_expanded_fast_material' then return MODE end return d end

local logged = {}
radiant = {
   util = util,
   keys = function(t) local r = {} for k in pairs(t) do r[#r + 1] = k end return r end,
   log = { create_logger = function() return setmetatable({}, { __index = function() return function() end end }) end,
           write_ = function(cat, lvl, fmt, ...) logged[#logged + 1] = string.format(fmt, ...) end },
}
function class()
   local c = {}
   c.__index = c
   return setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
end

local lists = {}
for line in io.lines(tags_path) do if line:match('%S') then lists[#lists + 1] = line end end
local n_real = #lists
local vocab = {}
for _, l in ipairs(lists) do for w in l:gmatch('%S+') do vocab[w] = true end end
local words = {} for w in pairs(vocab) do words[#words + 1] = w end
table.sort(words)
math.randomseed(12345)
for i = 1, n_random do
   local k = math.random(1, 12)
   local t = {}
   for j = 1, k do t[j] = words[math.random(1, #words)] end
   if math.random() < 0.1 then t[#t + 1] = t[1] end   -- duplicate tags happen too
   lists[#lists + 1] = table.concat(t, ' ')
end
lists[#lists + 1] = 'a'                                   -- short strings: all partial-group cases
lists[#lists + 1] = 'ab c de fgh ijkl mnopq rstuvw'

local function load_material(mode)
   MODE = mode
   local chunk = assert(loadfile(material_path))
   return chunk()
end

-- 1) verify mode: the patch itself compares fast vs stock for every new tag list
local M = load_material(2)
local subparts = 0
for _, l in ipairs(lists) do subparts = subparts + M(l):get_num_subparts() end
local bad = 0
for _, msg in ipairs(logged) do if msg:find('MISMATCH') then bad = bad + 1; if bad <= 5 then print(msg) end end end
print(string.format('verify: %d tag lists (%d real, %d random + 2), %d subsets, %d mismatches', #lists, n_real, #lists - n_real, subparts, bad))

-- 2) independent check: stock module vs fast module, every list (fresh module = fresh caches), key arrays equal
local S, F = load_material(0), load_material(1)
local diff = 0
for _, l in ipairs(lists) do
   local a, b = S(l), F(l)
   local ka, kb = a.material_subsets_list, b.material_subsets_list
   local same = a:get_num_subparts() == b:get_num_subparts() and a:get_id() == b:get_id() and #ka == #kb
   for i = 1, #ka do if not same then break end; same = ka[i] == kb[i] end
   if not same then diff = diff + 1; if diff <= 5 then print('DIFF: ' .. l) end end
end
print(string.format('stock module vs fast module: %d lists differ', diff))

-- 3) timing on the real lists only (fresh modules)
for _, mode in ipairs({ 0, 1 }) do
   local Mm = load_material(mode)
   collectgarbage('collect')
   local t0 = os.clock()
   for i = 1, n_real do Mm(lists[i]) end
   print(string.format('mode %d: %d real tag lists in %.3f s', mode, n_real, os.clock() - t0))
end
