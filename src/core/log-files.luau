--!strict
-- The debug log's files, on this computer only: one folder per session under KyubiLogs, every file
-- with a size limit, old sessions deleted. Every executor call may be missing or fail; then the
-- log stays in memory and `status` says so. Nothing here reports to the log: that would be a loop.

export type Fs = {
	write: ((path: string, text: string) -> ())?,
	append: ((path: string, text: string) -> ())?,
	list: ((path: string) -> { string })?,
	delete: ((path: string) -> ())?,
	deleteFolder: ((path: string) -> ())?,
	makeFolder: ((path: string) -> ())?,
	isFolder: ((path: string) -> boolean)?,
	isFile: ((path: string) -> boolean)?,
}

export type Options = {
	fs: Fs,
	clock: () -> number,
	stamp: string, -- the session's folder name, YYYY-MM-DD_HH-MM-SS
}

type LogFilesData = {
	_fs: Fs,
	_clock: () -> number,
	_folder: string,
	_managed: boolean, -- can list and delete, so sessions get their own folder
	_named: boolean, -- the folder is this copy's own
	_emptied: boolean, -- the single folder lost the files of the last session
	_ready: boolean,
	_part: number,
	_partText: string, -- the current part, only when it must be rewritten whole
	_partSize: number,
	_partLimit: number,
	_every: number,
	_flushedAt: number,
	_failures: number,
	_stopped: string?,
	_snapshots: { [string]: number },
	_snapshotAt: number,
	_exports: number,
	_pending: { string },
	_pendingSize: number,
	_lost: number, -- lines that found no room
}

local LogFiles = {}
LogFiles.__index = LogFiles

export type LogFiles = typeof(setmetatable({} :: LogFilesData, LogFiles))

local ROOT = "KyubiLogs"
local SINGLE = "last" -- the only folder when old ones cannot be deleted
local SESSION = "^%d%d%d%d%-%d%d%-%d%d_%d%d%-%d%d%-%d%d%-?%d*$"
local OWN_FILE = "^[%a]+%-%d+%.txt$"

local KEEP_SESSIONS = 5 -- with the current one
local KEEP_PARTS = 2
local MAX_FILE = 256 * 1024
local REWRITE_FILE = 64 * 1024 -- a part written whole each time stays small
local MAX_PENDING = 64 * 1024
local FLUSH_SECONDS = 5
local REWRITE_SECONDS = 30
local MAX_FAILURES = 3
local MAX_SNAPSHOTS: { [string]: number } = { error = 3, stuck = 2 }
local SNAPSHOT_GAP = 60
local MAX_EXPORTS = 3

function LogFiles.new(options: Options): LogFiles
	local fs = options.fs
	local managed = fs.list ~= nil and fs.delete ~= nil and fs.deleteFolder ~= nil and string.find(options.stamp, SESSION) ~= nil
	local data: LogFilesData = {
		_fs = fs,
		_clock = options.clock,
		_folder = ROOT .. "/" .. (if managed then options.stamp else SINGLE),
		_managed = managed,
		_named = false,
		_emptied = false,
		_ready = false,
		_part = 1,
		_partText = "",
		_partSize = 0,
		_partLimit = if fs.append then MAX_FILE else REWRITE_FILE,
		_every = if fs.append then FLUSH_SECONDS else REWRITE_SECONDS,
		_flushedAt = options.clock(),
		_failures = 0,
		_stopped = if fs.write and fs.makeFolder then nil else "This executor cannot save files",
		_snapshots = { error = 0, stuck = 0 },
		_snapshotAt = -math.huge,
		_exports = 0,
		_pending = {},
		_pendingSize = 0,
		_lost = 0,
	}
	return setmetatable(data, LogFiles)
end

local function lastName(path: string): string
	return string.match(path, "([^/\\]+)[/\\]*$") or ""
end

