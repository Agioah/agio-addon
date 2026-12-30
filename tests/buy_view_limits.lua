-- Room below the Lua 5.1 limits in the code of the Buy tab (issue #239). Lua 5.1 allows 200 local variables active at once in a
-- function and 60 upvalues; one more and the file does not load, so the Buy tab does not open. A function near a limit leaves no
-- room for the next feature, so this guard fails before the file stops loading.
-- Locals are counted with the compiler itself: the most extra locals the function takes at its first line and still compiles.
-- Upvalues are read from the compiled prototypes, for the function and every function inside it.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/buy_view_limits.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local MAX_LOCALS, MAX_UPVALUES = 200, 60
	-- What the next features need: free locals in each function that builds a part, and free upvalues in every function.
	local ROOM_LOCALS, ROOM_UPVALUES = 40, 15

	local jitUtil = require("jit.util")
	local compile = loadstring

	-- The builder of each part of the Buy tab: the first line of the function, as it is written in its file.
	local BUILDERS = {
		{ path = "Agio_AH/UI/BuyView.lua", head = "\nfunction BuyView.Create(parent, sideChart, executePurchase)\n" },
		{ path = "Agio_AH/UI/BuyHeader.lua", head = "\nfunction BuyHeader.Create(card, S)\n" },
		{ path = "Agio_AH/UI/BuyFlipBar.lua", head = "\nfunction BuyFlipBar.Create(center, hint)\n" },
		{ path = "Agio_AH/Modules/Buy/BuyQueries.lua", head = "\nfunction BuyQueries.New(V)\n" },
	}

	local function Read(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local src = fh:read("*a"):gsub("\r\n", "\n")
		fh:close()
		return src
	end

	-- True when the function still compiles with `extra` more locals at its first line.
	local function TakesLocals(src, bodyAt, extra)
		if extra == 0 then
			return compile(src) ~= nil
		end
		local names = {}
		for i = 1, extra do
			names[i] = "_room" .. i
		end
		return compile(src:sub(1, bodyAt) .. "local " .. table.concat(names, ",") .. "\n" .. src:sub(bodyAt + 1)) ~= nil
	end

	-- The free locals of the function that starts with `head`: MAX_LOCALS less the most it has active at once.
	local function FreeLocals(src, head)
		local _, bodyAt = src:find(head, 1, true)
		assert(bodyAt, "the builder is gone: " .. head)
		assert(TakesLocals(src, bodyAt, 0), "the file does not compile")
		local low, high = 0, MAX_LOCALS
		while low < high do
			local middle = math.floor((low + high + 1) / 2)
			if TakesLocals(src, bodyAt, middle) then
				low = middle
			else
				high = middle - 1
			end
		end
		return low
	end

	-- The function of the file with the most upvalues, its first line and how many it has.
	local function MostUpvalues(src, path)
		local most, line = 0, 0
		local function Walk(proto)
			local info = jitUtil.funcinfo(proto)
			if info.upvalues > most then
				most, line = info.upvalues, info.linedefined
			end
			local at = -1
			while true do
				local constant = jitUtil.funck(proto, at)
				if constant == nil then
					return
				end
				if type(constant) == "proto" then
					Walk(constant)
				end
				at = at - 1
			end
		end
		Walk(assert(compile(src, "@" .. path)))
		return most, line
	end

	Test("Buy view limits: the counter reads the locals and the upvalues of a function as the compiler does", function()
		local locals = {}
		for i = 1, 150 do
			locals[i] = "local v" .. i
		end
		-- The block's three locals end with it: the most active at once is 153.
		local src = "\nfunction F()\n" .. table.concat(locals, "\n") .. "\ndo local a, b, c end\nend\n"
		AssertEq(FreeLocals(src, "\nfunction F()\n"), MAX_LOCALS - 153, "the free locals of a function with 153 active at once")
		local most = MostUpvalues("local a, b, c\nfunction F() return function() return a, b, c end end\n", "sample")
		AssertEq(most, 3, "the upvalues of the inner function")
	end)

	for _, builder in ipairs(BUILDERS) do
		Test("Buy view limits: " .. builder.path .. " has room for more locals and upvalues", function()
			local src = Read(builder.path)
			local free = FreeLocals(src, builder.head)
			local most, line = MostUpvalues(src, builder.path)
			AssertTrue(free >= ROOM_LOCALS, builder.path .. ": " .. (MAX_LOCALS - free) .. " of " .. MAX_LOCALS
				.. " locals are active at once, " .. ROOM_LOCALS .. " must be free: move a part to its own file")
			AssertTrue(MAX_UPVALUES - most >= ROOM_UPVALUES, builder.path .. ":" .. line .. ": " .. most .. " of " .. MAX_UPVALUES
				.. " upvalues, " .. ROOM_UPVALUES .. " must be free: move a part to its own file")
		end)
	end
end
