local tray = {}

local function dockTray(cx, pane)
    local tree = cx.session:surface(pane, {root = 'dock', depth = 2, nodes = 96, max_chars = 128})
    local dock = tree and tree.main
    if not dock then return end
    for _, node in dock.c or {} do
        if node.p and node.p.role == 'omp.tray' then return node end
    end
end

function tray.read(cx, pane, previous)
    local node = dockTray(cx, pane)
    local result, count = nil, 0
    for _, child in (node and node.c) or {} do
        local p = child.p
        if not p or p.role ~= 'omp.tray.card' or p.item ~= 'agent' or type(p.ref) ~= 'string' then continue end
        count += 1
        local old = previous and previous[count]
        if not result and (not old or old.ref ~= p.ref or old.status ~= p.status) then
            result = {}
            if count > 1 then table.move(previous, 1, count - 1, 1, result) end
        end
        if result then result[count] = {ref = p.ref, status = p.status} end
    end
    if count == 0 then return nil end
    if result or count == #previous then return result or previous end
    return table.move(previous, 1, count, 1, {})
end

function tray.retry(cx, pane, ref)
    local node = dockTray(cx, pane)
    if not node then return false end
    for _, child in node.c or {} do
        local p = child.p
        if p and p.role == 'omp.tray.card' and p.item == 'agent' and p.ref == ref and p.status == 'failed' then
            cx.session:event(pane, {ev = 'action', id = node.id, act = 'tray.retry', value = ref})
            return true
        end
    end
    return false
end

return tray