-- The session folders on disk, oldest first. Some executors list files inside them too.
function LogFiles._sessions(self: LogFiles): { string }
	local seen: { [string]: boolean } = {}
	local names: { string } = {}
	for _, path in (self._fs.list :: any)(ROOT) do
		local inside = string.match(path, ROOT .. "[/\\]+([^/\\]+)")
		local name = inside or lastName(path)
		if string.find(name, SESSION) and not seen[name] then
			seen[name] = true
			table.insert(names, name)
		end
	end
	table.sort(names)
	return names
end

-- Deletes only files this module names, then the folder: nothing the user put there. False when
-- something of ours stays; it must not keep the other sessions from being deleted.
function LogFiles._deleteSession(self: LogFiles, name: string): boolean
	local folder = ROOT .. "/" .. name
	local gone = true
	local ok = pcall(function()
		for _, path in (self._fs.list :: any)(folder) do
			local file = lastName(path)
			if string.find(file, OWN_FILE) and not pcall(self._fs.delete :: any, folder .. "/" .. file) then
				gone = false
			end
		end
		if #(self._fs.list :: any)(folder) == 0 then
			(self._fs.deleteFolder :: any)(folder)
		end
	end)
	return ok and gone
end

function LogFiles._makeFolder(self: LogFiles, path: string)
	local isFolder = self._fs.isFolder
	if not isFolder then
		pcall(self._fs.makeFolder :: any, path) -- it may exist; the write tells if it does not
	elseif not isFolder(path) then
		(self._fs.makeFolder :: any)(path)
	end
end

-- Another client on this computer may have started in the same second.
function LogFiles._chooseFolder(self: LogFiles)
	local isFolder = self._fs.isFolder
	if self._named or not self._managed or not isFolder then
		return
	end
	local first = self._folder
	local copy = 1
	while isFolder(self._folder) and copy < 100 do
		copy += 1
		self._folder = first .. "-" .. copy
	end
	self._named = true
end

-- Without a way to list and delete, one folder is used again: its old files are emptied.
function LogFiles._emptySingle(self: LogFiles)
	local isFile, delete, writeFile = self._fs.isFile, self._fs.delete, self._fs.write :: any
	local counts: { [string]: number } =
		{ log = KEEP_PARTS, error = MAX_SNAPSHOTS.error, stuck = MAX_SNAPSHOTS.stuck, export = MAX_EXPORTS }
	for prefix, count in counts do
		for index = 1, count do
			local path = ("%s/%s-%d.txt"):format(self._folder, prefix, index)
			if not isFile or isFile(path) then
				if delete then
					pcall(delete, path) -- it may not exist
				elseif isFile then
					writeFile(path, "")
				end
			end
		end
	end
end

function LogFiles._prepare(self: LogFiles)
	if self._ready then
		return
	end
	self:_makeFolder(ROOT)
	self:_chooseFolder()
	if self._managed then
		-- an old folder that cannot be deleted must not cost this session its log
		pcall(function()
			local names = self:_sessions()
			for index = 1, #names - (KEEP_SESSIONS - 1) do
				if ROOT .. "/" .. names[index] ~= self._folder then
					self:_deleteSession(names[index])
				end
			end
		end)
	end
	self:_makeFolder(self._folder)
	if not self._managed and not self._emptied then
		self._emptied = true
		self:_emptySingle()
	end
	self._ready = true
end

function LogFiles._partPath(self: LogFiles, part: number): string
	-- one shared folder must reuse its names, since nothing there can be deleted for sure
	local index = if self._managed then part else (part - 1) % KEEP_PARTS + 1
	return ("%s/log-%d.txt"):format(self._folder, index)
end

function LogFiles._nextPart(self: LogFiles)
	self._part += 1
	self._partSize, self._partText = 0, ""
	if self._managed and self._part > KEEP_PARTS then
		pcall(self._fs.delete :: any, self:_partPath(self._part - KEEP_PARTS)) -- the user may have deleted it
	end
end

-- Runs `work`; after three failures in a row the files stop for this session.
function LogFiles._try(self: LogFiles, work: () -> ()): boolean
	if self._stopped then
		return false
	end
	local ok = pcall(work) -- a full disk, a folder deleted by hand, an executor bug
	if ok then
		self._failures = 0
		return true
	end
	self._ready = false
	if self._fs.append and self._partSize > 0 then
		self:_nextPart() -- the file may be gone, and some executors append only to one that exists
	end
	self._failures += 1
	if self._failures >= MAX_FAILURES then
		self._stopped = "Saving failed, so the log stays in memory"
		table.clear(self._pending)
	end
	return false
