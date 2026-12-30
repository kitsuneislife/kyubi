--!strict
-- Decides who controls each resource of the character (standards ARB-1 to ARB-14).
-- Owners claim resources for a short time and renew every frame, so a crashed owner frees
-- everything by itself. This module never touches the game: writers ask it who holds what.
--
-- Rules worth knowing before you claim:
-- - An owner has one lease. Claiming again renews it with the new resource lists.
-- - A refused claim changes nothing, including a lease the owner already has.
-- - Put a resource in `need` only if losing it should pause you. Losing a `want` keeps the
--   lease, and the next renewal takes it back as soon as it is free.
-- - `owner` and `reason` are shown to the player: "Boss farm", "Fighting Sukuna".

local Ladder = require("./ladder")

local DEFAULT_TTL = 0.25 -- seconds; loops renew every frame (ARB-3)
local RESUME_DELAY = 1 -- seconds an activity waits after its winner is gone (ARB-12)
local GATE_OWNER = "Gate"
local GATE_REASON = "waiting for the game"

-- resource is nil when the refusal is not about one resource (gate, resume delay).
export type Holder = { owner: string, rung: number, reason: string, resource: string? }

export type Lost = {
	cause: "preempted" | "expired" | "gate",
	resources: { string },
	kept: boolean, -- true: only wanted resources were lost, the lease goes on
	winner: Holder?, -- nil when the lease expired
}

export type Claim = {
	owner: string,
	rung: number,
	need: { string },
	want: { string }?,
	ttl: number?,
	reason: string,
	onLost: ((lost: Lost) -> ())?, -- must not yield
}

export type Lease = {
	owner: string,
	rung: number,
	reason: string,
	need: { [string]: boolean },
	held: { [string]: boolean },
	expiresAt: number,
	endedAt: number?,
	leftAt: { [string]: number }, -- when it let go of a resource it had
	onLost: ((lost: Lost) -> ())?,
	order: number,
}

export type Waiter = { owner: string, rung: number, reason: string, blockedBy: string }

export type Status = {
	text: string, -- never empty
	owner: string?,
	rung: number?,
	waiting: { Waiter }, -- best rung first
}

export type Options = {
	clock: () -> number,
	-- Open, and the reason when closed. A gate that throws is closed. It must not call the
	-- arbiter: every call asks the gate, so that would never end.
	gate: () -> (boolean, string?),
	-- An onLost that failed or yielded; or owner "Gate", once until the gate works again.
	onError: ((owner: string, err: any) -> ())?,
	-- Hears each decision once, for the debug log: see `tell`. It must not call the arbiter.
	onEvent: ((owner: string, kind: string, a: any, b: any) -> ())?,
}

type Event = { lease: Lease, lost: Lost }
type Waiting = { waiter: Waiter, blocker: string, expiresAt: number }
-- Why an activity is paused: `winner` took these needed resources; nil means the gate.
type Block = { winner: Lease, resources: { [string]: boolean }? }

type ArbiterData = {
	_options: Options,
	_leases: { [string]: Lease }, -- by owner
	_holders: { [string]: Lease }, -- by resource
	_blocks: { [string]: Block }, -- by paused activity
	_waiting: { [string]: Waiting },
	_gate: Lease?, -- set while the gate is closed
	_gateFailed: boolean,
	_order: number,
}

local Arbiter = {}
Arbiter.__index = Arbiter

export type Arbiter = typeof(setmetatable({} :: ArbiterData, Arbiter))

local function describe(lease: Lease, resource: string?): Holder
	return { owner = lease.owner, rung = lease.rung, reason = lease.reason, resource = resource }
end

local function byRank(a: Lease, b: Lease): boolean
	if a.rung ~= b.rung then
		return Ladder.outranks(a.rung, b.rung)
	end
	return a.order < b.order
end

local function sortedLeases(leases: { [string]: Lease }): { Lease }
	local list: { Lease } = {}
	for _, lease in leases do
		table.insert(list, lease)
	end
	table.sort(list, byRank)
	return list
end

