local kit = tern.kit
local view = kit.view()
local states = {
    {key = 'working', icon = 'activity', label = ' working'},
    {key = 'waiting', icon = 'warn', label = ' need input'},
}

local function cues(parent, working, waiting)
    for _, state in states do
        local count = if state.key == 'working' then working else waiting
        if count > 0 then
            local cue = kit.el(parent, state.key, 'span', {
                class = 'wp-cue wp-'..state.key,
                title = tostring(count)..state.label,
                ['aria-label'] = tostring(count)..state.label,
            })
            kit.el(cue, 'icon', 'span', {class = 'wp-icon', icon = state.icon, ['aria-hidden'] = 'true'})
            if count > 1 then
                kit.el(cue, 'count', 'span', {text = tostring(count)})
            end
        end
    end
end

local function render(ui, model)
    view.render(ui, '', nil, function(root)
        local panel = kit.el(root, 'projects', 'section', {class = 'wp-projects', ['aria-label'] = 'Projects'})
        for _, host in model.hosts do
            local group = kit.el(panel, host.key, 'section', {
                class = 'wp-host'..(if host.active then ' wp-host-active' else ''),
                ['aria-label'] = host.name,
            })
            local header = kit.el(group, 'host', 'div', {class = 'wp-host-name', title = host.name})
            kit.el(header, 'icon', 'span', {
                class = 'wp-icon', icon = if host.isLocal then 'laptop' else 'server', ['aria-hidden'] = 'true',
            })
            kit.el(header, 'name', 'span', {class = 'wp-title', text = host.name})
            local total = 0
            for _, folder in host.folders do total += #folder.tabs end
            local tabs = kit.el(header, 'tabs', 'span', {
                class = 'wp-total', title = tostring(total)..(if total == 1 then ' tab' else ' tabs'),
            })
            kit.el(tabs, 'icon', 'span', {class = 'wp-icon', icon = 'tabs-v', ['aria-hidden'] = 'true'})
            kit.el(tabs, 'count', 'span', {text = tostring(total)})
            for _, folder in host.folders do
                local count = #folder.tabs
                local multiple = count > 1
                local working, waiting = 0, 0
                for _, tab in folder.tabs do
                    if tab.working then working += 1 end
                    if tab.waiting then waiting += 1 end
                end
                local branch = kit.el(group, folder.key, 'div', {class = 'wp-folder'})
                local task = folder.tabs[1]
                local tooltip = folder.path..'\n'..(if multiple then tostring(count)..' tabs' else task.title)
                if waiting > 0 then tooltip ..= '\n'..tostring(waiting)..' need input' end
                if working > 0 then tooltip ..= '\n'..tostring(working)..' working' end
                local row = kit.el(branch, 'project', 'button', {
                    class = 'wp-row wp-project'..(if folder.active then ' wp-active' else ''),
                    type = 'button', title = tooltip,
                    ['aria-label'] = folder.name..'\n'..tooltip,
                    ['aria-current'] = if folder.active then 'true' else 'false',
                    ['aria-expanded'] = if multiple then (if folder.open then 'true' else 'false') else nil,
                    on = {click = function() ui.send(if multiple then folder.key else task.key, 'click', '') end},
                })
                kit.el(row, 'folder', 'span', {
                    class = 'wp-icon wp-folder-icon', icon = if multiple and folder.open then 'folder-open' else 'folder',
                    ['aria-hidden'] = 'true',
                })
                kit.el(row, 'name', 'span', {class = 'wp-title', text = folder.name})
                cues(row, working, waiting)
                if multiple then
                    kit.el(row, 'count', 'span', {class = 'wp-count', text = tostring(count), ['aria-hidden'] = 'true'})
                    kit.el(row, 'chevron', 'span', {
                        class = 'wp-icon wp-chevron', icon = if folder.open then 'chev' else 'chev-r', ['aria-hidden'] = 'true',
                    })
                end
                if multiple and folder.open then
                    local tasks = kit.el(branch, 'tasks', 'div', {class = 'wp-tasks'})
                    for _, tab in folder.tabs do
                        local title = folder.path..'\n'..tab.title
                        if tab.waiting then title ..= '\nNeeds input' end
                        if tab.working then title ..= '\nWorking' end
                        local button = kit.el(tasks, tab.key, 'button', {
                            class = 'wp-row wp-task'..(if tab.active then ' wp-active' else ''),
                            type = 'button', title = title, ['aria-label'] = title,
                            ['aria-current'] = if tab.active then 'true' else 'false',
                            on = {click = function() ui.send(tab.key, 'click', '') end},
                        })
                        kit.el(button, 'title', 'span', {class = 'wp-title', text = tab.title})
                        cues(button, if tab.working then 1 else 0, if tab.waiting then 1 else 0)
                    end
                end
            end
        end
    end)
end

return {mount = render, update = render, event = view.event}