end

function LogFiles._writePart(self: LogFiles, text: string)
	local writeFile = self._fs.write :: any
	if self._partSize > 0 and self._partSize + #text > self._partLimit then
		self:_nextPart()
	end
	local append = self._fs.append
	if append and self._partSize > 0 then
		append(self:_partPath(self._part), text)
	else
		writeFile(self:_partPath(self._part), self._partText .. text)
	end
	if not append then
		self._partText ..= text
	end
	self._partSize += #text
end

function LogFiles.add(self: LogFiles, lines: { string })
	if self._stopped then
		return
	end
	for index, line in lines do
		if self._pendingSize + #line + 1 > MAX_PENDING then
			self._lost += #lines - index + 1 -- the disk is not keeping up; the memory still has the lines
			break
		end
		self._pendingSize += #line + 1
		table.insert(self._pending, line)
	end
end

-- Writes what waits, at most once per interval unless `now`.
function LogFiles.flush(self: LogFiles, now: boolean?)
	local clock = self._clock()
	if self._stopped or #self._pending == 0 or not now and clock - self._flushedAt < self._every then
		return
	end
	self._flushedAt = clock
	local text = table.concat(self._pending, "\n") .. "\n"
	if self._lost > 0 then
		text ..= ("(%d lines did not fit in this file)\n"):format(self._lost)
	end
	local ok = self:_try(function()
		self:_prepare()
		self:_writePart(text)
	end)
	if ok then
		table.clear(self._pending)
		self._pendingSize, self._lost = 0, 0
	end
end

-- Whether a snapshot of this kind would be written now, so the text is built only then. The
-- first ones of a session are kept: later errors are often only consequences.
function LogFiles.canSnapshot(self: LogFiles, kind: string): boolean
	return self._stopped == nil
		and (self._snapshots[kind] or math.huge) < (MAX_SNAPSHOTS[kind] or 0)
		and self._clock() - self._snapshotAt >= SNAPSHOT_GAP
end

function LogFiles._writeWhole(self: LogFiles, name: string, text: string): string?
	local path = self._folder .. "/" .. name
	local ok = self:_try(function()
		self:_prepare();
		(self._fs.write :: any)(path, string.sub(text, 1, MAX_FILE))
	end)
	return if ok then path else nil
end

function LogFiles.snapshot(self: LogFiles, kind: string, text: string): string?
	if not self:canSnapshot(kind) then
		return nil
	end
	self._snapshots[kind] += 1
	self._snapshotAt = self._clock()
	return self:_writeWhole(("%s-%d.txt"):format(kind, self._snapshots[kind]), text)
end

-- Returns the path, or nil when it could not be saved. The fourth export replaces the first.
function LogFiles.export(self: LogFiles, text: string): string?
	self._exports += 1
	return self:_writeWhole(("export-%d.txt"):format((self._exports - 1) % MAX_EXPORTS + 1), text)
end

-- Deletes every saved log, and starts over when saving had stopped after failures.
function LogFiles.clear(self: LogFiles): boolean
	table.clear(self._pending)
	self._pendingSize, self._lost = 0, 0
	if not self._fs.write or not self._fs.makeFolder then
		return true
	end
	self._stopped, self._failures = nil, 0
	self._part, self._partSize, self._partText = 1, 0, ""
	self._ready = false
	local gone = true
	local ok = self:_try(function()
		self:_makeFolder(ROOT)
		if self._managed then
			for _, name in self:_sessions() do
				gone = self:_deleteSession(name) and gone
			end
		else
			self:_makeFolder(self._folder)
			self:_emptySingle()
		end
	end)
	return ok and gone
end

function LogFiles.status(self: LogFiles): (string, boolean)
	if self._stopped then
		return self._stopped, false
	end
	return "Saved in " .. self._folder, true
end

return LogFiles
