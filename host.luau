--!strict

tern.on("message", function(ev, _cx)
	local data = ev.data
	if type(data) ~= "table" or (data.op ~= "folders" and data.op ~= "mkdir") then
		return { error = "Unknown operation" }
	end

	local path = data.path
	if path == nil then
		path = "~"
	end
	if type(path) ~= "string" or path == "" or string.find(path, "\0", 1, true) then
		return { error = "Expected an absolute folder path, ~, or ~/..." }
	end
	if path == "~" or string.sub(path, 1, 2) == "~/" then
		local home = tern.getenv("HOME")
		if not home or string.sub(home, 1, 1) ~= "/" then
			return { error = "The host home directory is unavailable" }
		end
		path = if path == "~" then home else string.gsub(home, "/+$", "") .. string.sub(path, 2)
	end
	if string.sub(path, 1, 1) ~= "/" then
		return { error = "Expected an absolute folder path, ~, or ~/..." }
	end
	path = string.gsub(path, "/+$", "")
	if path == "" then
		path = "/"
	end

	if data.op == "mkdir" then
		local name = data.name
		if type(name) ~= "string" or not string.find(name, "%S") or name == "." or name == ".." or string.find(name, "[/%c]") then
			return { error = "Enter a single folder name without slashes or control characters." }
		end
		local child = (if path == "/" then "/" else path .. "/") .. name
		if tern.fs.exists(child) then
			return { error = "That name already exists." }
		end
		local created, reason = pcall(tern.fs.mkdir, child)
		if not created then
			return { error = tostring(reason) }
		end
		path = child
	end

	local ok, entries = pcall(tern.fs.list, path)
	if not ok then
		return { error = tostring(entries) }
	end
	local prefix = if path == "/" then "/" else path .. "/"
	local folders: { string } = tern.json.array()
	local hidden: { string } = {}
	for _, name in entries do
		if tern.fs.exists(prefix .. name .. "/") then
			table.insert(if string.sub(name, 1, 1) == "." then hidden else folders, name)
		end
	end
	table.move(hidden, 1, #hidden, #folders + 1, folders)
	return { path = path, folders = folders }
end)