local function checkClaim(claim: Claim)
	if type(claim.owner) ~= "string" or claim.owner == "" then
		error("claim without an owner", 3)
	end
	if type(claim.reason) ~= "string" or claim.reason == "" then
		error("claim without a reason: " .. claim.owner, 3)
	end
	if not Ladder.isClaimable(claim.rung) then
		error("rung cannot be claimed: " .. tostring(claim.rung), 3)
	end
	if #claim.need == 0 then
		error("claim without a needed resource: " .. claim.owner, 3)
	end
	if claim.ttl ~= nil and not (claim.ttl > 0 and claim.ttl < math.huge) then
		error("ttl must be a positive number of seconds: " .. claim.owner, 3)
	end
	for _, list in { claim.need, claim.want or {} } do
		for _, resource in list do
			if not Ladder.isResource(resource) then
				error("unknown resource: " .. tostring(resource), 3)
			end
		end
	end
end

function Arbiter.new(options: Options): Arbiter
	local data: ArbiterData = {
		_options = options,
		_leases = {},
		_holders = {},
		_blocks = {},
		_waiting = {},
		_gate = nil,
		_gateFailed = false,
		_order = 0,
	}
	return setmetatable(data, Arbiter)
end

-- Passes a decision to onEvent: take (reason), release, wait (reason of the blocker), lose and
-- yield (cause, reason of the winner). State machines add theirs: start, stop (why), state, aside
-- and retry (state, why), stall (state, step).
function Arbiter.tell(self: Arbiter, owner: string, kind: string, a: any, b: any)
	local onEvent = self._options.onEvent
	if onEvent then
		pcall(onEvent, owner, kind, a, b) -- a broken log must not stop the work
	end
end

-- Runs after the books are consistent, so an onLost may call the arbiter.
function Arbiter._notify(self: Arbiter, events: { Event })
	for _, event in events do
		local lost = event.lost
		self:tell(event.lease.owner, if lost.kept then "yield" else "lose", lost.cause, if lost.winner then lost.winner.reason else "its time ran out")
		local onLost = event.lease.onLost
		if onLost then
			-- One owner's broken callback must not stop the others from letting go.
			local thread = coroutine.create(onLost)
			local ok: boolean, err: any = coroutine.resume(thread, event.lost)
			if ok and coroutine.status(thread) ~= "dead" then
				ok, err = false, "onLost yielded"
			end
			local onError = self._options.onError
			if not ok and onError then
				pcall(onError, event.lease.owner, err) -- nor may a broken reporter
			end
		end
	end
end

-- Ends a lease and returns the resources it held.
function Arbiter._drop(self: Arbiter, lease: Lease, endedAt: number): { string }
	local resources: { string } = {}
	for _, resource in Ladder.RESOURCES do
		if lease.held[resource] then
			table.insert(resources, resource)
			self._holders[resource] = nil
			lease.leftAt[resource] = endedAt
		end
	end
	lease.held = {}
	lease.endedAt = endedAt
	self._leases[lease.owner] = nil
	return resources
end

-- Asks the gate, which reads a character that may be half gone.
function Arbiter._readGate(self: Arbiter): (boolean, string?)
	local ok, open: any, reason: string? = pcall(self._options.gate)
	local onError = self._options.onError
	if not ok and not self._gateFailed and onError then
		pcall(onError, GATE_OWNER, open)
	end
	self._gateFailed = not ok
	if not ok then
		return false, nil
	end
	return open, reason
end

-- Ends expired leases and applies the gate. Every public call runs it; also call it once
-- at the start of each frame so owners hear about a loss even when nobody claims.
function Arbiter.step(self: Arbiter)
	local now = self._options.clock()
	local events: { Event } = {}

	for _, lease in sortedLeases(self._leases) do
		if now >= lease.expiresAt then
			local lost: Lost = {
				cause = "expired",
				resources = self:_drop(lease, lease.expiresAt),
				kept = false,
				winner = nil,
			}
			table.insert(events, { lease = lease, lost = lost })
		end
	end

	local open, reason = self:_readGate()
	if open then
		local gate = self._gate
		if gate then
			gate.endedAt = now
			self._gate = nil
		end
	else
		local shown = if reason and reason ~= "" then reason else GATE_REASON
		local gate: Lease = self._gate
			or {
				owner = GATE_OWNER,
				rung = Ladder.GATE,
				reason = shown,
				need = {},
				held = {},
				expiresAt = math.huge,
				endedAt = nil,
				leftAt = {},
				onLost = nil,
				order = 0,
			}
		gate.reason = shown
		self._gate = gate
		for _, lease in sortedLeases(self._leases) do
			local lost: Lost = {
				cause = "gate",
				resources = self:_drop(lease, now),
				kept = false,
				winner = describe(gate),
			}
			if lease.rung == Ladder.ACTIVITY then
				self._blocks[lease.owner] = { winner = gate, resources = nil }
			end
			table.insert(events, { lease = lease, lost = lost })
		end
	end

	self:_notify(events)
