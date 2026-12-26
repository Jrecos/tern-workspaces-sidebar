local kit = tern.kit
local view = kit.view()
local previousCurrent, previousNode
local panelKey, gripKey
local divider = 0
local gesture
local states = {
    working = {label = 'Working', icon = 'activity'},
    waiting_input = {label = 'Needs input', icon = 'warn'},
    idle = {label = 'Idle'},
    exited = {label = 'Exited', icon = 'minus'},
    running = {label = 'Running', icon = 'activity'},
    queued = {label = 'Queued', icon = 'minus'},
    failed = {label = 'Failed', icon = 'warn'},
    stopped = {label = 'Stopped', icon = 'minus'},
    done = {label = 'Done', icon = 'check'},
}

local function dividerClasses(value)
    local classes = 'ws-tree'
    if value > 0 then
        classes ..= ' ws-sized'
        for k = 0, 11 do
            local bit = 2 ^ k
            if bit32.band(value, bit) ~= 0 then
                classes ..= ' ws-y'..tostring(bit)
            end
        end
    end
    return classes
end

local function render(ui, model)
    local current, currentNode
    view.render(ui, '', nil, function(root)
        local panel = kit.el(root, 'agents', 'section', {
            class = 'ws-tree', ['aria-label'] = 'Agents',
            ['data-worker-float'] = if model.workerFloat then 'true' else 'false',
        })
        panelKey = panel.key
        ui.shortcut(panelKey, 'escape', if model.workerFloat then 'lead' else nil)
        local grip = kit.el(panel, 'divider', 'div', {
            class = 'ws-grip', role = 'separator',
            title = 'Drag to resize Agents · Double-click to reset',
            ['aria-orientation'] = 'horizontal', ['aria-label'] = 'Resize Agents',
        })
        if gripKey ~= grip.key then
            divider = model.divider or 0
            gripKey = grip.key
            for _, name in {'pointerdown', 'pointermove', 'pointerup', 'pointercancel', 'dblclick'} do
                ui.bind(gripKey, name)
            end
        end
        local heading = kit.el(panel, 'heading', 'h2', {class = 'ws-heading'})
        kit.el(heading, 'icon', 'span', {class = 'ws-icon', icon = 'app-omp', ['aria-hidden'] = 'true'})
        if model.workerFloat then
            kit.el(heading, 'return', 'button', {
                class = 'ws-mode', type = 'button', text = 'Return to lead',
                title = 'Return to lead · Ctrl+Alt+L', ['aria-label'] = 'Return to lead',
                on = {click = function() ui.send('lead', 'click', '') end},
            })
        else
            kit.el(heading, 'label', 'span', {text = 'Agents'})
        end
        local switchLabel = if model.nativeTabs then 'Group tabs by project' else 'Show native tabs and filter'
        kit.el(heading, 'mode', 'button', {
            class = 'ws-mode', type = 'button', title = switchLabel, ['aria-label'] = switchLabel,
            text = if not model.nativeTabs then 'All tabs' elseif model.workerFloat then 'Group' else 'Group by project',
            on = {click = function() ui.send('native', 'click', '') end},
        })
        local list = kit.el(panel, 'groups', 'div', {class = 'ws-scroll'})

        local function chevron(parent, open)
            kit.el(parent, 'chevron', 'span', {
                class = 'ws-chevron', icon = if open then 'chev' else 'chev-r',
                ['aria-hidden'] = 'true',
            })
        end

        local function row(parent, agent, lead, tab)
            local status = states[agent.state]
            local tooltip = agent.title..' · '..(if tab and #tab.workers > 0 then 'Lead · ' else '')..status.label
            if agent.cwd ~= '' then tooltip = agent.cwd..'\n'..tooltip end
            if agent.message ~= '' then tooltip ..= '\n'..agent.message end
            local count = if tab then #tab.workers else 0
            local summary = tostring(count)..(if count == 1 then ' worker' else ' workers')
            if count > 0 then
                if tab.waiting > 0 then summary ..= ' · '..tostring(tab.waiting)..' need input' end
                tooltip ..= '\n'..summary
            end
            local button = kit.el(parent, agent.key, 'button', {
                class = 'ws-row '..(if lead then 'ws-lead' else 'ws-worker')
                    ..' ws-'..agent.state..(if agent.current then ' ws-current' else ''),
                type = 'button', title = tooltip, ['aria-label'] = tooltip,
                ['aria-current'] = if agent.current then 'true' else 'false',
                on = {click = function() ui.send(agent.key, 'click', '') end},
            })
            local title, ref = agent.title:match('^(.+) · (#%d+)$')
            kit.el(button, 'title', 'span', {class = 'ws-title', text = title or agent.title})
            if ref then kit.el(button, 'ref', 'span', {class = 'ws-ref', text = ref}) end
            if count > 0 then
                local workers = kit.el(button, 'workers', 'span', {
                    class = 'ws-counts'..(if tab.waiting > 0 then ' ws-waiting_input' else ''),
                    title = summary, ['aria-hidden'] = 'true',
                })
                kit.el(workers, 'icon', 'span', {
                    class = 'ws-symbol', icon = 'users',
                })
                kit.el(workers, 'value', 'span', {text = tostring(count)})
            end
            kit.el(button, 'state', 'span', {
                class = 'ws-state', icon = status.icon,
                title = status.label, ['aria-hidden'] = 'true',
            })
            return button
        end

        for _, host in model.hosts do
            local branch = kit.el(list, host.key, 'section', {
                class = 'ws-group'..(if host.active then ' ws-active' else ''),
                ['aria-label'] = host.name,
            })
            local summary = tostring(host.waiting)..' waiting · '..tostring(host.working)..' working'
            local disclosure = (if host.open then 'Collapse ' else 'Expand ')..host.name..' projects'
            local header = kit.el(branch, 'header', 'div', {class = 'ws-header'})
            local fold = kit.el(header, 'fold', 'button', {
                class = 'ws-fold', type = 'button', title = disclosure..'\n'..summary,
                ['aria-label'] = disclosure..' · '..summary,
                ['aria-expanded'] = if host.open then 'true' else 'false',
                on = {click = function() ui.send(host.key, 'click', '') end},
            })
            chevron(fold, host.open)
            kit.el(fold, 'machine', 'span', {
                class = 'ws-machine ws-icon', icon = if host.isLocal then 'laptop' else 'server',
                ['aria-hidden'] = 'true',
            })
            kit.el(fold, 'name', 'span', {class = 'ws-name', text = host.name})
            local counts = kit.el(fold, 'counts', 'span', {class = 'ws-counts', ['aria-hidden'] = 'true'})
            local function counter(key, value)
                if value == 0 then return end
                local item = kit.el(counts, key, 'span', {class = 'ws-count ws-'..key})
                kit.el(item, 'icon', 'span', {class = 'ws-symbol', icon = states[key].icon})
                kit.el(item, 'value', 'span', {text = tostring(value)})
            end
            counter('waiting_input', host.waiting)
            counter('working', host.working)
            local openProject = 'Open project in '..host.name
            local add = kit.el(header, 'add', 'button', {
                class = 'ws-add', type = 'button', title = openProject, ['aria-label'] = openProject,
                on = {click = function() ui.send(host.key, 'project', '') end},
            })
            kit.el(add, 'plus', 'span', {class = 'ws-icon', icon = 'plus', ['aria-hidden'] = 'true'})

            for _, project in host.projects do
                local projectBranch, projectFold
                if host.open then
                    projectBranch = kit.el(branch, project.key, 'div', {class = 'ws-project-group'})
                    local label = (if project.open then 'Collapse ' else 'Expand ')..project.name..' agents'
                    projectFold = kit.el(projectBranch, 'fold', 'button', {
                        class = 'ws-project'..(if project.active then ' ws-active' else ''),
                        type = 'button', title = project.path..'\n'..label,
                        ['aria-label'] = label..' · '..project.path,
                        ['aria-expanded'] = if project.open then 'true' else 'false',
                        on = {click = function() ui.send(project.key, 'click', '') end},
                    })
                    chevron(projectFold, project.open)
                    kit.el(projectFold, 'folder', 'span', {
                        class = 'ws-folder ws-symbol', icon = if project.open then 'folder-open' else 'folder',
                        ['aria-hidden'] = 'true',
                    })
                    kit.el(projectFold, 'name', 'span', {class = 'ws-name', text = project.name})
                end
                local function drawGroup(parent, tab, nested)
                    local lead, toggle, tabBranch
                    if parent then
                        tabBranch = kit.el(parent, tab.key, 'div', {
                            class = 'ws-tab'..(if nested then ' ws-nested' else '')..(if tab.active then ' ws-active' else ''),
                        })
                        local tabHeader = kit.el(tabBranch, 'header', 'div', {
                            class = 'ws-tab-header'..(if #tab.workers == 0 then ' ws-singleton' else ''),
                        })
                        if #tab.workers > 0 then
                            local label = (if tab.open then 'Collapse ' else 'Expand ')..tab.lead.title..' workers'
                            toggle = kit.el(tabHeader, 'toggle', 'button', {
                                class = 'ws-toggle', type = 'button', title = label, ['aria-label'] = label,
                                ['aria-expanded'] = if tab.open then 'true' else 'false',
                                on = {click = function() ui.send(tab.key, 'click', '') end},
                            })
                            chevron(toggle, tab.open)
                        end
                        lead = row(tabHeader, tab.lead, true, tab)
                    end
                    local visibleNode = if lead then lead.key elseif projectFold then projectFold.key else fold.key
                    if tab.lead.current then
                        current, currentNode = tab.lead.key, visibleNode
                    end
                    for _, worker in tab.workers do
                        if worker.lead then
                            if tabBranch and tab.open then drawGroup(tabBranch, worker, true) end
                            continue
                        end
                        local button
                        if tabBranch and tab.open then button = row(tabBranch, worker, false, nil) end
                        if worker.current then
                            current = worker.key
                            currentNode = if button then button.key elseif toggle then toggle.key else visibleNode
                        end
                    end
                end
                for _, tab in project.tabs do
                    drawGroup(if host.open and project.open then projectBranch else nil, tab, false)
                end
            end
        end
    end)
    ui.classes(panelKey, dividerClasses(if gesture then gesture.current else divider))
    if currentNode and (current ~= previousCurrent or currentNode ~= previousNode) then
        ui.scroll_into_view(currentNode, 'nearest')
    end
    previousCurrent, previousNode = current, currentNode
end

local function event(ui, ev)
    if ev.key == panelKey and ev.ev == 'shortcut' and ev.value == 'lead' then
        ui.send('lead', 'click', '')
        return
    end
    if ev.key ~= gripKey then return view.event(ui, ev) end
    if ev.ev == 'dblclick' then
        gesture = nil
        divider = 0
        ui.classes(panelKey, dividerClasses(divider))
        ui.send('divider', 'resize', '0')
    elseif ev.ev == 'pointerdown' then
        if ev.button ~= 'primary' or gesture then return end
        gesture = {
            pointer = ev.pointerId, offset = ev.y,
            startTop = math.round(ev.clientY - ev.y), current = divider,
        }
    elseif gesture and ev.pointerId == gesture.pointer then
        if ev.ev == 'pointercancel' then
            gesture = nil
            ui.classes(panelKey, dividerClasses(divider))
        elseif ev.ev == 'pointermove' or ev.ev == 'pointerup' then
            local top = math.round(ev.clientY - gesture.offset)
            local value = if top == gesture.startTop then divider else math.clamp(top, 1, 4095)
            if value ~= gesture.current then
                gesture.current = value
                ui.classes(panelKey, dividerClasses(value))
            end
            if ev.ev == 'pointerup' then
                gesture = nil
                if value ~= divider then
                    divider = value
                    ui.send('divider', 'resize', tostring(value))
                end
            end
        end
    end
end

return {mount = render, update = render, event = event}
