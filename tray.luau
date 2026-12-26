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

local function findComposer(node)
    local role = node.p and node.p.role
    if role == 'omp.editor' then return node.id end
    if role == 'omp.tray' then return end
    for _, child in node.c or {} do
        local id = findComposer(child)
        if id then return id end
    end
end

function tray.open(cx, pane, file, ref, selectAgent)
    local owner
    for _, agent in cx.agents:list() do
        if agent.pane == pane then owner = agent; break end
    end
    if not owner or owner.state == 'exited' or owner.omp_session_file ~= file or not cx.session:pane(pane) then
        cx:toast('info', 'This agent is no longer available')
        return
    end
    local found = false
    for _, card in tray.read(cx, pane) or {} do
        if card.ref == ref then found = true; break end
    end
    if not found then
        cx:toast('info', 'This task left the OMP tray')
        return
    end
    local tree = cx.session:surface(pane, {root = 'dock', depth = 4, nodes = 512, max_chars = 128})
    local composer = tree and tree.main and findComposer(tree.main)
    if not composer or not selectAgent(cx, pane) then
        cx:toast('info', 'Return to the OMP chat before opening a worker')
        return
    end
    cx.session:event(pane, {ev = 'action', sf = tree.surface.id, id = composer, act = 'focus:'..ref})
end

return tray
