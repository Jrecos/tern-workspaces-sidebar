local lineage = require('./lineage')
local tray = require('./tray')

return function(pickProject)
	local parents, cards, watching, sessions = {}, {}, {}, {}
	local timerPending = false
	local status = {working = 'Working', idle = 'Idle', waiting_input = 'Needs you', exited = 'Exited'}


	local function activeTab(cx)
	    local pane = cx.session:focused()
	    return if pane then cx.session:tab_of(pane) else nil
	end

	local function agentIndex(cx)
	    local agents = {}
	    for _, agent in cx.agents:list() do agents[agent.pane] = agent end
	    return agents
	end

	local function agentsInTab(cx, tab, agents)
	    local layout = cx.session:layout(tab)
	    local ordered = {}
	    if not layout then return ordered end
	    agents = agents or agentIndex(cx)
	    local function visit(node)
	        if not node then return end
	        if node.pane then
	            local agent = agents[node.pane]
	            if agent then
	                table.insert(ordered, agent)
	            end
	        else
	            visit(node[1])
	            visit(node[2])
	        end
	    end
	    visit(layout.root)
	    return ordered
	end

	local function snippet(text)
	    if not text then return '' end
	    local boundary = utf8.offset(text, 97)
	    if boundary and boundary <= #text then text = text:sub(1, boundary - 1)..'…' end
	    return (text:gsub('%s+', ' '):gsub('^ ', ''))
	end

	local function agentTitle(cx, agent)
	    local pane = cx.session:pane(agent.pane)
	    return if pane and pane.title ~= '' then pane.title else 'Pane '..agent.pane
	end

	local mounted, projectsMounted, pending = false, false, false
	local localHost, nativeTabs
	local refresh
	local function scheduleTrayRead()
	    if timerPending or not next(watching) then return end
	    timerPending = true
	    tern.timer(2000, function(cx)
	        timerPending = false
	        local changed = false
	        for pane in watching do
	            local nextCards = tray.read(cx, pane, cards[pane])
	            if nextCards ~= cards[pane] then
	                cards[pane], changed = nextCards, true
	            end
	        end
	        if changed then refresh(cx) else scheduleTrayRead() end
	    end)
	end

	local branches, projectKeys, projectFolds = {}, {}, {}
	local tabKeys, paneKeys, projectTabs, agentPanes = {}, {}, {}, {}
	local nextProject, nextTab, nextPane, lastFocus = 0, 0, 0, nil

	local function normalizedPath(path)
	    local parts = {}
	    local absolute = path:sub(1, 1) == '/'
	    for part in path:gmatch('[^/]+') do
	        if part == '.' then continue end
	        if part == '..' and #parts > 0 and parts[#parts] ~= '..' then
	            table.remove(parts)
	        elseif part ~= '..' or not absolute then
	            table.insert(parts, part)
	        end
	    end
	    return (if absolute then '/' else '')..table.concat(parts, '/')
	end

	local function selectAgent(cx, pane)
	    local tab = cx.session:tab_of(pane)
	    if not tab or not agentIndex(cx)[pane] then return false end
	    for _, info in cx.session:tabs() do
	        if info.id ~= tab then continue end
	        if info.session ~= cx.sessions:current().id then cx.sessions:switch(info.session) end
	        cx.layout:focus(pane)
	        return true
	    end
	    return false
	end

	local function returnToLead(cx)
	    local parent = parents[cx.session:focused()]
	    if not parent or not selectAgent(cx, parent) then cx:toast('info', 'No linked lead for this pane') end
	end

	local function clicked(ev, cx)
	    if ev.key == 'divider' and ev.ev == 'resize' then
	        local y = tonumber(ev.value)
	        if not y or y < 0 or y > 4095 or y % 1 ~= 0 then return end
	        local ok, err = pcall(tern.kv.set, 'agentsDivider', if y == 0 then nil else y)
	        if not ok then cx:toast('error', 'Could not save Agents height', tostring(err)) end
	        return
	    end
	    local node = branches[ev.key]
	    if ev.ev == 'project' and node and node.host ~= nil then
	        if cx.sessions:current().host ~= node.host then cx.hosts:switch(node.host) end
	        if cx.sessions:current().host ~= node.host then
	            cx:toast('error', 'Cannot switch to '..node.name)
	            return
	        end
	        local ok, err = pcall(pickProject, cx)
	        if not ok then cx:toast('error', 'Cannot open the Workspaces project picker', tostring(err)) end
	        return
	    end
	    if ev.ev ~= 'click' then return end
	    if ev.key == 'lead' then
	        returnToLead(cx)
	    elseif ev.key == 'native' then
	        local ok, err = pcall(tern.kv.set, 'nativeTabs', not nativeTabs)
	        if not ok then
	            cx:toast('error', 'Could not save tab view', tostring(err))
	            return
	        end
	        nativeTabs = not nativeTabs
	    elseif projectFolds[ev.key] ~= nil then
	        projectFolds[ev.key] = not projectFolds[ev.key]
	    elseif projectTabs[ev.key] ~= nil then
	        local found = false
	        for _, tab in cx.session:tabs() do
	            if tab.id ~= projectTabs[ev.key] then continue end
	            if tab.session ~= cx.sessions:current().id then cx.sessions:switch(tab.session) end
	            cx.layout:focus(tab.pane)
	            found = true
	            break
	        end
	        if not found then cx:toast('info', 'This tab is no longer available') end
	    elseif node then
	        node.open = not node.open
	    else
	        local target = agentPanes[ev.key]
	        if target and target.ref then
	            tray.open(cx, target.pane, target.file, target.ref, selectAgent)
	        elseif not target or not selectAgent(cx, target.pane) then
	            cx:toast('info', 'This agent is no longer available')
	        end
	    end
	    refresh(cx)
	end

	refresh = function(cx)
	    local hosts, byHost, bySession, byPath = {}, {}, {}, {}
	    local agents, active, current = agentIndex(cx), activeTab(cx), cx.session:focused()
	    local nodes, paths = {}, {}
	    local projectHosts, projectByHost, folders, folds = {}, {}, {}, {}
	    local tabsByKey, panesByKey, liveTabKeys, livePaneKeys = {}, {}, {}, {}
	    if nativeTabs == nil then
	        local ok, saved = pcall(tern.kv.get, 'nativeTabs')
	        if not ok then cx:toast('error', 'Could not read tab view', tostring(saved)) end
	        nativeTabs = ok and saved == true
	    end
	    local function branch(node, defaultOpen)
	        local previous = branches[node.key]
	        node.open = if previous then previous.open else defaultOpen
	        nodes[node.key] = node
	        return node
	    end

	    if not localHost then
	        for _, machine in cx.hosts:list() do
	            if machine.kind == 'local' then
	                localHost = machine.id
	                break
	            end
	        end
	    end
	    for _, session in cx.sessions:list() do
	        local host = byHost[session.host]
	        if not host then
	            host = branch({
	                key = 'h'..session.host, host = session.host, name = session.name,
	                isLocal = session.host == localHost,
	                projects = {}, working = 0, waiting = 0, active = false,
	            }, true)
	            byHost[session.host] = host
	            table.insert(hosts, host)
	            local projectHost = {
	                key = 'u'..host.key, name = host.name, isLocal = host.isLocal,
	                active = false, folders = {},
	            }
	            projectByHost[host.key] = projectHost
	            table.insert(projectHosts, projectHost)
	        end
	        bySession[session.id] = host
	    end

	    local groups, hostAgents, orderedPanes = {}, {}, {}
	    local liveSessions, liveWatching = {}, {}
	    for _, tab in cx.session:tabs() do
	        local host = bySession[tab.session]
	        if not host then continue end
	        local ordered = agentsInTab(cx, tab.id, agents)
	        local path = normalizedPath(tab.cwd or '')
	        local identity = host.key..':'..path
	        local key = projectKeys[identity] or paths[identity]
	        if not key then
	            nextProject += 1
	            key = 'd'..nextProject
	        end
	        paths[identity] = key
	        local name = path:match('[^/]+$') or (if path == '' then 'No folder' else '/')
	        local projectHost = projectByHost[host.key]
	        local folder = folders[identity]
	        if not folder then
	            local folderKey = 'u'..key
	            folds[folderKey] = projectFolds[folderKey] == true
	            folder = {
	                key = folderKey, name = name, path = path, active = false,
	                open = folds[folderKey], tabs = {},
	            }
	            folders[identity] = folder
	            table.insert(projectHost.folders, folder)
	        end
	        local tabKey = tabKeys[tab.id]
	        if not tabKey then
	            nextTab += 1
	            tabKey = 't'..nextTab
	        end
	        liveTabKeys[tab.id] = tabKey
	        tabsByKey['u'..tabKey] = tab.id
	        local working, waiting = false, false
	        for _, agent in ordered do
	            working = working or agent.state == 'working'
	            waiting = waiting or agent.state == 'waiting_input'
	        end
	        local title = if tab.name and tab.name ~= '' then tab.name else tab.title
	        if not title or title == '' then title = if tab.program ~= '' then tab.program else 'Tab' end
	        table.insert(folder.tabs, {
	            key = 'u'..tabKey, title = title, active = tab.id == active,
	            working = working, waiting = waiting,
	        })
	        if tab.id == active then folder.active, projectHost.active = true, true end
	        if #ordered == 0 then continue end

	        local bucket = hostAgents[host]
	        if not bucket then
	            bucket = {}
	            hostAgents[host] = bucket
	        end
	        for _, agent in ordered do
	            local pane = agent.pane
	            bucket[pane] = agent
	            table.insert(orderedPanes, pane)
	            local paneKey = paneKeys[pane]
	            if not paneKey then
	                nextPane += 1
	                paneKey = 'p'..nextPane
	            end
	            livePaneKeys[agent.pane] = paneKey
	            panesByKey[paneKey] = {pane = pane}
	            local row = {
	                key = paneKey, title = agentTitle(cx, agent),
	                cwd = agent.cwd or '', state = agent.state, current = agent.pane == current, message = snippet(agent.last_message),
	            }
	            if agent.state == 'working' then host.working += 1 end
	            if agent.state == 'waiting_input' then host.waiting += 1 end
	            local group = branch({key = 'g'..paneKey, active = row.current, lead = row, workers = {}, waiting = 0}, false)
	            groups[pane] = {group = group, host = host, path = path, name = name, key = key}
	            local file = agent.omp_session_file
	            if not file or agent.state == 'exited' then continue end
	            liveSessions[pane] = file
	            local busy = agent.state == 'working'
	            if busy then liveWatching[pane] = true end
	            if sessions[pane] ~= file or busy ~= (watching[pane] == true) or (pane == current and current ~= lastFocus) then
	                cards[pane] = tray.read(cx, pane, cards[pane])
	            end
	            for _, card in cards[pane] or {} do
	                if card.status == 'running' or card.status == 'queued' then group.live = true end
	                local id = paneKey..'a'..card.ref
	                panesByKey[id] = {pane = pane, file = file, ref = card.ref}
	                table.insert(group.workers, {
	                    key = id, title = card.ref, state = card.status, cwd = '', message = 'OMP task',
	                })
	            end
	        end
	    end
	    for pane in sessions do
	        if not liveSessions[pane] then cards[pane] = nil end
	    end
	    sessions, watching = liveSessions, liveWatching
	    scheduleTrayRead()
	    parents = {}
	    for _, bucket in hostAgents do
	        for child, parent in lineage(bucket) do parents[child] = parent end
	    end
	    local cursor = current
	    while cursor and parents[cursor] do
	        cursor = parents[cursor]
	        local ancestor = groups[cursor].group
	        ancestor.active = true
	        if current ~= lastFocus then ancestor.open = true end
	    end
	    for _, pane in orderedPanes do
	        local entry = groups[pane]
	        local group, host = entry.group, entry.host
	        local parent = parents[pane]
	        if parent then
	            local owner = groups[parent].group
	            table.insert(owner.workers, group)
	            owner.live = true
	            if group.lead.state == 'waiting_input' then owner.waiting += 1 end
	        else
	            local project = byPath[entry.key]
	            if not project then
	                project = branch({key = entry.key, name = entry.name, path = entry.path, tabs = {}, active = false}, true)
	                byPath[entry.key] = project
	                table.insert(host.projects, project)
	            end
	            if group.active then
	                host.active, project.active = true, true
	                if current ~= lastFocus then host.open, project.open = true, true end
	            end
	            table.insert(project.tabs, group)
	        end
	    end
	    for _, entry in groups do
	        local group = entry.group
	        local previous = branches[group.key]
	        if group.live ~= (previous and previous.live) then group.open = group.live == true end
	    end
	    branches, projectKeys, lastFocus = nodes, paths, current
	    projectFolds, projectTabs, agentPanes = folds, tabsByKey, panesByKey
	    tabKeys, paneKeys = liveTabKeys, livePaneKeys
	    if nativeTabs or #projectHosts == 0 then
	        if projectsMounted then tern.ui.unmount('projects') end
	        projectsMounted = false
	    elseif projectsMounted then
	        tern.ui.update('projects', {hosts = projectHosts})
	    else
	        tern.ui.mount('projects', {
	            ui = 'projects', slot = 'sidebar.panel', model = {hosts = projectHosts}, event = clicked,
	        })
	        projectsMounted = true
	    end
	    if #hosts == 0 then
	        if mounted then tern.ui.unmount('agents') end
	        mounted = false
	        return
	    end
	    local model = {hosts = hosts, nativeTabs = nativeTabs, workerFloat = parents[current] ~= nil}
	    if mounted then
	        tern.ui.update('agents', model)
	        return
	    end
	    local ok, saved = pcall(tern.kv.get, 'agentsDivider')
	    if not ok then cx:toast('error', 'Could not read Agents height', tostring(saved)) end
	    if type(saved) == 'number' then model.divider = saved end
	    mounted = true
	    tern.ui.mount('agents', {slot = 'sidebar.panel', model = model, event = clicked})
	end

	local function schedule()
	    if pending then return end
	    pending = true
	    tern.timer(60, function(cx)
	        pending = false
	        refresh(cx)
	    end)
	end

	tern.on('pane_closed', function(ev)
	    watching[ev.pane] = nil
	    schedule()
	end)
	for _, event in {'window_start', 'focus', 'title', 'cwd', 'agent_state', 'agent_finished',
	    'pane_created', 'tab_created', 'tab_closed', 'zoom_changed', 'session_ended'} do
	    tern.on(event, schedule)
	end
	schedule()

	local function switch(cx)
	    local tab = activeTab(cx)
	    if not tab then return end
	    local ordered = agentsInTab(cx, tab)
	    if #ordered == 0 then
	        cx:toast('info', 'No agents in this tab')
	        return
	    end
	    local current, items = cx.session:focused(), {}
	    for _, agent in ordered do
	        local detail = status[agent.state] or 'Unknown'
	        local message = snippet(agent.last_message)
	        if message ~= '' then detail ..= ' · '..message end
	        table.insert(items, {
	            label = agentTitle(cx, agent),
	            detail = detail,
	            group = if parents[agent.pane] then 'Workers' else 'Agents',
	            current = agent.pane == current,
	            pane = agent.pane,
	        })
	    end
	    local function picked(item, _err, cx)
	        if not item or not cx or activeTab(cx) ~= tab then return end
	        local currentAgents = agentsInTab(cx, tab)
	        for _, agent in currentAgents do
	            if agent.pane == item.pane then
	                cx.layout:focus(item.pane)
	                return
	            end
	        end
	        cx:toast('info', 'This worker left the tab')
	    end
	    cx:pick({items = items, placeholder = 'Switch worker', icon = 'list', action = 'focus'}):next(picked)
	end

	tern.command({
	    id = 'switch', title = 'Switch worker', icon = 'list', keys = {'ctrl+alt+j'},
	    run = switch,
	})

	tern.command({
	    id = 'lead', title = 'Return to lead', keys = {'ctrl+alt+l'},
	    description = 'Focus the agent that launched this worker.',
	    run = returnToLead,
	})

	tern.chrome.status(function()
	    return {{text = 'Switch worker', icon = 'list', command = 'plugin.workspaces-sidebar.switch'}}
	end)
end
