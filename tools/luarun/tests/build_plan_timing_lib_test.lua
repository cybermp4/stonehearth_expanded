-- Offline test for tools\build_plan_timing_test.lua (dev_comment_bugs.md #11 measurement scaffolding; no game code).
-- Loads the real library with stand-ins for the game API (fake microsecond clock, background jobs, classes), then:
--  A. install(): the task timer and every stage / main-thread wrapper are in place (no 'NO ...' notes)
--  B. a fake building-plan job sequence (one coroutine, stage methods that burn fake time and yield like
--     PersistentJob:maybe_yield; time between jobs outside any stage): each resume is one slice, split into the exact
--     exclusive time of every stage in it (the 300 ms dependency pass shares its slice with the end of the pieces job,
--     the gap between jobs and the plan job's first stages: 328.25 ms in all, deps = 300.0 exactly); a no-yield stage
--     counts as STAGE_ONE_SLICE with its exact time; a yielding stage as STAGE_YIELDING with its yields; the job keeps
--     running exactly as without the timer (same stage order, same return values, job ends)
--  C. multiple return values and arguments pass through the wrappers unchanged; G.stage is restored after nested calls
--  D. a coroutine error goes to _host:report_thread_error unless it ends in 'job destroyed'; the job then stops
--  E. main-thread wrappers: detail counted before the call (chunk node), calls >= 1 ms listed with the building id
--  F. report() contains the expected lines; reset() clears
--  H. chunk_batch check: install_verify re-updates the touched wall-shaped scaffolding chunks outside the timed call and
--     counts changes and stale clip masks; chunk_batch_report gives the fix counters and the check result
--  M. mutation: a library copy whose stage switch does not restart the part clock (time counted twice) must fail B
-- Usage: luarun.exe <lua dll> build_plan_timing_lib_test.lua <tools\build_plan_timing_test.lua>
local LIB_PATH = arg[1]
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r', '')) end
local LIB_SRC = read(LIB_PATH)
debug.getupvalue, debug.setupvalue, debug.sethook, debug.getregistry, debug.setlocal = nil, nil, nil, nil, nil

local fails = 0
local function check(ok, what) if not ok then fails = fails + 1 end; print((ok and 'ok   ' or 'FAIL ') .. what) end

local W
local function world()
   W = { now = 0, jobs = {}, thread_errors = {}, classes = {}, calls = {} }
   local function cls(name)
      local c = { __classname = 'stonehearth:' .. name }
      c.__index = c
      return c
   end
   for _, p in ipairs({
      'stonehearth/components/building2/plan/jobs/blueprint_job.lua',
      'stonehearth/components/building2/plan/jobs/blueprints_to_building_pieces_job.lua',
      'stonehearth/components/building2/plan/jobs/building_piece_dependencies_job.lua',
      'stonehearth/components/building2/plan/jobs/plan_job.lua',
      'stonehearth/components/building2/building.lua',
      'stonehearth/components/building2/plan/plan.lua',
      'stonehearth/components/building2/plan/nodes/new_chunk_node.lua',
      'stonehearth/components/building2/plan/nodes/new_fixture_node.lua',
      'stonehearth/components/building2/plan/nodes/new_mining_node.lua',
      'stonehearth/components/building2/plan/nodes/reachability_node.lua',
      'stonehearth/components/building2/plan/nodes/reduce_scaffolding_node.lua',
      'stonehearth/components/building2/plan/nodes/crafter_jobs_node.lua',
      'stonehearth/components/building2/building_completion_job.lua',
      'stonehearth/components/building2/building_destruction_job.lua' }) do
      W.classes[p] = cls(p:match('([%w_]+)%.lua$'))
   end
   local C = W.classes
   local function burn(u) W.now = W.now + u end
   -- stage methods: burn time; 'yielding' ones yield in between (as PersistentJob:maybe_yield)
   local function m_plain(u, ret) return function(self, ...) burn(u); return ret end end
   local function m_yield(parts) return function(self) for i, u in ipairs(parts) do burn(u); if i < #parts then coroutine.yield() end end end end
   local BP = C['stonehearth/components/building2/plan/jobs/blueprint_job.lua']
   BP.calculate_diffs = m_yield({ 600, 700 }); BP.prune_dead_voxels_from_added = m_plain(10); BP.prune_dead_voxels_from_mutated = m_plain(10)
   BP.run = function(self) self:calculate_diffs(); self:prune_dead_voxels_from_added(); self:prune_dead_voxels_from_mutated() end
   local PC = C['stonehearth/components/building2/plan/jobs/blueprints_to_building_pieces_job.lua']
   for _, n in ipairs({ 'compute_adjacencies', 'compute_roots', 'find_root_point', 'process_blueprint_job_new_structures',
                        'process_blueprint_job_new_fixtures', 'structures_to_building_pieces', 'fixtures_to_building_pieces' }) do
      PC[n] = m_yield({ 900, 900, 900 })
   end
   PC.compute_roof_adjacencies = m_plain(42000); PC.clone_nav_grid = m_plain(15000); PC.place_structures = m_plain(3000)
   PC.run = function(self)
      for _, n in ipairs({ 'compute_adjacencies', 'compute_roof_adjacencies', 'compute_roots', 'find_root_point', 'clone_nav_grid',
                           'process_blueprint_job_new_structures', 'process_blueprint_job_new_fixtures', 'place_structures',
                           'structures_to_building_pieces', 'fixtures_to_building_pieces' }) do self[n](self) end
   end
   local DC = C['stonehearth/components/building2/plan/jobs/building_piece_dependencies_job.lua']
   DC.plan_init = m_plain(200)
   DC.compute_dependencies = function(self) burn(300000); return 'deps', 7, nil, 'tail' end   -- 300 ms, one go, 4 returns
   DC.run = function(self)
      self:plan_init()
      local function capture(...) return { n = select('#', ...), ... } end
      W.dep_returns = capture(self:compute_dependencies())
   end
   local PJ = C['stonehearth/components/building2/plan/jobs/plan_job.lua']
   PJ.compute_pre_plan_state = m_plain(25000); PJ.compute_crafter_jobs = m_plain(500)
   PJ._wait_for_topology_step = m_yield({ 100, 100 }); PJ._wait_for_adjacency_completion = m_plain(50)
   PJ.compute_build_up_plan = function(self)
      for i = 1, 3 do self:_wait_for_adjacency_completion(); self:_wait_for_topology_step(); burn(800); coroutine.yield() end
   end
   PJ.run = function(self) self:compute_pre_plan_state(); self:compute_build_up_plan(); self:compute_crafter_jobs() end
   local B = C['stonehearth/components/building2/building.lua']
   B._on_plan_job_succeeded = function(self) burn(500); self:_on_building_start() end
   B._on_building_start = function(self) burn(4000) end
   B.build = function(self) burn(100); return 1 end
   local P = C['stonehearth/components/building2/plan/plan.lua']
   P.start = function(self) burn(10) end
   P._advance_plan = function(self) self._sv._current_active_node_id = self._sv._current_active_node_id + 1; burn(20) end
   local N = C['stonehearth/components/building2/plan/nodes/new_chunk_node.lua']
   N.start = function(self, extra) burn(1000 * radiant_size(self._chunks)); self.started_with = extra; self._chunks = {} end
   for _, p in ipairs({ 'new_fixture_node', 'new_mining_node', 'reachability_node', 'reduce_scaffolding_node', 'crafter_jobs_node' }) do
      C['stonehearth/components/building2/plan/nodes/' .. p .. '.lua'].start = function() burn(10) end
   end
   -- end of life (main tick)
   for _, n in ipairs({ '_on_plan_complete', '_unveil_done', 'restore_terrain_region', 'mark_ready_for_destruction', 'destroy_structure', 'instabuild' }) do
      B[n] = function() burn(100) end
   end
   local CJ = C['stonehearth/components/building2/building_completion_job.lua']
   for _, n in ipairs({ 'start', '_start_unveil', '_poof_next_supports', '_finish_unveil' }) do CJ[n] = function() burn(50) end end
   CJ._collect_and_teleport_resources = function() burn(65000) end
   local DJ = C['stonehearth/components/building2/building_destruction_job.lua']
   DJ.start = function() burn(500) end
   DJ._refund_resources_for_structure = function() burn(300) end
   DJ._add_to_debris = function() burn(100) end
   DJ._process = function(self)          -- one level: every structure of the lowest remaining y, each refunded
      burn(1000)
      for i = 1, 3 do
         if #self._sorted_structures == 0 then break end
         self:_refund_resources_for_structure()
         self:_add_to_debris()
         table.remove(self._sorted_structures)
      end
   end
   DJ.restore = function(self) while #self._sorted_structures > 0 do self:_process() end end

   _G._host = {
      get_realtime_us = function() return W.now end,
      report_thread_error = function(_, msg) W.thread_errors[#W.thread_errors + 1] = msg end,
   }
   _G._radiant = {
      csg = { Point3 = function(x, y, z) return { x = x, y = y, z = z } end, Cube3 = function(a, b) return { min = a, max = b } end },
      sim = { create_job = function(name, fn) local j = { name = name, fn = fn }; W.jobs[#W.jobs + 1] = j; return j end },
   }
   _G.radiant = {
      create_background_task = function() error('the original must not be used for new tasks') end,
      object_tracker = { track = function() end },
      mods = { load_script = function(p) return W.classes[p] end },
      size = function(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end,
   }
   _G.radiant_size = _G.radiant.size
   _G.stonehearth = {
      building = setmetatable({}, { __index = {
         load_building = function(self, ...) burn(80000); return 4242, select('#', ...) end,
         blow_up_building = function(self) burn(9000); return 1 end,
         destroy_building = function(self) burn(20000) end,
      } }),
      constants = { building = { building_status = { PLANNING = 1, BUILDING = 2 }, plan_job_status = { WORKING = 1, INVALID_BLUEPRINTS = 3 } } },
   }
   rawset(_G, '__stonehearth_expanded_bp', nil)
end

local function load_lib(src)
   local f = assert(loadstring(src, '@build_plan_timing_test.lua'))
   local r = f()
   return r, rawget(_G, '__stonehearth_expanded_bp')
end

local function run_sequence()
   -- the persistent job sequence: one background task that runs the four jobs' run() in its coroutine
   local C = W.classes
   local jobs = {}
   for _, p in ipairs({ 'blueprint_job', 'blueprints_to_building_pieces_job', 'building_piece_dependencies_job', 'plan_job' }) do
      jobs[#jobs + 1] = setmetatable({ _sv = { _building_pieces = { 1, 2, 3 } } }, C['stonehearth/components/building2/plan/jobs/' .. p .. '.lua'])
   end
   local order = {}
   local task = radiant.create_background_task('persistent lua job: nameless', function()
      for i, j in ipairs(jobs) do
         order[#order + 1] = i
         W.now = W.now + 1000          -- creating the next job (outside any stage method)
         j:run()
      end
   end)
   local resumes, alive = 0, true
   while alive and resumes < 1000 do
      resumes = resumes + 1
      alive = task.fn()
   end
   return order, resumes, alive
end

local function parse_agg(rep, kind, label)
   local esc = label:gsub('[%(%)%.%%%+%-%*%?%[%]%^%$]', '%%%0')
   local n, sum, mx = rep:match(kind .. ' ' .. esc .. ' n=(%d+) sum=([%d%.]+) max=([%d%.]+)')
   return tonumber(n), tonumber(sum), tonumber(mx)
end

-- A / B / C / F --------------------------------------------------------------------------------------------------
world()
local r, G = load_lib(LIB_SRC)
check(r == 'library loaded' and type(G) == 'table', 'A library loads and returns its marker')
local inst = G.install()
check(inst == 'installed; all wrapped', 'A install wraps everything: ' .. tostring(inst))
check(G.install() == 'already installed', 'A install is idempotent')
local order, resumes, alive = run_sequence()
check(table.concat(order, ',') == '1,2,3,4' and alive == false, 'B the job sequence runs all four jobs in order and ends (' .. resumes .. ' resumes)')
check(W.dep_returns and W.dep_returns[1] == 'deps' and W.dep_returns[2] == 7 and W.dep_returns[3] == nil and W.dep_returns[4] == 'tail'
      and W.dep_returns.n == 4, 'C four return values (incl. a nil) pass through a stage wrapper')
check(G.stage == nil, 'C G.stage is back to nil after the sequence')
local rep = G.report()
local n, sum, mx = parse_agg(rep, 'STAGE_PART', 'deps.compute_dependencies')
check(n == 1 and mx == 300.0, 'B the dependency pass: one slice part of exactly 300.0 ms (n=' .. tostring(n) .. ' max=' .. tostring(mx) .. ')')
n, sum, mx = parse_agg(rep, 'SLICE_DOMINANT', 'deps.compute_dependencies')
check(n == 1 and mx and math.abs(mx - 328.2) < 0.15, 'B its slice is 328.25 ms in all and is dominated by the dependency pass (max ' .. tostring(mx) .. ')')
n, sum, mx = parse_agg(rep, 'STAGE_PART', 'plan.compute_pre_plan_state')
check(n == 1 and mx == 25.0, 'B the plan job\'s pre-plan state ran in the same slice: part 25.0 ms')
n, sum, mx = parse_agg(rep, 'STAGE_PART', '(outside the stage methods)')
check(n and sum and math.abs(sum - 4.0) < 0.05, 'B the 4 x 1 ms between jobs are charged outside the stage methods (sum ' .. tostring(sum) .. ')')
n, sum, mx = parse_agg(rep, 'STAGE_ONE_SLICE', 'deps.compute_dependencies')
check(n == 1 and mx == 300.0, 'B compute_dependencies counted as a no-yield call with its exact time (n=' .. tostring(n) .. ' max=' .. tostring(mx) .. ')')
n, sum, mx = parse_agg(rep, 'STAGE_ONE_SLICE', 'pieces.compute_roof_adjacencies')
check(n == 1 and mx == 42.0, 'B compute_roof_adjacencies: no-yield call 42.0 ms')
local yn = rep:match('STAGE_YIELDING pieces%.compute_adjacencies n=1 sum=[%d%.]+ max=[%d%.]+ yields=(%d+)')
check(yn == '2', 'B compute_adjacencies counted as yielding with 2 yields (' .. tostring(yn) .. ')')
-- (328.25 prints as 328.2 or 328.3: the two lua dlls' C runtimes round a printf tie differently)
check(rep:find('BIG_SLICE t=[%d%.]+ ms=328%.[23] task=persistent lua job: nameless parts=deps%.compute_dependencies=300%.0,plan%.compute_pre_plan_state=25%.0,') ~= nil,
      'B the long slice is listed with its parts, largest first')
local big = 0
for _ in rep:gmatch('BIG_SLICE') do big = big + 1 end
check(big == 3, 'B only the slices >= 8 ms are listed (' .. big .. ': roof adjacencies 43.8, nav grid clone 16.8, dependencies 328.2)')
local total_slices = select(1, parse_agg(rep, 'SLICE_TASK', 'persistent lua job: nameless'))
check(total_slices == resumes, 'B every resume is one slice (' .. tostring(total_slices) .. ' = ' .. resumes .. ')')

-- E: main-thread wrappers
local C = W.classes
local Bld = setmetatable({ _building = nil }, C['stonehearth/components/building2/building.lua'])
Bld:_on_plan_job_succeeded()
local bent = { is_valid = function() return true end, get_id = function() return 777 end }
local node = setmetatable({ _building = bent, _chunks = { a = { scaffolding_region_w = 1 }, b = {}, c = { scaffolding_region_w = 2 } }, _debug_scaffolding_handles = {} },
   C['stonehearth/components/building2/plan/nodes/new_chunk_node.lua'])
node:start('xtra')
check(node.started_with == 'xtra', 'E arguments pass through a main-thread wrapper')
local bid, nargs = stonehearth.building:load_building('player_1', 'tid', 1, 2, 0)
check(bid == 4242 and nargs == 5, 'E the service instance wrapper passes arguments and results (load_building)')
rep = G.report()
check(rep:find('BIG_CALL t=[%d%.]+ ms=3%.0 what=chunk_node%.start building=777 chunks=3 scaffolding=2') ~= nil, 'E chunk node start: 3 ms, building 777, counted before the call (chunks=3 scaffolding=2)')
check(rep:find('MAIN building%._on_building_start n=1 sum=4%.0 max=4%.0') ~= nil and rep:find('MAIN building%._on_plan_job_succeeded n=1 sum=4%.5') ~= nil,
      'E nested main-thread calls: start 4.0 ms inside the 4.5 ms job-done handler')
check(rep:find('MAIN service%.load_building n=1 sum=80%.0') ~= nil, 'E placement timed (80 ms)')
check(G.reset() == 'reset' and G.report() == '', 'F reset clears the records')

-- G: end-of-life wrappers (install_endlife) - main-tick calls with counts taken before each call
check(G.install_endlife() == 'installed end-of-life; all wrapped', 'G install_endlife wraps everything')
check(G.install_endlife() == 'already installed', 'G install_endlife is idempotent')
local DJc = W.classes['stonehearth/components/building2/building_destruction_job.lua']
local job = setmetatable({ _building_entity = bent, _sorted_structures = { 1, 2, 3, 4, 5, 6, 7 }, _fixtures = { 1, 2 }, _all_ladders = {}, _all_scaffolding = { 9 } }, DJc)
job:_process()
job:restore()
check(#job._sorted_structures == 0, 'G the wrapped destruction job still destroys everything (restore loops _process)')
local CJc = W.classes['stonehearth/components/building2/building_completion_job.lua']
setmetatable({ _building_entity = bent }, CJc):_collect_and_teleport_resources()
stonehearth.building:blow_up_building(777, 'player_1')
stonehearth.building:destroy_building(777)
rep = G.report()
check(rep:find('BIG_CALL t=[%d%.]+ ms=2%.2 what=destruction_job%._process building=777 structures_left=7 fixtures=2 ladders=0 scaffolding=1') ~= nil,
      'G a destruction tick is listed with the counts it started from (1.0 + 3 structures x 0.4 = 2.2 ms)')
check(rep:find('BIG_CALL t=[%d%.]+ ms=[%d%.]+ what=destruction_job%.restore building=777 structures_left=4') ~= nil,
      'G the load-path restore (whole demolition in one call) is listed')
check(rep:find('MAIN destruction_job%._refund_resources_for_structure n=7 ') ~= nil, 'G refunds counted per structure (7)')
check(rep:find('BIG_CALL t=[%d%.]+ ms=65%.0 what=completion_job%._collect_and_teleport_resources building=777') ~= nil,
      'G the completion bounds scan is listed (65 ms)')
check(rep:find('MAIN service%.blow_up_building n=1 sum=9%.0') ~= nil and rep:find('MAIN service%.destroy_building n=1 sum=20%.0') ~= nil,
      'G Delete (blow_up_building) and the final entity destroy are timed')
G.reset()

-- D: coroutine errors
local t1 = radiant.create_background_task('t1', function() coroutine.yield(); error('boom') end)
check(t1.fn() == true and t1.fn() == false and #W.thread_errors == 1 and W.thread_errors[1]:find('boom') ~= nil, 'D a failing task is reported and stops')
local t2 = radiant.create_background_task('t2', function() error('job destroyed') end)
check(t2.fn() == false and #W.thread_errors == 1, 'D "job destroyed" is not reported (as the original)')

-- H: chunk_batch check (install_verify / chunk_batch_report): after NewChunkNode:start, outside the timed call, every
-- wall-shaped scaffolding chunk of the touched structures gets one more update; a changed region or a stale clip mask
-- is counted; volume-shaped chunks are only counted
do
   world()
   local N = W.classes['stonehearth/components/building2/plan/nodes/new_chunk_node.lua']
   N.start = function(self) W.now = W.now + 10 end    -- before install(): the wrappers go around it
   local _, GH = load_lib(LIB_SRC)
   GH.install()
   check(GH.install_verify() == 'verify installed', 'H check installed')
   local Rm = {}
   Rm.__index = Rm
   local function R(t) local r = setmetatable({ s = {} }, Rm); for _, k in ipairs(t or {}) do r.s[k] = true end; return r end
   Rm.__sub = function(a, b) local r = R(); for k in pairs(a.s) do if not b.s[k] then r.s[k] = true end end; return r end
   function Rm:get_area() local n = 0; for _ in pairs(self.s) do n = n + 1 end; return n end
   function Rm:duplicate() local r = R(); for k in pairs(self.s) do r.s[k] = true end; return r end
   local function box(r) return { r = r, get = function(self) return self.r end } end
   local structure
   local function sch(id, normal, update)
      local e = { id = id }
      local dst = { region = box(R({ 'a' .. id })), adjacent = box(R({ 'b' .. id })) }
      function dst:get_region() return self.region end
      function dst:get_adjacent() return self.adjacent end
      local cc = { _sv = {} }
      function cc:_get_normal() return normal end
      function cc:_on_structure_updated() W.now = W.now + 5000; update(dst) end
      local sr = { get_building_chunk = function() return { is_valid = function() return true end } end }
      function e:is_valid() return true end
      function e:get_id() return self.id end
      function e:get_component(n)
         if n == 'stonehearth:build2:chunk' then return cc end
         if n == 'stonehearth:build2:scaffolding_region' then return sr end
         if n == 'destination' then return dst end
      end
      cc._sv._owning_structure = nil                       -- set below
      e.cc = cc
      return e
   end
   local same = function(dst) dst.region.r = dst.region.r:duplicate() end            -- one more update: nothing changes
   local grow = function(dst) dst.adjacent.r.s['extra'] = true end                     -- a stale chunk: it changes
   local a, b, v = sch(11, 'z', same), sch(12, 'x', same), sch(13, nil, grow)
   local mask = R({ 'm1' })
   local sc = { _sv = { _scaffolding_chunks = { [11] = a, [12] = b, [13] = v } } }
   function sc:_compute_clip_mask() return R({ 'm1' }) end
   local stc = { get_clip_mask = function() return mask end }
   structure = { is_valid = function() return true end, get_id = function() return 99 end,
                 get_component = function(_, n) if n == 'stonehearth:build2:scaffolding' then return sc end; if n == 'stonehearth:build2:structure' then return stc end end }
   for _, e in ipairs({ a, b, v }) do e.cc._sv._owning_structure = structure end
   rawset(_G, 'stonehearth_expanded_buildfix', { _chunk_batch_stats = { starts = 1, noted = 3, at_once = 1, flushed = 2, skipped = 0 } })
   local node = setmetatable({ _chunks = { [1] = { scaffolding_region_chunks = { a } }, [2] = { scaffolding_region_chunks = { b, v } } } }, N)
   node:start()
   local cb = GH.chunk_batch_report()
   check(cb:find('chunk_batch starts=1 noted=3 at_once=1 updated_at_end=2 skipped=0', 1, true) ~= nil, 'H the fix counters are reported: ' .. cb)
   check(cb:find('check starts=1 structures=1 wall_chunks=2 volume_chunks=1 changed=0 mask_changed=0 check_ms=10.0', 1, true) ~= nil,
         'H two wall chunks re-updated, nothing changed, the volume chunk only counted, 10 ms outside the timed call')
   check(GH.report():find('MAIN chunk_node.start n=1 sum=0.0 ', 1, true) ~= nil, 'H the timed chunk_node.start does not hold the check (0.0 ms)')
   -- a chunk whose extra update changes it, and a stale stored clip mask
   a.cc._on_structure_updated = function(self) grow(a:get_component('destination')) end
   mask = R({ 'm1', 'm2' })
   node:start()
   cb = GH.chunk_batch_report()
   check(cb:find('changed=1 (11) mask_changed=1', 1, true) ~= nil, 'H a changed chunk (11) and a stale mask are counted: ' .. cb)
   rawset(_G, 'stonehearth_expanded_buildfix', nil)
end

-- M: mutation - the stage switch does not restart the part clock, so time is counted twice
world()
local MUT = LIB_SRC:gsub('      G%.part_t = t\n', '', 1)
check(MUT ~= LIB_SRC, 'M mutation applied')
local _, GM = load_lib(MUT)
GM.install()
run_sequence()
local mrep = GM.report()
local _, _, mmx = parse_agg(mrep, 'STAGE_PART', 'deps.compute_dependencies')
check(mmx ~= 300.0, 'M the broken library fails B (deps part ' .. tostring(mmx) .. ' instead of 300.0)')

print(fails == 0 and 'ALL OK' or ('FAILED ' .. fails))
os.exit(fails == 0 and 0 or 1)