end

-- When the reason to pause a claim for these resources ended: nil while it lasts, and
-- -math.huge when the block is not about any of them.
local function blockEnd(block: Block, need: { string }): number?
	local winner, resources = block.winner, block.resources
	if not resources then
		return winner.endedAt
	end
	local latest = -math.huge
	for _, resource in need do
		if resources[resource] then
			if winner.held[resource] then
				return nil
			end
			latest = math.max(latest, winner.leftAt[resource] or latest)
		end
	end
	return latest
end

function Arbiter._refuse(self: Arbiter, claim: Claim, blocker: Lease, resource: string?): Holder
	-- A paused activity waits for whoever blocks it now, not only for its first winner.
	if self._blocks[claim.owner] and blocker.rung == Ladder.GATE then
		self._blocks[claim.owner] = { winner = blocker, resources = nil }
	elseif self._blocks[claim.owner] and resource and Ladder.outranks(blocker.rung, claim.rung) then
		local resources: { [string]: boolean } = {}
		for _, needed in claim.need do
			resources[needed] = blocker.held[needed]
		end
		self._blocks[claim.owner] = { winner = blocker, resources = resources }
	end
	local now, before = self._options.clock(), self._waiting[claim.owner]
	-- asked every frame: told once per blocker
	if not before or before.blocker ~= blocker.owner or now >= before.expiresAt then
		self:tell(claim.owner, "wait", blocker.reason, nil)
	end
	self._waiting[claim.owner] = {
		blocker = blocker.owner,
		waiter = {
			owner = claim.owner,
			rung = claim.rung,
			reason = claim.reason,
			blockedBy = blocker.reason,
		},
		expiresAt = now + (claim.ttl or DEFAULT_TTL),
	}
	return describe(blocker, resource)
end

function Arbiter._findBlocker(self: Arbiter, claim: Claim): (Lease?, string?)
	if self._gate then
		return self._gate, nil
	end
	for _, resource in claim.need do
		local holder = self._holders[resource]
		if holder and holder.owner ~= claim.owner and not Ladder.outranks(claim.rung, holder.rung) then
			return holder, resource
		end
	end
	local block = self._blocks[claim.owner]
	if block and claim.rung == Ladder.ACTIVITY then
		local endedAt = blockEnd(block, claim.need)
		if endedAt == nil or self._options.clock() - endedAt < RESUME_DELAY then
			return block.winner, nil
		end
	end
	return nil, nil
end

-- Takes `resources` from every other holder and returns who has to be told.
function Arbiter._evict(self: Arbiter, claim: Claim, winner: Lease, resources: { [string]: boolean }): { Event }
	local events: { Event } = {}
	for _, lease in sortedLeases(self._leases) do
		if lease.owner ~= claim.owner then
			local taken: { string } = {}
			local needed: { [string]: boolean } = {}
			for _, resource in Ladder.RESOURCES do
				if resources[resource] and lease.held[resource] then
					table.insert(taken, resource)
					needed[resource] = lease.need[resource]
				end
			end
			local fatal = next(needed) ~= nil
			if fatal then
				taken = self:_drop(lease, self._options.clock())
				if lease.rung == Ladder.ACTIVITY then
					self._blocks[lease.owner] = { winner = winner, resources = needed }
				end
			else
				for _, resource in taken do
					lease.leftAt[resource] = self._options.clock()
					lease.held[resource] = nil
					self._holders[resource] = nil
				end
			end
			if #taken > 0 then
				local lost: Lost =
					{ cause = "preempted", resources = taken, kept = not fatal, winner = describe(winner) }
				table.insert(events, { lease = lease, lost = lost })
			end
		end
	end
	return events
end

