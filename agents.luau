return function(pickProject)
	local leads = {}
	local status = {working = 'Working', idle = 'Idle', waiting_input = 'Needs you', exited = 'Exited'}

	tern.on('tab_closed', function(ev)
	    leads[ev.tab] = nil
	end)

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
	    if not layout then return ordered, nil end
	    local lead
	    agents = agents or agentIndex(cx)
	    local function visit(node)
	        if not node then return end
	        if node.pane then
	            local agent = agents[node.pane]
	            if agent then
	                table.insert(ordered, agent)
	                if node.pane == leads[tab] then lead = agent end
	            end
	        else
	            visit(node[1])
	            visit(node[2])
	        end
	    end
	    visit(layout.root)
	    leads[tab] = if lead then lead.pane else nil
	    return ordered, lead
	end

	local function focus(cx, tab, pane)
	    cx.layout:focus(pane)
	    if not leads[tab] then return end
	    local layout = cx.session:layout(tab)
	    if layout and layout.root and not layout.root.pane and not layout.zoomed then cx:action('zoom') end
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
	        focus(cx, tab, pane)
	        return true
	    end
	    return false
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
	    if ev.key == 'native' then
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
	        local pane = agentPanes[ev.key]
	        if not pane or not selectAgent(cx, pane) then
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

	    for _, tab in cx.session:tabs() do
	        local host = bySession[tab.session]
	        if not host then continue end
	        local ordered, lead = agentsInTab(cx, tab.id, agents)
	        local path = normalizedPath((if lead and lead.cwd and lead.cwd ~= '' then lead.cwd else tab.cwd) or '')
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

	        local project = byPath[identity]
	        if not project then
	            project = branch({key = key, name = name, path = path, tabs = {}, active = false}, true)
	            byPath[identity] = project
	            table.insert(host.projects, project)
	        end
	        local group
	        if lead then
	            group = branch({key = tabKey, active = tab.id == active, waiting = 0, workers = {}}, false)
	            table.insert(project.tabs, group)
	        end
	        if tab.id == active then
	            host.active, project.active = true, true
	            if current ~= lastFocus then
	                host.open, project.open = true, true
	                if lead and current ~= lead.pane and agents[current] then group.open = true end
	            end
	        end
	        for _, agent in ordered do
	            local paneKey = paneKeys[agent.pane]
	            if not paneKey then
	                nextPane += 1
	                paneKey = 'p'..nextPane
	            end
	            livePaneKeys[agent.pane] = paneKey
	            panesByKey[paneKey] = agent.pane
	            local row = {
	                key = paneKey, title = agentTitle(cx, agent),
	                cwd = agent.cwd or '', state = agent.state, current = agent.pane == current, message = snippet(agent.last_message),
	            }
	            if agent.state == 'working' then host.working += 1 end
	            if agent.state == 'waiting_input' then
	                host.waiting += 1
	                if group then group.waiting += 1 end
	            end
	            if not group then
	                table.insert(project.tabs, {key = paneKey, active = row.current, lead = row, workers = {}})
	            elseif agent == lead then
	                group.lead = row
	            else
	                table.insert(group.workers, row)
	            end
	        end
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
	    if mounted then
	        tern.ui.update('agents', {hosts = hosts, nativeTabs = nativeTabs})
	        return
	    end
	    local ok, saved = pcall(tern.kv.get, 'agentsDivider')
	    if not ok then cx:toast('error', 'Could not read Agents height', tostring(saved)) end
	    local model = {hosts = hosts, nativeTabs = nativeTabs}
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

	for _, event in {'window_start', 'focus', 'title', 'cwd', 'agent_state', 'agent_finished',
	    'pane_created', 'pane_closed', 'tab_created', 'tab_closed', 'zoom_changed', 'session_ended'} do
	    tern.on(event, schedule)
	end
	schedule()

	local function switch(cx)
	    local tab = activeTab(cx)
	    if not tab then return end
	    local ordered, lead = agentsInTab(cx, tab)
	    if #ordered == 0 then
	        cx:toast('info', 'No agents in this tab')
	        return
	    end
	    local current, items = cx.session:focused(), {}
	    local function add(agent, isLead)
	        local detail = status[agent.state] or 'Unknown'
	        local message = snippet(agent.last_message)
	        if message ~= '' then detail ..= ' · '..message end
	        table.insert(items, {
	            label = agentTitle(cx, agent),
	            detail = detail,
	            group = if not lead then 'Agents' elseif isLead then 'Lead' else 'Workers · '..(#ordered - 1),
	            current = agent.pane == current,
	            pane = agent.pane,
	        })
	    end
	    if lead then add(lead, true) end
	    for _, agent in ordered do
	        if agent ~= lead then add(agent, false) end
	    end
	    local expand = lead and #ordered > 1 and not cx.session:layout(tab).zoomed
	    local function picked(item, _err, cx)
	        if not cx or activeTab(cx) ~= tab then return end
	        if not item then
	            if expand and cx.session:focused() == current and cx.session:layout(tab).zoomed then
	                cx:action('zoom')
	            end
	            return
	        end
	        local currentAgents = agentsInTab(cx, tab)
	        for _, agent in currentAgents do
	            if agent.pane == item.pane then
	                focus(cx, tab, item.pane)
	                return
	            end
	        end
	        cx:toast('info', 'This worker left the tab')
	    end
	    local function show(cx)
	        cx:pick({items = items, placeholder = 'Switch worker', icon = 'list', action = 'focus'}):next(picked)
	    end
	    if not expand then return show(cx) end
	    -- The picker captures the old pane bounds if opened in the zoom callback.
	    cx:action('zoom')
	    tern.sleep(50):next(function(_, _, cx)
	        if cx and activeTab(cx) == tab and cx.session:focused() == current and cx.session:layout(tab).zoomed then
	            show(cx)
	        end
	    end)
	end

	tern.command({
	    id = 'switch', title = 'Switch worker', icon = 'list', keys = {'ctrl+alt+j'},
	    run = switch,
	})

	tern.command({
	    id = 'lead', title = 'Return to lead', keys = {'ctrl+alt+l'},
	    description = 'Focus the lead selected for this tab.',
	    run = function(cx)
	        local tab = activeTab(cx)
	        if not tab then return end
	        local _, lead = agentsInTab(cx, tab)
	        if lead then focus(cx, tab, lead.pane) else cx:toast('info', 'No lead selected for this tab') end
	    end,
	})

	tern.command({
	    id = 'set-lead', title = 'Set current pane as lead',
	    description = 'Group the other agents under this pane. Select the same lead again to ungroup.',
	    run = function(cx)
	        local tab = activeTab(cx)
	        if not tab then return end
	        local pane = cx.session:focused()
	        local ordered, lead = agentsInTab(cx, tab)
	        for _, agent in ordered do
	            if agent.pane == pane then
	                leads[tab] = if agent == lead then nil else pane
	                refresh(cx)
	                cx:toast('info', if agent == lead then 'Agents ungrouped' else 'Lead set for this tab')
	                return
	            end
	        end
	        cx:toast('info', 'Focus an agent first')
	    end,
	})

	tern.chrome.status(function()
	    return {{text = 'Switch worker', icon = 'list', command = 'plugin.workspaces-sidebar.switch'}}
	end)
end
