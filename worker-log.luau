--!strict

local MAX_FILE = 16 * 1024 * 1024
local MAX_LINE = 64 * 1024
local MAX_DECODE = 512 * 1024
local MAX_ROWS = 48
local MAX_OUTPUT = 24 * 1024

type Row = { label: string, text: string }
type Span = { first: number, last: number }

local function clip(text: string, limit: number): string
	if #text <= limit then
		return text
	end
	local last = limit - 3
	while last > 0 do
		local nextByte = string.byte(text, last + 1)
		if not nextByte or nextByte < 128 or nextByte >= 192 then
			break
		end
		last -= 1
	end
	return string.sub(text, 1, last) .. "..."
end

local function redact(text: string): string
	if string.find(text, "PRIVATE KEY-----", 1, true) then return "[redacted private key]" end
	text = clip(text, 2048)
	text = string.gsub(text, "[Bb][Ee][Aa][Rr][Ee][Rr]%s+[%w%._~%+/%-=]+", "Bearer [redacted]")
	text = string.gsub(text, "[Bb][Aa][Ss][Ii][Cc]%s+[%w%+/=]+", "Basic [redacted]")
	for _, field in { "[Kk][Ee][Yy]", "[Tt][Oo][Kk][Ee][Nn]", "[Ss][Ee][Cc][Rr][Ee][Tt]", "[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]", "[Aa][Uu][Tt][Hh][Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn]" } do
		local assignment = "(%f[%w_%-][%w_%-]*" .. field .. "[%w_%-]*%s*[\"']?%s*[:=]%s*)"
		text = string.gsub(text, assignment .. '"[^"]*"', '%1"[redacted]"')
		text = string.gsub(text, assignment .. "'[^']*'", "%1'[redacted]'")
		text = string.gsub(text, assignment .. "[^%s\"',;}&]+", "%1[redacted]")
	end
	for _, prefix in { "sk%-", "[sr]k_%a+_", "gh[pousr]_", "github_pat_", "xox[baprs]%-", "AKIA" } do
		text = string.gsub(text, prefix .. "[%w_%-]+", "[redacted]")
	end
	text = string.gsub(text, "(%f[%a]%a[%w+.-]*://)[^%s/@]+:[^%s/@]+@", "%1[redacted]@")
	text = string.gsub(text, "eyJ[%w_%-]+%.[%w_%-]+%.[%w_%-]+", "[redacted]")
	return text
end

local function workerPath(home: string?, file: any, ref: any): string?
	if not home or string.sub(home, 1, 1) ~= "/" or type(file) ~= "string" or type(ref) ~= "string" then
		return nil
	end
	if #ref > 128 or not string.match(ref, "^[%w_%-]+$") then
		return nil
	end
	local root = string.gsub(home, "/+$", "") .. "/.omp/agent/sessions/"
	if string.sub(file, 1, #root) ~= root then
		return nil
	end
	local project, stem = string.match(string.sub(file, #root + 1), "^([^/]+)/([^/]+)%.jsonl$")
	if not project or project == "." or project == ".." or string.find(project, "\0", 1, true) then
		return nil
	end
	local timestamp, uuid = string.match(stem, "^(.-)_([%x%-]+)$")
	if not timestamp or not uuid or not string.match(uuid, "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") then
		return nil
	end
	if not string.match(timestamp, "^%d%d%d%d%-%d%d%-%d%dT%d%d[%-%:]%d%d[%-%:]%d%d[%-.]%d%d%dZ$") then
		return nil
	end
	return string.sub(file, 1, -7) .. "/" .. ref .. ".jsonl"
end

return function(file: any, ref: any): { rows: { Row }?, error: string? }
	local path = workerPath(tern.getenv("HOME"), file, ref)
	if not path then
		return { error = "Invalid OMP parent session path or worker reference" }
	end
	if not tern.fs.exists(file) then
		return { error = "The parent session file is missing" }
	end
	local ok, source = pcall(tern.fs.read, path, MAX_FILE)
	if not ok then
		return { error = "Cannot read worker session. It may be missing, unreadable, nonregular, or larger than 16 MiB." }
	end

	local spans: { Span } = {}
	local count = 0
	local first = 1
	local parentMatches = false
	local omitted = false
	while first <= #source do
		local newline = string.find(source, "\n", first, true)
		local last = if newline then newline - 1 else #source
		local prefix = string.sub(source, first, math.min(last, first + 2047))
		if string.find(prefix, '"type"%s*:%s*"session"') and last - first < 8192 then
			local decoded, header = pcall(tern.json.decode, string.sub(source, first, last))
			if decoded and type(header) == "table" and header.type == "session" then
				parentMatches = header.parentSession == file
			end
		elseif string.find(prefix, '"type"%s*:%s*"message"')
			and (string.find(prefix, '"role"%s*:%s*"user"') or string.find(prefix, '"role"%s*:%s*"assistant"')) then
			if last - first + 1 <= MAX_LINE then
				count += 1
				spans[(count - 1) % MAX_ROWS + 1] = { first = first, last = last }
			else
				omitted = true
			end
		end
		first = last + 2
	end
	if not parentMatches then
		return { error = "The worker session does not identify this parent session" }
	end

	local selected: { Span } = {}
	local bytes = 0
	for index = count, math.max(1, count - MAX_ROWS + 1), -1 do
		local span = spans[(index - 1) % MAX_ROWS + 1]
		local size = span.last - span.first + 1
		if bytes + size > MAX_DECODE then
			omitted = true
			break
		end
		bytes += size
		table.insert(selected, span)
	end

	local rows: { Row } = tern.json.array()
	local outputBytes = 0
	local function add(label: string, text: string)
		if text == "" then
			return
		end
		text = clip(redact(text), 2048)
		table.insert(rows, { label = label, text = text })
		outputBytes += #label + #text
		while #rows > MAX_ROWS or outputBytes > MAX_OUTPUT do
			local removed = table.remove(rows, 1)
			outputBytes -= #removed.label + #removed.text
		end
	end
	for index = #selected, 1, -1 do
		local span = selected[index]
		local decoded, entry = pcall(tern.json.decode, string.sub(source, span.first, span.last))
		if decoded and type(entry) == "table" and entry.type == "message" and type(entry.message) == "table" then
			local message = entry.message
			if message.role == "user" or message.role == "assistant" then
				local label = if message.role == "user" then "User" else "Assistant"
				if type(message.content) == "string" then
					add(label, message.content)
				elseif type(message.content) == "table" then
					for _, block in message.content do
						if type(block) == "table" then
							if block.type == "text" and type(block.text) == "string" then
								add(label, block.text)
							elseif block.type == "toolCall" then
								local name = if type(block.name) == "string" then block.name else "tool"
								add("Tool", clip(name, 80) .. " called")
							end
						end
					end
				end
				if type(message.errorMessage) == "string" then
					add("Error", message.errorMessage)
				end
			end
		end
	end
	if omitted then table.insert(rows, 1, { label = "Preview", text = "Some oversized messages were omitted." }) end
	return { rows = rows }
end