-- Grants or renews. Returns the lease, or nil and who is in the way (nil when this owner
-- itself let go meanwhile).
function Arbiter.claim(self: Arbiter, claim: Claim): (Lease?, Holder?)
	checkClaim(claim)
	self:step()

	local blocker, blockedResource = self:_findBlocker(claim)
	if blocker then
		return nil, self:_refuse(claim, blocker, blockedResource)
	end

	local need: { [string]: boolean }, granted: { [string]: boolean } = {}, {}
	for _, resource in claim.need do
		need[resource] = true
		granted[resource] = true
	end
	for _, resource in claim.want or {} do
		local holder = self._holders[resource]
		if not holder or holder.owner == claim.owner or Ladder.outranks(claim.rung, holder.rung) then
			granted[resource] = true
		end
	end

	local current = self._leases[claim.owner]
	if current then
		for resource in current.held do
			self._holders[resource] = nil
			if not granted[resource] then
				current.leftAt[resource] = self._options.clock()
			end
		end
	else
		self._order += 1
	end
	-- Renewing changes the same table, so `isValid` keeps working for the owner's threads.
	local lease: Lease = current
		or {
			owner = claim.owner,
			rung = claim.rung,
			reason = claim.reason,
			need = need,
			held = granted,
			expiresAt = 0,
			endedAt = nil,
			leftAt = {},
			onLost = nil,
			order = self._order,
		}
	lease.rung = claim.rung
	lease.reason = claim.reason
	lease.need = need
	lease.held = granted
	lease.expiresAt = self._options.clock() + (claim.ttl or DEFAULT_TTL)
	lease.onLost = claim.onLost

	local events = self:_evict(claim, lease, granted)
	self._leases[claim.owner] = lease
	for resource in granted do
		self._holders[resource] = lease
	end
	local block = self._blocks[claim.owner]
	if block and blockEnd(block, claim.need) ~= -math.huge then
		self._blocks[claim.owner] = nil -- it is back; other work does not end the pause
	end
	self._waiting[claim.owner] = nil

	if not current then
		self:tell(claim.owner, "take", claim.reason, nil)
	end
	self:_notify(events)
	if self._leases[claim.owner] ~= lease then
		-- a loser took it back, or this owner let go, while it was being told
		local taker, resource = self:_findBlocker(claim)
		return nil, if taker then self:_refuse(claim, taker, resource) else nil
	end
	return lease, nil
end

-- Frees everything the owner holds, without calling onLost. Safe to call any number of times.
function Arbiter.release(self: Arbiter, owner: string)
	local lease = self._leases[owner]
	if lease then
		self:_drop(lease, self._options.clock())
		self:tell(owner, "release", nil, nil)
	end
	self._waiting[owner] = nil
end

-- True while this exact lease is alive (and holds the resource, when one is given).
-- Threads call it again after every wait (ARB-5).
function Arbiter.isValid(self: Arbiter, lease: Lease, resource: string?): boolean
	self:step()
	if self._leases[lease.owner] ~= lease then
		return false
	end
	return resource == nil or lease.held[resource] == true
end

-- Writers ask this before touching the resource.
function Arbiter.holderOf(self: Arbiter, resource: string): Holder?
	if not Ladder.isResource(resource) then
		error("unknown resource: " .. tostring(resource), 2)
	end
	self:step()
	local lease = self._holders[resource]
	return if lease then describe(lease, resource) else nil
end

-- For owners that hold nothing but must still stop while the gate is closed.
function Arbiter.gate(self: Arbiter): (boolean, string?)
	self:step()
	local gate = self._gate
	if gate then
		return false, gate.reason
	end
	return true, nil
end

-- The sentence for the status line (ARB-14). `fallback` is shown when nobody holds or
-- waits, for example why the queue skipped every entry.
function Arbiter.status(self: Arbiter, fallback: string?): Status
	self:step()
	local now = self._options.clock()
	local waiting: { Waiter } = {}
	for owner, entry in self._waiting do
		if now >= entry.expiresAt then
			self._waiting[owner] = nil
		else
			table.insert(waiting, entry.waiter)
		end
	end
	table.sort(waiting, function(a: Waiter, b: Waiter): boolean
		if a.rung ~= b.rung then
			return Ladder.outranks(a.rung, b.rung)
		end
		return a.owner < b.owner
	end)

	local gate = self._gate
	if gate then
		return { text = "Paused: " .. gate.reason, owner = gate.owner, rung = gate.rung, waiting = waiting }
	end
	local top = sortedLeases(self._leases)[1]
	if top then
		return { text = top.reason, owner = top.owner, rung = top.rung, waiting = waiting }
	end
	if waiting[1] then
		return { text = "Paused: " .. waiting[1].blockedBy, owner = nil, rung = nil, waiting = waiting }
	end
	local text = if fallback and fallback ~= "" then fallback else "Off"
	return { text = text, owner = nil, rung = nil, waiting = waiting }
end

return Arbiter
