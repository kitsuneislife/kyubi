-- rejection_memo spec: run with `luau tests/rejection_memo_spec.luau` from the repo root.
local RejectionMemo = require("../src/games/calamity/farm/rejection-memo")

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(got, want)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end

test("each scan mode keeps its own answer", function()
	local memo = RejectionMemo.new(0.3)
	local model = {}
	memo:reject(model, true, 10)
	eq(memo:isRejected(model, true, 10.1), true)
	eq(memo:isRejected(model, "none", 10.1), false)
	eq(memo:isRejected(model, nil, 10.1), false)
	memo:reject(model, "none", 10)
	eq(memo:isRejected(model, "none", 10.1), true)
	eq(memo:isRejected(model, false, 10.1), false)
end)

test("an answer expires", function()
	local memo = RejectionMemo.new(0.3)
	local model = {}
	memo:reject(model, nil, 10)
	eq(memo:isRejected(model, false, 10.2), true)
	eq(memo:isRejected(model, false, 10.31), false)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("rejection memo spec failed")
end
