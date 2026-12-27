type Model = { workspace: string, path: string, folders: { string } }

local ui
local model: Model
local query = ""
local creating = false
local draft = ""
local matches: { number } = {}
local selected = 0
local first = 1
local pageSize = 60

local function el(key, parent, tag, classes, text, icon)
	ui.el(key, parent, tag)
	ui.classes(key, classes)
	if tag == "button" then
		ui.attr(key, "type", "button")
		ui.bind(key, "click")
	end
	if icon then
		ui.el(key .. "icon", key, "span")
		ui.icon(key .. "icon", icon)
		ui.attr(key .. "icon", "aria-hidden", "true")
	end
	if text then
		ui.el(key .. "label", key, "span")
		ui.text(key .. "label", text)
	end
end

local function highlight(position, on)
	local index = matches[position]
	if index then
		local key = "dir" .. index
		ui.classes(key, if on then "dir selected" else "dir")
		ui.attr(key, "aria-current", if on then "true" else "false")
	end
end

local function rows()
	ui.remove("rows")
	el("rows", "mid", "div", "rows")
	for position = first, math.min(first + pageSize - 1, #matches) do
		local index = matches[position]
		local key = "dir" .. index
		el("r" .. index, "rows", "div", "r")
		el(key, "r" .. index, "button", "dir", model.folders[index], "folder")
		el("arr" .. index, key, "span", "arr", nil, "chev-r")
		highlight(position, position == selected)
	end
	if #matches == 0 then
		el("empty", "rows", "div", "empty", if query == "" then "No folders here" else "No matching folders")
	elseif #matches > pageSize then
		local last = math.min(first + pageSize - 1, #matches)
		local label = if last < #matches then "Next folders" else "Back to first folders"
		el("more", "rows", "button", "more", label .. " · " .. first .. "–" .. last .. " of " .. #matches)
	end
	ui.scroll("mid", 0, 0)
end

local function filter(value)
	query = value
	if query == "" then
		ui.attr("clear", "disabled", "true")
	else
		ui.unset("clear", "disabled")
	end
	matches = {}
	local needle = string.lower(value)
	for index, name in model.folders do
		if string.find(string.lower(name), needle, 1, true) then
			table.insert(matches, index)
		end
	end
	first = 1
	selected = if #matches > 0 then 1 else 0
	rows()
end

local function search(newFolder: boolean?)
	creating = newFolder == true
	draft = ""
	-- Recreate the input because restating its field does not clear local edits.
	ui.remove("q")
	el("q", "search", "input", "filter")
	ui.insert("q", "search", "clear")
	ui.attr("q", "placeholder", if creating then "New folder name · Enter to create" else "Search folders…")
	ui.attr("q", "aria-label", if creating then "New folder name" else "Search folders")
	ui.attr("clear", "aria-label", if creating then "Cancel new folder" else "Clear search")
	ui.attr("q", "autocomplete", "off")
	ui.attr("q", "autofocus", "true")
	ui.field("q", if creating then "" else query)
	if creating then
		ui.shortcut("q", "escape", "cancel")
	end
	ui.bind("q", "input")
	ui.shortcut("q", "up", "previous")
	ui.shortcut("q", "down", "next")
	ui.shortcut("q", "enter", "browse")
	ui.focus("q")
end

local function move(delta)
	if selected == 0 then
		return
	end
	local nextPosition = math.clamp(selected + delta, 1, #matches)
	if nextPosition == selected then
		return
	end
	local nextFirst = math.floor((nextPosition - 1) / pageSize) * pageSize + 1
	if nextFirst == first then
		highlight(selected, false)
		selected = nextPosition
		highlight(selected, true)
	else
		selected = nextPosition
		first = nextFirst
		rows()
	end
	ui.scroll_into_view("dir" .. matches[selected], "nearest")
end

local function update(u, fresh: Model)
	ui = u
	model = fresh
	ui.text("hostlabel", model.workspace)
	ui.text("crumb", model.path)
	ui.attr("crumb", "title", model.path)
	ui.text("destination", string.match(model.path, "[^/]+$") or model.path)
	ui.attr("destination", "title", model.path)
	filter("")
	search()
end

return {
	mount = function(u, fresh: Model)
		ui = u
		el("backdrop", "", "div", "backdrop")
		el("root", "backdrop", "div", "frame")
		el("title", "root", "div", "bar")
		el("h", "title", "div", "heading", "Open project")
		el("host", "title", "span", "host", "", "terminal")
		el("x", "title", "button", "close", nil, "x")
		ui.attr("x", "aria-label", "Close")
		el("nav", "root", "div", "bar")
		el("up", "nav", "button", "up", nil, "arrow-up")
		ui.attr("up", "aria-label", "Parent folder")
		el("crumb", "nav", "div", "path")
		el("new", "nav", "button", "up", nil, "plus")
		ui.attr("new", "aria-label", "New folder")
		ui.attr("new", "title", "New folder")
		el("search", "root", "div", "search", nil, "search")
		el("q", "search", "input", "filter")
		el("clear", "search", "button", "clear", nil, "x")
		ui.attr("clear", "aria-label", "Clear search")
		el("mid", "root", "div", "mid")
		el("rows", "mid", "div", "rows")
		el("foot", "root", "div", "foot")
		el("destination", "foot", "div", "dest")
		el("shell", "foot", "button", "secondary", "Terminal", "terminal")
		el("omp", "foot", "button", "primary", "Open OMP", "user")
		update(u, fresh)
		ui.layer("backdrop", "modal", { focus = "q" })
		ui.bind("backdrop", "dismiss")
	end,
	update = update,
	event = function(u, ev)
		ui = u
		if creating and (ev.ev == "dismiss" or (ev.ev == "shortcut" and ev.value == "cancel")) then
			search()
		elseif ev.ev == "dismiss" then
			ui.send("x", "click", model.path)
		elseif ev.ev == "input" and ev.key == "q" then
			if creating then
				draft = ev.value
			elseif ev.value ~= query then
				filter(ev.value)
			end
		elseif ev.ev == "shortcut" and ev.key == "q" then
			if creating then
				if ev.value == "browse" then
					ui.send("create:" .. draft, "click", model.path)
				end
			elseif ev.value == "previous" then
				move(-1)
			elseif ev.value == "next" then
				move(1)
			elseif ev.value == "browse" and selected > 0 then
				ui.send("dir" .. matches[selected], "click", model.path)
			end
		elseif ev.ev == "click" then
			local key = ev.key
			if key == "new" then
				search(not creating)
			elseif creating and key == "clear" then
				search()
			elseif key == "clear" then
				filter("")
				search()
			elseif key == "more" then
				first = if first + pageSize <= #matches then first + pageSize else 1
				selected = first
				rows()
				ui.focus("q")
			else
				ui.send(key, "click", model.path)
			end
		end
	end,
}
