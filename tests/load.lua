-- Load EVERY file a client loads, in TOC order, with WoW globals stubbed -
-- the closest headless approximation of PLAYER_LOGIN. A syntax check proves a
-- file PARSES; this proves it RUNS, which is where a bad file-scope
-- expression, a missing load-order dependency or an indexing error actually
-- bites. Those are the failures a user sees as a red Lua error before the
-- addon has done anything at all.
--
-- Both TOCs are checked, because the two clients load different file sets and
-- a retail-only or Mists-only break is invisible in the other.
--
--   lua tests/load.lua            (both)
--   lua tests/load.lua <toc>      (one)
local only = ...
_G.WOW_PROJECT_ID, _G.WOW_PROJECT_MAINLINE, _G.WOW_PROJECT_MISTS_CLASSIC = 5, 1, 5
local stub = setmetatable({}, { __index = function() return function() return nil end end })
local function frame()
	local f = setmetatable({}, { __index = function() return function() return stub end end })
	return f
end
_G.CreateFrame = function() return frame() end
_G.UnitGUID = function() return "Player-1-0001" end
_G.UnitName = function() return "Tester" end
_G.GetTime = function() return 1000 end
_G.time = os.time
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.issecretvalue = function() return false end
_G.GetInstanceInfo = function() return "Zone", "raid", 3, "Normal", 10 end
_G.GetZoneText = function() return "Zone" end
_G.UnitAffectingCombat = function() return false end
_G.UnitExists = function() return false end
_G.UnitThreatSituation = function() return 0 end
_G.UnitHealthMax = function() return 100 end
_G.IsInGroup, _G.IsInRaid = function() return false end, function() return false end
_G.C_Timer = { After = function() end, NewTicker = function() return stub end }
_G.Enum = setmetatable({}, { __index = function() return setmetatable({}, { __index = function() return 1 end }) end })
_G.C_UnitAuras = { GetAuraDataByIndex = function() return nil end }
_G.LibStub = function() return setmetatable({}, { __index = function() return function() return stub end end }) end
_G.hooksecurefunc = function() end
_G.GameFontHighlightSmall = {}
_G.PixelUtil = stub
_G.GameTooltip = stub
_G.SlashCmdList = {}
_G.bit = { band = function() return 0 end, bor = function() return 0 end, bxor = function() return 0 end, lshift = function() return 0 end, rshift = function() return 0 end }
_G.StaticPopupDialogs = {}
_G.StaticPopup_Show = function() end
_G.UIParent = frame()
_G.C_DamageMeter = nil
-- Everything git tracks, which is everything the packager can possibly ship.
-- A TOC line naming a file outside this set loads fine on the dev machine and
-- is a red Lua error for every user - exactly how Core/Build.lua shipped
-- broken in 2.10.0 and 2.10.1.
local tracked
do
	local pipe = io.popen("git ls-files")
	if pipe then
		tracked = {}
		for line in pipe:lines() do
			tracked[(line:gsub("\\", "/"))] = true
		end
		pipe:close()
		if not next(tracked) then tracked = nil end
	end
	if not tracked then
		print("WARN  git ls-files unavailable - packaging check skipped")
	end
end

-- A UTF-8 byte-order mark at the top of a TOC. The client reads past it, but
-- the daily interface bump (toc-interface.yml) matches "^## Interface" and
-- does not: from 2026-07-20 to 2026-12-11 it skipped all three TOCs and
-- reported success, so retail shipped Interface 120100 through patches 12.1.5
-- and 12.1.7. Windows PowerShell's Set-Content -Encoding UTF8 adds one.
local MARK = "\239\187\191"
local marked = {}
local function stripMark(toc, line)
	if line:sub(1, 3) ~= MARK then
		return line
	end
	if not marked[toc] then
		marked[toc] = true
		print(("TOC-FAIL  %s starts with a byte-order mark; save it as UTF-8 without one"):format(toc))
	end
	return line:sub(4)
end

local function checkToc(toc)
	-- a FRESH namespace per client: the two TOCs load different files and
	-- must not inherit each other's tables
	local TP = {}
	local files, n, bad, present = {}, 0, 0, 0
	-- The packager DELETES do-not-package blocks from the released .toc, so a
	-- file inside one is dev-only by design and need not exist. Every other
	-- line survives into the shipped TOC and must therefore be shippable.
	local packaged = true
	for line in io.lines(toc) do
		line = stripMark(toc, line):gsub("%s+$", "")
		if line:match("^#@do%-not%-package@") then
			packaged = false
		elseif line:match("^#@end%-do%-not%-package@") then
			packaged = true
		elseif line:match("%.lua$") and not line:match("^#") then
			files[#files + 1] = { path = (line:gsub("\\", "/")), packaged = packaged }
		end
	end
	if marked[toc] then
		bad = bad + 1
	end
	if not packaged then
		print(("TOC-FAIL  %s unterminated #@do-not-package@ block"):format(toc))
		bad = bad + 1
	end
	for _, entry in ipairs(files) do
		local f = entry.path
		-- A packaged line must name a file the user's zip will actually
		-- contain. Absent, or present-but-untracked, both fail that.
		local exists = io.open(f)
		if exists then
			exists:close()
		end
		if entry.packaged then
			if not exists then
				print(("MISSING   %-34s listed in %s, not on disk"):format(f, toc))
				bad = bad + 1
			elseif tracked and not tracked[f] then
				print(("UNTRACKED %-34s listed in %s but git does not track it,"
					.. " so it will NOT be packaged"):format(f, toc))
				bad = bad + 1
			end
		end
		local chunk, err = exists and loadfile(f)
		if not exists then
			-- dev-only file absent from this checkout: nothing to execute
		elseif not chunk then
			present = present + 1
			print(("LOAD-FAIL %-34s %s"):format(f, err))
			bad = bad + 1
		else
			present = present + 1
			local ok, e = pcall(chunk, "TrueParse", TP)
			if not ok then
				print(("RUN-FAIL  %-34s %s"):format(f, e))
				bad = bad + 1
			else
				n = n + 1
			end
		end
	end
	print(("%-26s %d/%d files executed; %d failed"):format(toc, n, present, bad))
	return bad
end

local tocs = only and { only } or { "TrueParse_Mists.toc", "TrueParse_Mainline.toc" }
local failed = 0
for _, t in ipairs(tocs) do
	failed = failed + checkToc(t)
end
-- TrueParse.toc is the retail fallback for a client that does not read the
-- suffixed name. Nothing above loads it, so hold it to its twin byte for byte:
-- a file added to one retail TOC and not the other, or an interface bump that
-- reached only one, shows here.
if not only then
	local function slurp(path)
		local fh = assert(io.open(path, "rb"))
		local body = fh:read("a")
		fh:close()
		return body
	end
	local fallback = slurp("TrueParse.toc")
	stripMark("TrueParse.toc", fallback)
	if marked["TrueParse.toc"] then
		failed = failed + 1
	end
	if fallback ~= slurp("TrueParse_Mainline.toc") then
		print("TOC-FAIL  TrueParse.toc differs from TrueParse_Mainline.toc")
		failed = failed + 1
	end
end
print("")
if failed > 0 then
	print(("%d TOC PROBLEMS - failed to load, or would not be in the package"):format(failed))
	os.exit(1)
end
print("ALL FILES LOAD CLEAN AND SHIP IN THE PACKAGE")
