--!strict
-- Sidebar geometry: ratio memory, divider sync, tab terminal/close ops.

local DEFAULT_RATIO = 0.16

local layout_mod = {}
local tab_known_ratios: { [number]: number } = {}

function layout_mod.target_ratio(): number
	local r = tern.kv.get("sidebar_ratio")
	if type(r) == "number" and r >= 0.05 and r <= 0.60 then
		return r
	end
	return DEFAULT_RATIO
end

function layout_mod.known_ratio(tab_id: number): number?
	return tab_known_ratios[tab_id]
end

function layout_mod.set_known_ratio(tab_id: number, ratio: number)
	tab_known_ratios[tab_id] = ratio
end

-- The tab's non-sidebar pane (terminal/agent/file); nil when the tab is sidebar-only
function layout_mod.find_tab_terminal(cx: WindowCx, is_mine: (WindowCx, number) -> boolean, tab_id: number): number?
	local l = cx.session:layout(tab_id)
	if not l or not l.root then
		return nil
	end
	local function find_leaf(tree: TabTree?): number?
		if not tree then
			return nil
		end
		if tree.pane and not is_mine(cx, tree.pane) then
			return tree.pane
		end
		return find_leaf(tree[2]) or find_leaf(tree[1])
	end
	return find_leaf(l.root)
end

-- Close every pane in a tab (terminal + sidebar alike), destroying the tab
function layout_mod.close_tab(cx: WindowCx, tab_id: number)
	local l = cx.session:layout(tab_id)
	if not l or not l.root then
		return
	end
	local to_close = {}
	local function collect(t: TabTree?)
		if not t then
			return
		end
		if t.pane then
			table.insert(to_close, t.pane)
		end
		collect(t[1])
		collect(t[2])
	end
	collect(l.root)
	for _, pane in to_close do
		cx.layout:close(pane)
	end
end

return layout_mod
